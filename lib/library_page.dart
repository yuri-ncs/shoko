import 'dart:typed_data';

import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'battery_prompt.dart';
import 'checker.dart';
import 'db.dart';
import 'freewebnovel.dart' show httpClient;
import 'main.dart' show db;
import 'novel_page.dart';
import 'shell.dart' show libraryChanged;
import 'theme.dart';
import 'verify_page.dart';

/// Capas de resultados de busca, só em memória. As da biblioteca ficam no banco.
final _covers = <String, Future<Uint8List?>>{};

Future<Uint8List?> loadCover(String url) async {
  if (url.isEmpty) return null;
  try {
    final r = await httpClient.get(Uri.parse(url));
    return r.statusCode == 200 ? r.bodyBytes : null;
  } on Exception {
    return null;
  }
}

Widget _image(Uint8List? bytes) => bytes == null
    ? const ColoredBox(color: Color(0xFF2A2622), child: Center(child: Icon(Symbols.book_5_rounded, color: shokoFaint)))
    : Image.memory(bytes,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => const ColoredBox(color: Color(0xFF2A2622)));

/// Imagem da capa, do tamanho que o pai der. Com [saved] não usa a rede.
Widget coverImage(String url, [Uint8List? saved]) => saved != null || url.isEmpty
    ? _image(saved)
    : FutureBuilder<Uint8List?>(
        future: _covers[url] ??= loadCover(url),
        builder: (_, snap) => _image(snap.data),
      );

/// Capa pequena de lista (raio 5, como no design).
Widget cover(String url, [Uint8List? saved]) => ClipRRect(
      borderRadius: BorderRadius.circular(5),
      child: SizedBox(width: 40, height: 60, child: coverImage(url, saved)),
    );

