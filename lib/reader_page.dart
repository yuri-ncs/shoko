import 'package:material_ui/material_ui.dart';

import 'db.dart';
import 'freewebnovel.dart';
import 'main.dart' show db;
import 'models.dart';
import 'verify_page.dart';

const _fontKey = 'font_size';

class ReaderPage extends StatefulWidget {
  final int novelId, ord;
  const ReaderPage({super.key, required this.novelId, required this.ord});

  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends State<ReaderPage> with WidgetsBindingObserver {
  ChapterRow? _chapter;
  ScrollController? _scroll;
  bool _failed = false, _hasNext = false;
  double _font = 18;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) _savePosition();
  }

  @override
  void deactivate() {
    _savePosition(); // ainda há posição de rolagem aqui; em dispose já não
    super.deactivate();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scroll?.dispose();
    super.dispose();
  }

  void _savePosition() {
    final s = _scroll;
    if (s != null && s.hasClients) db.saveScroll(widget.novelId, widget.ord, s.offset);
  }

  Future<void> _load({bool retried = false}) async {
    setState(() => _failed = false);
    try {
      var chapter = await db.chapter(widget.novelId, widget.ord);
      if (chapter == null) throw const ParseException('capítulo removido');
      if (chapter.content == null) {
        final content = await fetchChapter(chapter.url);
        await db.saveContent(chapter.id, content.text);
        chapter = await db.chapter(widget.novelId, widget.ord);
      }
      // Só conta como aberto depois que o texto existe.
      await db.openChapter(widget.novelId, widget.ord);
      final novel = await db.novel(widget.novelId);
      final hasNext = await db.chapter(widget.novelId, widget.ord + 1) != null;
      final font = double.tryParse(await db.getSetting(_fontKey) ?? '') ?? 18;
      if (!mounted) return;
      setState(() {
        _chapter = chapter;
        _hasNext = hasNext;
        _font = font;
        _scroll = ScrollController(
            initialScrollOffset: novel?.pointerOrd == widget.ord ? novel!.pointerOffset : 0);
      });
    } on Exception catch (e) {
      if (e is! FetchException && e is! ParseException) rethrow;
      if (!mounted) return;
      if (e is FetchException && e.blocked && !retried && await verifySite(context)) {
        return _load(retried: true);
      }
      if (mounted) setState(() => _failed = true);
    }
  }

  void _setFont(double delta) {
    setState(() => _font = (_font + delta).clamp(12, 32).toDouble());
    db.setSetting(_fontKey, '$_font');
  }

  void _go(int ord) => Navigator.pushReplacement(
      context, MaterialPageRoute<void>(builder: (_) => ReaderPage(novelId: widget.novelId, ord: ord)));

  @override
  Widget build(BuildContext context) {
    final chapter = _chapter;
    return Scaffold(
      appBar: AppBar(
        title: Text(chapter?.title ?? ''),
        actions: [
          IconButton(onPressed: () => _setFont(-2), tooltip: 'Diminuir fonte', icon: const Icon(Icons.text_decrease)),
          IconButton(onPressed: () => _setFont(2), tooltip: 'Aumentar fonte', icon: const Icon(Icons.text_increase)),
        ],
      ),
      body: _failed
          ? Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Text('Não deu para carregar o capítulo'),
                const SizedBox(height: 12),
                FilledButton(onPressed: () => _load(), child: const Text('Tentar de novo')),
              ]),
            )
          : chapter == null
              ? const Center(child: CircularProgressIndicator())
              : SingleChildScrollView(
                  controller: _scroll,
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SelectableText(chapter.content ?? '', style: TextStyle(fontSize: _font, height: 1.6)),
                      const SizedBox(height: 24),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          TextButton(
                              onPressed: widget.ord > 1 ? () => _go(widget.ord - 1) : null,
                              child: const Text('← Anterior')),
                          TextButton(
                              onPressed: _hasNext ? () => _go(widget.ord + 1) : null,
                              child: const Text('Próximo →')),
                        ],
                      ),
                    ],
                  ),
                ),
    );
  }
}
