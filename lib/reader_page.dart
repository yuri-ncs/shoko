import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'db.dart';
import 'freewebnovel.dart';
import 'main.dart' show db;
import 'models.dart';
import 'translator.dart';
import 'verify_page.dart';

const _fontKey = 'font_size', _lineKey = 'line_height', _themeKey = 'reader_theme', _serifKey = 'reader_serif';

/// Fundo e texto de cada tema do leitor; null = cores do tema do app.
const _themes = <String, ({Color bg, Color fg})?>{
  'Escuro': null,
  'Preto': (bg: Color(0xFF000000), fg: Color(0xFFBDBDBD)),
  'Sépia': (bg: Color(0xFFF4ECD8), fg: Color(0xFF5B4636)),
};

/// Quanto arrastar além do fim do capítulo para abrir o próximo.
const _pullToAdvance = 140.0;

class ReaderPage extends StatefulWidget {
  final int novelId, ord;
  const ReaderPage({super.key, required this.novelId, required this.ord});

  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends State<ReaderPage> with WidgetsBindingObserver {
  ChapterRow? _chapter;
  ScrollController? _scroll;
  bool _failed = false, _hasNext = false, _leaving = false, _serif = false;
  bool _translated = false, _translating = false; // mostrando a tradução / traduzindo agora
  double _font = 18, _line = 1.6, _pull = 0;
  String _theme = 'Escuro';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WakelockPlus.enable(); // a tela não apaga no meio da leitura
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
    WakelockPlus.disable();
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
      final line = double.tryParse(await db.getSetting(_lineKey) ?? '') ?? 1.6;
      final theme = await db.getSetting(_themeKey);
      final serif = await db.getSetting(_serifKey) == '1';
      final auto = await db.getSetting(autoTranslateKey) == '1' && await db.getSetting(translatorKey) != 'off';
      if (!mounted) return;
      setState(() {
        _chapter = chapter;
        _hasNext = hasNext;
        _font = font;
        _line = line;
        _theme = _themes.containsKey(theme) ? theme! : 'Escuro';
        _serif = serif;
        _translated = auto && chapter?.translated != null;
        _scroll = ScrollController(
            initialScrollOffset: novel?.pointerOrd == widget.ord ? novel!.pointerOffset : 0);
      });
      // Tradução automática ligada e este capítulo ainda sem tradução: faz agora.
      if (auto && chapter?.translated == null) _toggleTranslation();
    } on Exception catch (e) {
      if (!mounted) return;
      if (e is FetchException && e.blocked && !retried && await verifySite(context)) {
        return _load(retried: true);
      }
      if (mounted) setState(() => _failed = true);
    }
  }

  void _say(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  /// Alterna entre original e tradução; traduz e guarda na primeira vez.
  Future<void> _toggleTranslation() async {
    final chapter = _chapter;
    if (chapter == null || _translating) return;
    if (_translated || chapter.translated != null) {
      setState(() => _translated = !_translated);
      return;
    }
    final translate = await currentTranslator(db);
    if (!mounted) return;
    if (translate == null) {
      _say('Escolha um tradutor em Configurações › Tradução');
      return;
    }
    setState(() => _translating = true);
    try {
      await db.saveTranslation(chapter.id, await translate(chapter.content ?? ''));
      final fresh = await db.chapter(widget.novelId, widget.ord);
      if (mounted) {
        setState(() {
          _chapter = fresh;
          _translated = true;
        });
      }
    } on Exception catch (e) {
      _say('Não deu para traduzir: ${e is TranslateException ? e.message : e}');
    } finally {
      if (mounted) setState(() => _translating = false);
    }
  }

  void _go(int ord) {
    if (_leaving) return;
    _leaving = true;
    Navigator.pushReplacement(
        context, MaterialPageRoute<void>(builder: (_) => ReaderPage(novelId: widget.novelId, ord: ord)));
  }

  /// Continuar arrastando depois do fim do capítulo abre o próximo.
  bool _onScroll(ScrollNotification n) {
    if (n is OverscrollNotification && n.overscroll > 0 && _hasNext) {
      _pull += n.overscroll;
      if (_pull >= _pullToAdvance) _go(widget.ord + 1);
    } else if (n is ScrollEndNotification || n is ScrollUpdateNotification) {
      _pull = 0;
    }
    return false;
  }

  /// Painel "Aa": tamanho, espaçamento, tema e serifa. Cada mudança vale na hora.
  void _appearance() {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, sheetSetState) {
          void change(String key, String value, VoidCallback apply) {
            setState(apply);
            sheetSetState(() {});
            db.setSetting(key, value);
          }

          Widget stepper(String label, String value, VoidCallback minus, VoidCallback plus) => Row(
                children: [
                  Expanded(child: Text(label)),
                  IconButton(onPressed: minus, icon: const Icon(Icons.remove), tooltip: 'Diminuir'),
                  SizedBox(width: 40, child: Text(value, textAlign: TextAlign.center)),
                  IconButton(onPressed: plus, icon: const Icon(Icons.add), tooltip: 'Aumentar'),
                ],
              );

          void font(double d) {
            final v = (_font + d).clamp(12, 32).toDouble();
            change(_fontKey, '$v', () => _font = v);
          }

          void line(double d) {
            final v = double.parse((_line + d).clamp(1.2, 2.4).toStringAsFixed(1));
            change(_lineKey, '$v', () => _line = v);
          }

          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  stepper('Tamanho da letra', _font.toStringAsFixed(0), () => font(-2), () => font(2)),
                  stepper('Espaçamento', _line.toStringAsFixed(1), () => line(-0.2), () => line(0.2)),
                  const SizedBox(height: 8),
                  SegmentedButton<String>(
                    segments: [for (final t in _themes.keys) ButtonSegment(value: t, label: Text(t))],
                    selected: {_theme},
                    onSelectionChanged: (s) => change(_themeKey, s.first, () => _theme = s.first),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Letra com serifa'),
                    value: _serif,
                    onChanged: (v) => change(_serifKey, v ? '1' : '0', () => _serif = v),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final chapter = _chapter;
    final colors = _themes[_theme];
    return Scaffold(
      backgroundColor: colors?.bg,
      appBar: AppBar(
        title: Text(chapter?.title ?? ''),
        actions: [
          _translating
              ? const Padding(
                  padding: EdgeInsets.all(14),
                  child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)))
              : IconButton(
                  onPressed: _toggleTranslation,
                  isSelected: _translated,
                  tooltip: _translated ? 'Ver original' : 'Traduzir para português',
                  icon: const Icon(Icons.translate),
                  selectedIcon: const Icon(Icons.g_translate)),
          IconButton(onPressed: _appearance, tooltip: 'Aparência da leitura', icon: const Icon(Icons.text_fields)),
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
              : NotificationListener<ScrollNotification>(
                  onNotification: _onScroll,
                  child: SingleChildScrollView(
                    controller: _scroll,
                    // Rolável mesmo com capítulo curto, para o gesto de avançar existir.
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SelectableText(
                          (_translated ? chapter.translated : null) ?? chapter.content ?? '',
                          style: TextStyle(
                            fontSize: _font,
                            height: _line,
                            color: colors?.fg,
                            fontFamily: _serif ? 'serif' : null,
                          ),
                        ),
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
                        if (_hasNext)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 24),
                            child: Text('Continue arrastando para o próximo capítulo',
                                textAlign: TextAlign.center, style: TextStyle(color: colors?.fg)),
                          ),
                      ],
                    ),
                  ),
                ),
    );
  }
}
