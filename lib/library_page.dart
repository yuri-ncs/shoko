import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import 'package:material_ui/material_ui.dart';

import 'add_page.dart';
import 'battery_prompt.dart';
import 'checker.dart';
import 'db.dart';
import 'browser_client.dart';
import 'freewebnovel.dart' show httpClient;
import 'gaps.dart' show detectGapsKey;
import 'main.dart' show db;
import 'novel_page.dart';
import 'session.dart';
import 'translator.dart';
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
    ? const Icon(Icons.menu_book)
    : Image.memory(bytes, fit: BoxFit.cover, errorBuilder: (_, _, _) => const Icon(Icons.menu_book));

/// Capa pequena. Com [saved] (capa guardada no banco) não usa a rede.
Widget cover(String url, [Uint8List? saved]) => SizedBox(
      width: 40,
      height: 56,
      child: saved != null || url.isEmpty
          ? _image(saved)
          : FutureBuilder<Uint8List?>(
              future: _covers[url] ??= loadCover(url),
              builder: (_, snap) => _image(snap.data),
            ),
    );

class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key});

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  List<NovelRow>? _novels;
  final _coverTried = <int>{}; // uma tentativa de baixar a capa por abertura do app

  @override
  void initState() {
    super.initState();
    _load();
    WidgetsBinding.instance.addPostFrameCallback((_) => maybeShowBatteryPrompt(context, db));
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
      await _load();
    }
  }

  void _say(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _exportBackup() async {
    final bytes = utf8.encode(jsonEncode(await db.exportData()));
    final saved = await FilePicker.saveFile(
        fileName: 'shoko-backup.json', bytes: Uint8List.fromList(bytes), mimeType: 'application/json');
    if (saved != null) _say('Backup salvo');
  }

  Future<void> _importBackup() async {
    final file = await FilePicker.pickFile();
    if (file == null) return;
    try {
      final bytes = await file.xFile.readAsBytes();
      final added = await db.importData(jsonDecode(utf8.decode(bytes)), DateTime.now());
      await _load();
      _say('Backup restaurado: $added novel(s) adicionada(s)');
    } on FormatException {
      _say('Esse arquivo não é um backup do Shoko');
    } on FileSystemException {
      _say('Não deu para ler o arquivo');
    }
  }

  Future<void> _translationSettings() async {
    var mode = await db.getSetting(translatorKey) ?? 'off';
    var auto = await db.getSetting(autoTranslateKey) == '1';
    final url = TextEditingController(text: await db.getSetting(aiUrlKey) ?? 'http://192.168.1.10:11434/v1');
    final model = TextEditingController(text: await db.getSetting(aiModelKey) ?? '');
    final key = TextEditingController(text: await readAiKey());
    if (!mounted) return;
    final save = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Tradução (inglês → português)'),
        content: StatefulBuilder(
          builder: (ctx, setState) => SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'off', label: Text('Não')),
                    ButtonSegment(value: 'device', label: Text('Aparelho')),
                    ButtonSegment(value: 'ai', label: Text('IA')),
                  ],
                  selected: {mode},
                  onSelectionChanged: (s) => setState(() => mode = s.first),
                ),
                const SizedBox(height: 8),
                if (mode == 'device')
                  const Text('Tradutor offline do Google. Baixa o modelo de português (cerca de 30 MB) uma vez.'),
                if (mode == 'ai') ...[
                  TextField(
                    controller: url,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(
                        labelText: 'Endereço da API', helperText: 'Ollama: http://IP-do-computador:11434/v1'),
                  ),
                  TextField(controller: model, decoration: const InputDecoration(labelText: 'Modelo')),
                  TextField(
                    controller: key,
                    obscureText: true,
                    decoration: const InputDecoration(
                        labelText: 'Chave da API', helperText: 'Deixe vazio para servidor próprio'),
                  ),
                ],
                if (mode != 'off')
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Traduzir automaticamente'),
                    subtitle: const Text('Ao abrir e ao baixar capítulos'),
                    value: auto,
                    onChanged: (v) => setState(() => auto = v),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Salvar')),
        ],
      ),
    );
    if (save == true) {
      await db.setSetting(translatorKey, mode);
      await db.setSetting(autoTranslateKey, auto ? '1' : '0');
      await db.setSetting(aiUrlKey, url.text.trim());
      await db.setSetting(aiModelKey, model.text.trim());
      await writeAiKey(key.text.trim());
      if (mode == 'device') {
        _say('Preparando o tradutor do aparelho…');
        try {
          await ensureDeviceModel();
          _say('Tradutor do aparelho pronto');
        } on Exception catch (e) {
          _say('Não deu para preparar o tradutor: ${e is TranslateException ? e.message : e}');
        }
      }
    }
    url.dispose();
    model.dispose();
    key.dispose();
  }

  Future<void> _settings() async {
    final oldUa = await customUserAgent(db);
    var detectGaps = await db.getSetting(detectGapsKey) == '1';
    final text = TextEditingController(text: oldUa);
    if (!mounted) return;
    final save = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Configurações'),
        content: StatefulBuilder(
          builder: (ctx, setState) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Detectar capítulos faltando'),
                subtitle: const Text('Avisa quando a numeração dos títulos pula'),
                value: detectGaps,
                onChanged: (v) => setState(() => detectGaps = v),
              ),
              // Navegador que o app anuncia ao site (User-Agent do WebView das requisições).
              TextField(
                controller: text,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Navegador anunciado (User-Agent)',
                  helperText: 'Vazio = o do navegador do aparelho',
                ),
              ),
              const SizedBox(height: 12),
              TextButton.icon(
                  icon: const Icon(Icons.translate),
                  label: const Text('Tradução dos capítulos'),
                  onPressed: () {
                    Navigator.pop(ctx, false);
                    _translationSettings();
                  }),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  TextButton(
                      onPressed: () {
                        Navigator.pop(ctx, false);
                        _exportBackup();
                      },
                      child: const Text('Exportar backup')),
                  TextButton(
                      onPressed: () {
                        Navigator.pop(ctx, false);
                        _importBackup();
                      },
                      child: const Text('Importar backup')),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Salvar')),
        ],
      ),
    );
    if (save == true) {
      await db.setSetting(detectGapsKey, detectGaps ? '1' : '0');
      final ua = text.text.trim();
      if (ua != oldUa) {
        await setCustomUserAgent(db, ua);
        httpClient = BrowserClient(ua);
      }
    }
    text.dispose();
  }

  Widget _tile(NovelRow n) {
    final stale = staleLabel(n.checkedAt, DateTime.now());
    return ListTile(
      leading: cover(n.coverUrl, n.cover),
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
        IconButton(icon: const Icon(Icons.settings), tooltip: 'Configurações', onPressed: _settings),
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