/// Aba Biblioteca (tela 03): grade de capas com não lidos e progresso.
class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key});

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  List<NovelRow>? _novels;
  bool _grid = true;
  final _coverTried = <int>{}; // uma tentativa de baixar a capa por abertura do app

  @override
  void initState() {
    super.initState();
    _load();
    libraryChanged.addListener(_load);
    WidgetsBinding.instance.addPostFrameCallback((_) => maybeShowBatteryPrompt(context, db));
  }

  @override
  void dispose() {
    libraryChanged.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    var novels = await db.novels();
    if (mounted) setState(() => _novels = novels);
    // Novels sem capa guardada (adicionadas antes, ou cuja capa falhou): baixa uma vez.
    var saved = false;
    for (final n in novels.where((n) => n.cover == null && n.coverUrl.isNotEmpty)) {
      if (!_coverTried.add(n.id)) continue;
      final image = await loadCover(n.coverUrl);
      if (image == null) continue;
      await db.saveCover(n.id, image);
      saved = true;
    }
    if (saved) {
      novels = await db.novels();
      if (mounted) setState(() => _novels = novels);
    }
  }

  Future<void> _refresh() async {
    final result = await checkAll(db, onNew: notifyNew);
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
      libraryChanged.value++;
    }
  }

  Future<void> _open(NovelRow n) async {
    await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => NovelPage(novelId: n.id)));
    await _load();
  }

  Widget _card(NovelRow n) {
    final scheme = Theme.of(context).colorScheme;
    final stale = staleLabel(n.checkedAt, DateTime.now());
    return Semantics(
      button: true,
      label: '${n.title}${n.unread > 0 ? ', ${n.unread} capítulos não lidos' : ''}',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _open(n),
        onLongPress: () => _remove(n),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 2 / 3,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    coverImage(n.coverUrl, n.cover),
                    if (n.unread > 0)
                      Positioned(
                        top: 6,
                        right: 6,
                        child: Container(
                          constraints: const BoxConstraints(minWidth: 22),
                          height: 22,
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          alignment: Alignment.center,
                          decoration:
                              BoxDecoration(color: scheme.primary, borderRadius: BorderRadius.circular(11)),
                          child: Text('${n.unread}',
                              style: TextStyle(
                                  fontSize: 11.5, fontWeight: FontWeight.w700, color: scheme.onPrimary)),
                        ),
                      ),
                    Positioned(
                      left: 6,
                      bottom: 9,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
                        decoration: BoxDecoration(
                            color: const Color(0xD1141210), borderRadius: BorderRadius.circular(4)),
                        child: const Text('NOVEL',
                            style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, letterSpacing: .76)),
                      ),
                    ),
                    // Progresso de leitura.
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: 3,
                      child: ColoredBox(
                        color: const Color(0x73000000),
                        child: FractionallySizedBox(
                          alignment: Alignment.centerLeft,
                          widthFactor: n.total == 0 ? 0 : (n.pointerOrd / n.total).clamp(0, 1).toDouble(),
                          child: ColoredBox(color: scheme.primary),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 7),
            Text(n.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, height: 1.25)),
            if (stale != null) Text(stale, style: TextStyle(fontSize: 11.5, color: scheme.error)),
          ],
        ),
      ),
    );
  }

  Widget _row(NovelRow n) {
    final scheme = Theme.of(context).colorScheme;
    final stale = staleLabel(n.checkedAt, DateTime.now());
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 22),
      leading: cover(n.coverUrl, n.cover),
      title: Text(n.title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
      subtitle: Text(stale ?? 'Cap. ${n.pointerOrd} de ${n.total}',
          style: TextStyle(fontSize: 12.5, color: stale == null ? scheme.onSurfaceVariant : scheme.error)),
      trailing: n.unread > 0 ? Badge(label: Text('${n.unread}')) : null,
      onTap: () => _open(n),
      onLongPress: () => _remove(n),
    );
  }

  @override
  Widget build(BuildContext context) {
    final novels = _novels;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final unread = novels?.fold<int>(0, (a, n) => a + n.unread) ?? 0;
    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ScreenTitle('Biblioteca', actions: [
            IconButton(
              icon: Icon(_grid ? Symbols.view_list_rounded : Symbols.grid_view_rounded),
              tooltip: _grid ? 'Ver em lista' : 'Ver em grade',
              onPressed: () => setState(() => _grid = !_grid),
            ),
          ]),
          if (novels != null && novels.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 14, 22, 12),
              child: Text(
                '${novels.length} ${novels.length == 1 ? 'obra' : 'obras'} · $unread capítulos novos',
                style: TextStyle(fontSize: 12.5, color: muted),
              ),
            ),
          Expanded(
            child: novels == null
                ? const SizedBox.shrink()
                : RefreshIndicator(
                    onRefresh: _refresh,
                    child: novels.isEmpty
                        // ListView para o gesto de puxar funcionar mesmo vazio.
                        ? ListView(
                            padding: const EdgeInsets.fromLTRB(40, 60, 40, 130),
                            children: [
                              const Icon(Symbols.book_5_rounded, size: 36, color: shokoFaint),
                              const SizedBox(height: 10),
                              Text('Nada por aqui',
                                  textAlign: TextAlign.center,
                                  style: GoogleFonts.instrumentSerif(fontSize: 24)),
                              const SizedBox(height: 10),
                              Text('Adicione sua primeira obra pela aba Explorar.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(fontSize: 13.5, height: 1.5, color: muted)),
                            ],
                          )
                        : _grid
                            ? GridView.count(
                                crossAxisCount: 3,
                                mainAxisSpacing: 18,
                                crossAxisSpacing: 12,
                                // Capa 2:3 mais duas linhas de título e o aviso de checagem.
                                childAspectRatio: .5,
                                padding: const EdgeInsets.fromLTRB(22, 0, 22, 130),
                                children: novels.map(_card).toList(),
                              )
                            : ListView(
                                padding: const EdgeInsets.only(bottom: 130),
                                children: novels.map(_row).toList(),
                              ),
                  ),
          ),
        ],
      ),
    );
  }
}
