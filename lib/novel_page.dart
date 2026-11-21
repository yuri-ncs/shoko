import 'package:material_ui/material_ui.dart';

import 'db.dart';
import 'main.dart' show db;
import 'reader_page.dart';

class NovelPage extends StatefulWidget {
  final int novelId;
  const NovelPage({super.key, required this.novelId});

  @override
  State<NovelPage> createState() => _NovelPageState();
}

class _NovelPageState extends State<NovelPage> {
  NovelRow? _novel;
  List<ChapterRow> _chapters = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final novel = await db.novel(widget.novelId);
    final chapters = await db.chapters(widget.novelId);
    if (mounted) {
      setState(() {
        _novel = novel;
        _chapters = chapters;
      });
    }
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
      appBar: AppBar(title: Text(novel.title)),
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
          Expanded(
            child: ListView.builder(
              itemCount: _chapters.length,
              itemBuilder: (_, i) {
                final c = _chapters[i];
                return ListTile(
                  title: Text(c.title),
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
