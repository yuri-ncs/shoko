import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'add_page.dart';
import 'battery_prompt.dart';
import 'checker.dart';
import 'db.dart';
import 'browser_client.dart';
import 'freewebnovel.dart' show httpClient;
import 'main.dart' show db;
import 'novel_page.dart';
import 'session.dart';
import 'verify_page.dart';

// ponytail: cache só em memória e sem nova tentativa para capa que falhou;
// guardar em disco se o recarregamento a cada abertura do app incomodar.
final _covers = <String, Future<Uint8List?>>{};

Future<Uint8List?> _loadCover(String url) async {
  try {
    final r = await httpClient.get(Uri.parse(url));
    return r.statusCode == 200 ? r.bodyBytes : null;
  } on Exception {
    return null;
  }
}

/// Capa pequena, baixada pelo mesmo cliente das páginas (o site recusa o dart:io).
Widget cover(String url) => SizedBox(
      width: 40,
      height: 56,
      child: url.isEmpty
          ? const Icon(Icons.menu_book)
          : FutureBuilder<Uint8List?>(
              future: _covers[url] ??= _loadCover(url),
              builder: (_, snap) => snap.data == null
                  ? const Icon(Icons.menu_book)
                  : Image.memory(snap.data!,
                      fit: BoxFit.cover, errorBuilder: (_, _, _) => const Icon(Icons.menu_book)),
            ),
    );

class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key});

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  List<NovelRow>? _novels;

  @override
  void initState() {
    super.initState();
    _load();
    WidgetsBinding.instance.addPostFrameCallback((_) => maybeShowBatteryPrompt(context, db));
  }

  Future<void> _load() async {
    final novels = await db.novels();
    if (mounted) setState(() => _novels = novels);
  }

  Future<void> _refresh() async {
    final result = await checkAll(db);
    for (final e in result.added.entries) {
      await notifyNew(e.key, e.value);
    }
    await _load();
    if (result.failed > 0 && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Não foi possível checar ${result.failed} novel(s)'),
        action: result.blocked
            ? SnackBarAction(
                label: 'Verificar',
                onPressed: () async {
                  if (await verifySite(context)) await _refresh();
                })
            : null,
      ));
    }
  }

  Future<void> _remove(NovelRow n) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remover ${n.title}?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remover')),
        ],
      ),
    );
    if (ok == true) {
      await db.deleteNovel(n.id);
      await _load();
    }
  }

  /// Navegador que o app anuncia ao site (User-Agent do WebView que faz as requisições).
  Future<void> _editUserAgent() async {
    final text = TextEditingController(text: await customUserAgent(db));
    if (!mounted) return;
    final save = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Navegador anunciado'),
        content: TextField(
          controller: text,
          maxLines: 4,
          decoration: const InputDecoration(
            labelText: 'User-Agent',
            helperText: 'Vazio = o do navegador do aparelho',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Salvar')),
        ],
      ),
    );
    if (save == true) {
      await setCustomUserAgent(db, text.text.trim());
      httpClient = BrowserClient(text.text.trim());
    }
    text.dispose();
  }

  Widget _tile(NovelRow n) {
    final stale = staleLabel(n.checkedAt, DateTime.now());
    return ListTile(
      leading: cover(n.coverUrl),
      title: Text(n.title),
      subtitle: stale == null ? null : Text(stale, style: TextStyle(color: Theme.of(context).colorScheme.error)),
      trailing: n.unread > 0 ? Badge(label: Text('${n.unread}')) : null,
      onTap: () async {
        await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => NovelPage(novelId: n.id)));
        await _load();
      },
      onLongPress: () => _remove(n),
    );
  }

  @override
  Widget build(BuildContext context) {
    final novels = _novels;
    return Scaffold(
      appBar: AppBar(title: const Text('Shoko'), actions: [
        IconButton(icon: const Icon(Icons.settings), tooltip: 'Navegador anunciado', onPressed: _editUserAgent),
      ]),
      floatingActionButton: FloatingActionButton(
        tooltip: 'Adicionar novel',
        onPressed: () async {
          final added = await Navigator.push(context, MaterialPageRoute<bool>(builder: (_) => const AddPage()));
          if (added == true) await _load();
        },
        child: const Icon(Icons.add),
      ),
      body: novels == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _refresh,
              child: novels.isEmpty
                  // ListView para o gesto de puxar funcionar mesmo vazio.
                  ? ListView(children: const [
                      Padding(
                        padding: EdgeInsets.all(32),
                        child: Text('Nenhuma novel ainda. Toque em + para adicionar.', textAlign: TextAlign.center),
                      ),
                    ])
                  : ListView(children: novels.map(_tile).toList()),
            ),
    );
  }
}
