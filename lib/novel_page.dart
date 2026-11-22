import 'package:material_ui/material_ui.dart';

import 'checker.dart' show downloadChapters;
import 'db.dart';
import 'gaps.dart';
import 'main.dart' show db;
import 'reader_page.dart';
import 'translator.dart' show autoTranslator;

class NovelPage extends StatefulWidget {
  final int novelId;
  const NovelPage({super.key, required this.novelId});

  @override
  State<NovelPage> createState() => _NovelPageState();
}

class _NovelPageState extends State<NovelPage> {
  NovelRow? _novel;
  List<ChapterRow> _chapters = const [];
  Map<int, Gap> _gaps = const {}; // ord do capítulo depois da falha -> falha

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final novel = await db.novel(widget.novelId);
    final chapters = await db.chapters(widget.novelId);
    final detect = await db.getSetting(detectGapsKey) == '1';
    if (mounted) {
      setState(() {
        _novel = novel;
        _chapters = chapters;
        // A lista vem do mais novo para o mais antigo; a detecção lê na ordem de leitura.
        _gaps = detect
            ? {for (final g in findGaps(chapters.reversed.map((c) => (c.ord, c.title)))) g.beforeOrd: g}
            : const {};
      });
    }
  }

  bool _downloading = false;

  /// Baixa os próximos 20 capítulos a partir do ponto de leitura.
  Future<void> _download() async {
    final novel = _novel;
    if (novel == null || _downloading) return;
    setState(() => _downloading = true);
    final n = await downloadChapters(db, novel.id,
        afterOrd: novel.pointerOrd, translate: await autoTranslator(db));
    if (!mounted) return;
    setState(() => _downloading = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(n == 0 ? 'Nenhum capítulo baixado' : '$n capítulo(s) prontos para ler sem internet')));
  }

  Future<void> _read(int ord) async {
    await Navigator.push(
        context, MaterialPageRoute<void>(builder: (_) => ReaderPage(novelId: widget.novelId, ord: ord)));
    await _load();
  }

  Future<void> _chapterMenu(ChapterRow c) async {
    final set = await showModalBottomSheet<bool>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListTile(
          leading: const Icon(Icons.bookmark),
          title: const Text('Marcar como ponto de leitura'),
          onTap: () => Navigator.pop(ctx, true),
        ),
      ),
    );
    if (set == true) {
      await db.setPointer(widget.novelId, c.ord);
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final novel = _novel;
    if (novel == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final current = _chapters.where((c) => c.ord == novel.pointerOrd).firstOrNull;
    return Scaffold(
      appBar: AppBar(title: Text(novel.title), actions: [
        _downloading
            ? const Padding(
                padding: EdgeInsets.all(14),
                child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)))
            : IconButton(
                icon: const Icon(Icons.download), tooltip: 'Baixar os próximos 20 capítulos', onPressed: _download),
      ]),
      body: Column(
        children: [
          if (_chapters.isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: FilledButton.icon(
                icon: const Icon(Icons.play_arrow),
                label: Text(current == null ? 'Começar' : 'Continuar: ${current.title}',
                    overflow: TextOverflow.ellipsis),
                onPressed: () => _read(current?.ord ?? 1),
              ),
            ),
          if (_gaps.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                'Capítulos faltando na numeração: ${_gaps.values.fold(0, (sum, g) => sum + g.count)}',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          Expanded(
            child: ListView.builder(
              itemCount: _chapters.length,
              itemBuilder: (_, i) {
                final c = _chapters[i];
                final gap = _gaps[c.ord];
                return ListTile(
                  title: Text(c.title),
                  subtitle: gap == null
                      ? null
                      : Text(
                          gap.count == 1
                              ? 'Falta o capítulo ${gap.from} antes deste'
                              : 'Faltam ${gap.count} capítulos antes deste (${gap.from} a ${gap.to})',
                          style: TextStyle(color: Theme.of(context).colorScheme.error),
                        ),
                  selected: c.ord == novel.pointerOrd,
                  trailing: c.ord > novel.pointerOrd ? const Text('novo') : null,
                  onTap: () => _read(c.ord),
                  onLongPress: () => _chapterMenu(c),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
