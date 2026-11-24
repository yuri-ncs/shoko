import 'dart:typed_data';

import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'checker.dart' show sourceOf, translatesSource;
import 'source.dart' show SourceMissing;
import 'sources.dart' show sourceOrigin, sourceRegistry;
import 'db.dart';
import 'gaps.dart';
import 'l10n.dart';
import 'library_page.dart' show coverImage;
import 'main.dart' show db;
import 'models.dart';
import 'shelves.dart';
import 'settings_pages.dart';
import 'theme.dart';
import 'translator.dart';
import 'verify_page.dart';

const _fontKey = 'font_size',
    _lineKey = 'line_height',
    _themeKey = 'reader_theme',
    _serifKey = 'reader_serif';

/// How far to drag past the end of the chapter to open the next one.
const _pullToAdvance = 140.0;

/// Novel reader (screen 08): "Aa" opens the settings, translation strip on top.
class ReaderPage extends StatefulWidget {
  final int novelId, ord;
  const ReaderPage({super.key, required this.novelId, required this.ord});

  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends State<ReaderPage> with WidgetsBindingObserver {
  ChapterRow? _chapter, _next;
  String _novelTitle = '', _coverUrl = '', _error = '';
  String _chapterUrl = ''; // for "Open in browser" when the source fails
  Uint8List? _cover;
  Gap? _gapAhead; // first gap after this chapter, if the detector is on
  bool _autoAdvance = true;
  ScrollController? _scroll;
  bool _finished = false; // already marked this chapter as read
  final _progress = ValueNotifier<double>(0); // 0..1 of the chapter
  bool _failed = false,
      _hasNext = false,
      _leaving = false,
      _serif = true,
      _sheetOpen = false;
  bool _translated = false,
      _translating = false; // showing the translation / translating right now
  double _font = 18, _pull = 0;
  int _line = 1, _theme = 2; // indices in readerLineHeights and readerPalettes

  // Screen 44 defaults: follow the app theme, margins, justify, progress footer.
  bool _follow = false, _justify = false, _showProgress = true;
  // Pages mode (a tap advances one screen) and hold to see the original.
  bool _pages = false, _hold = true, _peek = false;
  int _margin = 1;
  ReaderPalette get _p =>
      readerPalettes[_follow ? (palette.light ? 0 : 2) : _theme];

  @override
  void initState() {
    super.initState();
    translationPartial.addListener(_onPartial);
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) _savePosition();
  }

  @override
  void deactivate() {
    _savePosition(); // a scroll position still exists here; not in dispose
    super.deactivate();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    WakelockPlus.disable();
    _scroll?.dispose();
    translationPartial.removeListener(_onPartial);
    _progress.dispose();
    super.dispose();
  }

  /// Where you are in the chapter, from 0 to 1. Storing the fraction (not the
  /// pixels) keeps the position valid even if the text changes height:
  /// translation, font size, margins.
  double? get _fraction {
    final s = _scroll;
    if (s == null || !s.hasClients) return null;
    final max = s.position.maxScrollExtent;
    return max <= 0 ? null : (s.offset / max).clamp(0.0, 1.0);
  }

  DateTime _savedAt = DateTime(0);

  void _savePosition() {
    // Translation still arriving means half the text: the fraction would lie.
    final f = _partial != null ? null : _fraction;
    if (f != null && !anonymous.value) {
      _savedAt = DateTime.now();
      db.saveScroll(widget.novelId, widget.ord, f);
    }
  }

  /// Moves the scroll to fraction [f] once the new text has been drawn.
  double? _anchor; // fraction to hold until you scroll on your own

  void _restore(double? f) {
    if (f == null || f <= 0) return;
    _anchor = f;
    void jump() => WidgetsBinding.instance.addPostFrameCallback((_) {
      final s = _scroll;
      final at = _anchor;
      if (s == null || !s.hasClients || at == null) return;
      s.jumpTo(at * s.position.maxScrollExtent);
    });
    jump();
  }

  /// The chapter's height changed (the font finished loading, the translation
  /// arrived): until you scroll, return to the same point in the text. Without
  /// this the pixel position stays and the percentage drifts.
  bool _onMetrics(ScrollMetricsNotification n) {
    final at = _anchor;
    if (at != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final s = _scroll;
        if (s == null || !s.hasClients || _anchor == null) return;
        final target = at * s.position.maxScrollExtent;
        if ((target - s.offset).abs() > 1) s.jumpTo(target);
      });
    }
    return false;
  }

  void _onScrolled() {
    final s = _scroll;
    if (s == null || !s.hasClients) return;
    final max = s.position.maxScrollExtent;
    _progress.value = max <= 0 ? 1 : (s.offset / max).clamp(0, 1).toDouble();
    // Saves the position while reading (every 3 s), not only on exit: if
    // Android kills the app, the spot isn't lost.
    if (DateTime.now().difference(_savedAt).inSeconds >= 3) _savePosition();
    // Read = reached the end. Opening and leaving midway keeps the chapter unread.
    if (!_finished && max > 0 && s.offset >= max * .97 && !anonymous.value) {
      _finished = true;
      db.finishChapter(widget.novelId, widget.ord);
    }
  }

  bool _retrying = false; // retrying, with the error card still on screen

  Future<void> _load({bool retried = false}) async {
    // After a failure, the card stays and the button becomes "Trying…".
    setState(() => _retrying = _failed);
    try {
      var chapter = await db.chapter(widget.novelId, widget.ord);
      if (chapter == null) throw ParseException(t('chapter removed'));
      _chapterUrl = chapter.url;
      if (chapter.content == null) {
        final owner = await db.novel(widget.novelId);
        if (owner == null) throw ParseException(t('novel removed'));
        final content = await sourceOf(owner).chapter(chapter.url);
        await db.saveContent(chapter.id, content.text, published: content.date);
        chapter = await db.chapter(widget.novelId, widget.ord);
      }
      // Only counts as opened once the text exists.
      if (!anonymous.value) {
        await db.openChapter(widget.novelId, widget.ord);
        await db.addHistory(
          widget.novelId,
          widget.ord,
          chapter?.title ?? '',
          DateTime.now(),
        );
      }
      final novel = await db.novel(widget.novelId);
      final next = await db.chapter(widget.novelId, widget.ord + 1);
      final autoAdvance = await db.getSetting(autoAdvanceKey) != '0';
      Gap? gapAhead;
      if (await db.getSetting(detectGapsKey) == '1') {
        final all = await db.chapters(widget.novelId);
        gapAhead = findGaps(
          all.reversed.map((c) => (c.ord, c.title)),
        ).where((g) => g.beforeOrd > widget.ord).firstOrNull;
      }
      final font = double.tryParse(await db.getSetting(_fontKey) ?? '') ?? 18;
      final line =
          double.tryParse(await db.getSetting(_lineKey) ?? '') ??
          readerLineHeights[1];
      final theme = await db.getSetting(_themeKey);
      final serif = await db.getSetting(_serifKey) != '0';
      _follow = await db.getSetting(readerFollowAppKey) == '1';
      _justify = await db.getSetting(readerJustifyKey) == '1';
      _pages = await db.getSetting(readerModeKey) == '1';
      _hold = await db.getSetting(readerHoldOriginalKey) != '0';
      _showProgress = await db.getSetting(readerProgressKey) != '0';
      _margin = (int.tryParse(await db.getSetting(readerMarginKey) ?? '') ?? 1)
          .clamp(0, 2);
      // Profile settings: keep the screen on and delete what has been read.
      if (await db.getSetting(keepScreenOnKey) != '0') WakelockPlus.enable();
      if (await db.getSetting(autoDeleteReadKey) == '1') {
        await db.clearReadContent(widget.novelId);
      }
      // A novel from a Portuguese source is already in the reading language.
      final from = sourceRegistry.byId(
        (await db.novel(widget.novelId))?.source ?? '',
      );
      final auto =
          await db.getSetting(autoTranslateKey) == '1' &&
          await db.getSetting(translatorKey) != 'off' &&
          (from == null || translatesSource(from));
      if (!mounted) return;
      final themeIndex = readerPalettes.indexWhere((p) => p.label == theme);
      setState(() {
        _failed = false;
        _retrying = false;
        _chapter = chapter;
        _novelTitle = novel?.title ?? '';
        _coverUrl = novel?.coverUrl ?? '';
        _cover = novel?.cover;
        _next = next;
        _hasNext = next != null;
        _autoAdvance = autoAdvance;
        _gapAhead = gapAhead;
        _font = font.clamp(14, 26).toDouble();
        // The stored value closest to one of the three spacings.
        _line = [0, 1, 2].reduce(
          (a, b) =>
              (readerLineHeights[a] - line).abs() <=
                  (readerLineHeights[b] - line).abs()
              ? a
              : b,
        );
        _theme = themeIndex < 0 ? 2 : themeIndex;
        _serif = serif;
        _translated = auto && chapter?.translated != null;
        final saved = novel?.pointerOrd == widget.ord
            ? novel!.pointerOffset
            : 0.0;
        // Values above 1 are old positions, stored in pixels.
        _scroll = ScrollController(initialScrollOffset: saved > 1 ? saved : 0)
          ..addListener(_onScrolled);
        _resumeAt = saved > 1 ? 0 : saved;
      });
      _restore(_resumeAt);
      WidgetsBinding.instance.addPostFrameCallback((_) => _onScrolled());
      // Auto-translate on and this chapter not translated yet: do it now.
      if (auto && chapter?.translated == null) _toggleTranslation();
      if (auto && chapter?.translated != null) _warmNext();
    } on Exception catch (e) {
      final sourceId = (await db.novel(widget.novelId))?.source;
      if (!mounted) return;
      if (e is FetchException && e.blocked && !retried) {
        final origin = sourceOrigin(sourceId);
        if (await verifySite(context, origin: origin)) {
          return _load(retried: true);
        }
      }
      if (!mounted) return;
      if (mounted) {
        setState(() {
          _retrying = false;
          _failed = true;
          final name =
              sourceRegistry.byId(sourceId ?? '')?.name ?? t('The source');
          _error = switch (e) {
            SourceMissing() => t(
              'This novel has no source: only chapters already downloaded open. '
              'Add the source again in Settings → Sources.',
            ),
            FetchException(:final message) =>
              '${t('{name} did not respond', {'name': name})}\n$message',
            ParseException(:final message) =>
              '${t('{name} did not respond', {'name': name})}\n$message',
            _ => '${t('{name} did not respond', {'name': name})}\n$e',
          };
        });
      }
    }
  }

  void _say(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  /// Toggles original/translation; translates and stores it the first time.
  Future<void> _toggleTranslation() async {
    final chapter = _chapter;
    if (chapter == null || _translating) return;
    if (_translated || chapter.translated != null) {
      final at = _fraction;
      setState(() => _translated = !_translated);
      _restore(at); // same point of the chapter in the other language
      return;
    }
    // Already being translated (prefetched by the previous chapter): just wait.
    final pending = inFlightTranslations[chapter.id];
    if (pending != null) {
      setState(() => _translating = true);
      await pending;
      final fresh = await db.chapter(widget.novelId, widget.ord);
      if (mounted) {
        final at = _fraction;
        setState(() {
          _chapter = fresh;
          _translated = fresh?.translated != null;
          _translating = false;
          _partial = null;
        });
        _restore(at);
        _warmNext();
      }
      return;
    }
    final translate = await currentTranslator(db);
    if (!mounted) return;
    if (translate == null) {
      _say(t('Choose a translator in Profile › Chapter translation'));
      return;
    }
    setState(() => _translating = true);
    try {
      await db.saveTranslation(
        chapter.id,
        await translate(chapter.content ?? ''),
      );
      final fresh = await db.chapter(widget.novelId, widget.ord);
      if (mounted) {
        // Showing the partial excerpt, you're reading from the start: keep the
        // pixels. Without a partial (resuming midway), keep the chapter point.
        final at = _partial == null ? _fraction : null;
        setState(() {
          _chapter = fresh;
          _translated = true;
          _partial = null;
        });
        _restore(at);
        _warmNext();
      }
    } on Exception catch (e) {
      _say(
        t('Could not translate: {error}', {
          'error': e is TranslateException ? e.message : e,
        }),
      );
    } finally {
      if (mounted) {
        setState(() {
          _translating = false;
          _partial = null;
        });
      }
    }
  }

  double _resumeAt = 0; // fraction stored when this chapter was opened
  String? _partial; // start of the translation, while the rest is still coming
  static bool _warming = false;

  void _onPartial() {
    final v = translationPartial.value;
    if (v == null || !_translating || !mounted) return;
    // Resuming mid-chapter, the partial excerpt (just the start) would move
    // you out of place: wait for the whole translation.
    if (_resumeAt > .05) return;
    if (v.$1 == (_chapter?.content ?? '').hashCode) {
      setState(() => _partial = v.$2);
    }
  }

  /// With auto-translate on, prefetches the next chapter's translation while
  /// you read this one: by the time you get there, it's ready.
  Future<void> _warmNext() async {
    final next = _next;
    if (next == null || _warming) return;
    if (await db.getSetting(autoTranslateKey) != '1') return;
    final translate = await currentTranslator(db);
    final row = await db.chapter(widget.novelId, next.ord);
    if (translate == null || row == null || row.translated != null) return;
    if (inFlightTranslations.containsKey(row.id)) return;
    _warming = true;
    final job = () async {
      try {
        var content = row.content;
        if (content == null) {
          final owner = await db.novel(widget.novelId);
          if (owner == null) return;
          final fetched = await sourceOf(owner).chapter(row.url);
          content = fetched.text;
          await db.saveContent(row.id, content, published: fetched.date);
        }
        await db.saveTranslation(row.id, await translate(content));
      } on Exception catch (e) {
        await db.addLog(
          logWarning,
          t('Translation'),
          t('next chapter: {error}', {'error': e}),
        );
      }
    }();
    inFlightTranslations[row.id] = job;
    await job;
    inFlightTranslations.remove(row.id);
    _warming = false;
  }

  void _go(int ord) {
    if (_leaving) return;
    _leaving = true;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ReaderPage(novelId: widget.novelId, ord: ord),
      ),
    );
  }

  /// Dragging further past the end of the chapter opens the next one.
  void _turnPage(TapUpDetails d) {
    final s = _scroll;
    if (s == null || !s.hasClients) return;
    final forward = d.globalPosition.dx > MediaQuery.sizeOf(context).width * .4;
    // A bit less than the full screen: the last line becomes the first.
    final step = s.position.viewportDimension * .88 * (forward ? 1 : -1);
    final target = (s.offset + step).clamp(0.0, s.position.maxScrollExtent);
    if (MediaQuery.disableAnimationsOf(context)) {
      s.jumpTo(target);
    } else {
      s.animateTo(
        target,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    }
  }

  bool _onScroll(ScrollNotification n) {
    // Scrolled by finger: from here on its position counts, not the stored one.
    if (n is UserScrollNotification) _anchor = null;
    if (n is OverscrollNotification &&
        n.overscroll > 0 &&
        _hasNext &&
        _autoAdvance) {
      _pull += n.overscroll;
      if (_pull >= _pullToAdvance) _go(widget.ord + 1);
    } else if (n is ScrollEndNotification || n is ScrollUpdateNotification) {
      _pull = 0;
    }
    return false;
  }

  /// "Aa" sheet: theme, size, font, spacing and translation. Applies instantly.
  Future<void> _appearance() async {
    setState(() => _sheetOpen = true);
    await showModalBottomSheet<void>(
      context: context,
      sheetAnimationStyle: shokoSheetMotion,
      barrierColor:
          Colors.transparent, // the text stays visible to see the effect
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, sheetSetState) {
          final p = _p;
          void change(String key, String value, VoidCallback apply) {
            setState(apply);
            sheetSetState(() {});
            db.setSetting(key, value);
          }

          BoxDecoration pill(bool on, {double radius = 20}) => BoxDecoration(
            color: on ? p.chip : Colors.transparent,
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(color: on ? accent : p.line),
          );
          Widget row(String label, Widget control) => Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w500,
                  color: p.fg,
                ),
              ),
              control,
            ],
          );
          Widget sizeStep(String semantics, double glyph, double delta) =>
              Semantics(
                button: true,
                label: semantics,
                child: InkWell(
                  customBorder: StadiumBorder(),
                  onTap: () {
                    final v = (_font + delta).clamp(14, 26).toDouble();
                    change(_fontKey, '$v', () => _font = v);
                  },
                  child: SizedBox(
                    width: 48,
                    height: 42,
                    child: Center(
                      child: ExcludeSemantics(
                        child: Text(
                          'A',
                          style: TextStyle(
                            fontSize: glyph,
                            fontWeight: FontWeight.w600,
                            color: p.fg,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );

          return Container(
            padding: EdgeInsets.fromLTRB(
              22,
              10,
              22,
              24 + MediaQuery.paddingOf(ctx).bottom,
            ),
            decoration: BoxDecoration(
              color: p.sheet,
              borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
              boxShadow: [
                BoxShadow(
                  color: Color(0x40000000),
                  blurRadius: 50,
                  offset: Offset(0, -18),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: p.line,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                SizedBox(height: 18),
                Row(
                  children: [
                    for (final (i, th) in readerPalettes.indexed) ...[
                      if (i > 0) SizedBox(width: 10),
                      Expanded(
                        child: Semantics(
                          button: true,
                          selected: i == _theme,
                          label: t('{name} theme', {'name': th.name}),
                          child: GestureDetector(
                            onTap: () =>
                                change(_themeKey, th.label, () => _theme = i),
                            child: Container(
                              height: 66,
                              decoration: BoxDecoration(
                                color: th.bg,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: i == _theme ? accent : p.line,
                                  width: i == _theme ? 2 : 1,
                                ),
                              ),
                              child: ExcludeSemantics(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(
                                      'Aa',
                                      style: GoogleFonts.instrumentSerif(
                                        fontSize: 24,
                                        height: 1,
                                        color: th.fg,
                                      ),
                                    ),
                                    SizedBox(height: 1),
                                    Text(
                                      th.name,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                        color: th.fg,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                SizedBox(height: 18),
                row(
                  t('Size'),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(color: p.line),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        sizeStep(t('Smaller text'), 14, -2),
                        SizedBox(
                          width: 30,
                          child: Text(
                            _font.toStringAsFixed(0),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: p.fg,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                        sizeStep(t('Larger text'), 21, 2),
                      ],
                    ),
                  ),
                ),
                SizedBox(height: 18),
                row(
                  t('Font'),
                  Row(
                    children: [
                      for (final (serif, label) in [
                        (true, t('Serif')),
                        (false, t('Sans serif')),
                      ]) ...[
                        if (!serif) SizedBox(width: 8),
                        GestureDetector(
                          onTap: () => change(
                            _serifKey,
                            serif ? '1' : '0',
                            () => _serif = serif,
                          ),
                          child: Container(
                            height: 40,
                            padding: EdgeInsets.symmetric(horizontal: 14),
                            alignment: Alignment.center,
                            decoration: pill(_serif == serif),
                            child: Text(
                              label,
                              style: readerTextStyle(
                                serif: serif,
                              ).copyWith(fontSize: 15, color: p.fg),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                SizedBox(height: 18),
                row(
                  t('Spacing'),
                  Row(
                    children: [
                      for (final (i, (icon, label)) in [
                        (Symbols.density_small_rounded, t('Tight spacing')),
                        (Symbols.density_medium_rounded, t('Medium spacing')),
                        (Symbols.density_large_rounded, t('Loose spacing')),
                      ].indexed) ...[
                        if (i > 0) SizedBox(width: 8),
                        GestureDetector(
                          onTap: () => change(
                            _lineKey,
                            '${readerLineHeights[i]}',
                            () => _line = i,
                          ),
                          child: Container(
                            width: 48,
                            height: 40,
                            decoration: pill(_line == i),
                            child: Icon(
                              icon,
                              size: 20,
                              color: p.fg,
                              semanticLabel: label,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                SizedBox(height: 18),
                Container(
                  padding: EdgeInsets.only(top: 14),
                  decoration: BoxDecoration(
                    border: Border(top: BorderSide(color: p.line)),
                  ),
                  child: Row(
                    children: [
                      Icon(Symbols.translate_rounded, color: p.acc),
                      SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              t('Translate to Portuguese'),
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w500,
                                color: p.fg,
                              ),
                            ),
                            Text(
                              t('Original in English · machine translation'),
                              style: TextStyle(fontSize: 12.5, color: p.mute),
                            ),
                          ],
                        ),
                      ),
                      _translating
                          ? SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : ShokoSwitch(
                              off: p.mute,
                              value: _translated,
                              onChanged: (_) async {
                                await _toggleTranslation();
                                if (ctx.mounted) sheetSetState(() {});
                              },
                            ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (mounted) setState(() => _sheetOpen = false);
  }

  Widget _topBar(ReaderPalette p, ChapterRow? chapter) => Padding(
    padding: EdgeInsets.fromLTRB(6, 0, 10, 6),
    child: Row(
      children: [
        IconButton(
          icon: Icon(Symbols.arrow_back_rounded, color: p.fg),
          tooltip: t('Back'),
          onPressed: () => Navigator.pop(context),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _novelTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: p.mute),
              ),
              Text(
                '${t('Ch. {n}', {'n': widget.ord})}${chapter == null ? '' : ' · ${chapter.title}'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                  color: p.fg,
                ),
              ),
            ],
          ),
        ),
        Semantics(
          button: true,
          label: t('Reading settings'),
          child: InkWell(
            customBorder: StadiumBorder(),
            onTap: chapter == null ? null : _appearance,
            child: Container(
              height: 40,
              padding: EdgeInsets.symmetric(horizontal: 12),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: _sheetOpen ? p.chip : Colors.transparent,
                borderRadius: BorderRadius.circular(20),
              ),
              child: ExcludeSemantics(
                child: Text(
                  'Aa',
                  style: GoogleFonts.instrumentSerif(fontSize: 22, color: p.fg),
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );

  Widget _translationStrip(ReaderPalette p) => Padding(
    padding: EdgeInsets.fromLTRB(18, 2, 18, 0),
    child: InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: _toggleTranslation,
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: p.line),
        ),
        child: Row(
          children: [
            Icon(Symbols.translate_rounded, size: 17, color: p.acc),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                _translating
                    ? t('Translating…')
                    : _translated
                    ? t('Translated from English')
                    : t('Original in English'),
                style: TextStyle(fontSize: 12.5, color: p.mute),
              ),
            ),
            if (!_translating)
              Text(
                _translated ? t('View original') : t('Translate'),
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: p.acc,
                ),
              ),
          ],
        ),
      ),
    ),
  );

  /// Screen 23: says what failed and offers a retry.
  Widget _errorCard(ReaderPalette p) => Center(
    child: SingleChildScrollView(
      padding: EdgeInsets.symmetric(horizontal: 26),
      child: Container(
        padding: EdgeInsets.fromLTRB(20, 24, 20, 20),
        decoration: BoxDecoration(
          color: p.sheet,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: p.line),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: .14),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Symbols.cloud_alert_rounded,
                  size: 28,
                  color: p.acc,
                ),
              ),
            ),
            SizedBox(height: 12),
            Text(
              t('Could not load ch. {n}', {'n': widget.ord}),
              textAlign: TextAlign.center,
              style: GoogleFonts.instrumentSerif(
                fontSize: 27,
                height: 1.1,
                color: p.fg,
              ),
            ),
            SizedBox(height: 12),
            Text(
              _error,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                height: 1.5,
                fontFamily: 'monospace',
                color: p.mute,
              ),
            ),
            SizedBox(height: 18),
            if (_retrying)
              Container(
                height: 52,
                padding: EdgeInsets.symmetric(horizontal: 22),
                decoration: BoxDecoration(
                  color: p.chip,
                  borderRadius: BorderRadius.circular(26),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: p.acc,
                      ),
                    ),
                    SizedBox(width: 10),
                    Text(
                      t('Trying…'),
                      style: TextStyle(fontSize: 15, color: p.fg),
                    ),
                  ],
                ),
              )
            else
              FilledButton.icon(
                icon: Icon(Symbols.refresh_rounded, size: 20),
                label: Text(t('Try again')),
                onPressed: () => _load(),
              ),
            // The original page, to see what the site is responding.
            if (_chapterUrl.startsWith('https://'))
              TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: p.mute),
                icon: Icon(Symbols.open_in_browser_rounded, size: 18),
                label: Text(t('Open in browser')),
                onPressed: () => openInBrowser(context, _chapterUrl),
              ),
          ],
        ),
      ),
    ),
  );

  /// Screen 28: end of chapter, with the next one, gap notice and auto-advance.
  Widget _chapterEnd(ReaderPalette p, ChapterRow chapter) {
    final next = _next;
    final gap = _gapAhead;
    Widget badge(Widget child) => Container(
      padding: EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: p.chip,
        borderRadius: BorderRadius.circular(6),
      ),
      child: child,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(height: 22),
        Text(
          _novelTitle,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 13, color: p.mute),
        ),
        SizedBox(height: 18),
        Text(
          t('END OF'),
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.76,
            color: p.mute,
          ),
        ),
        SizedBox(height: 6),
        Text(
          t('Chapter {n}', {'n': widget.ord}),
          textAlign: TextAlign.center,
          style: GoogleFonts.instrumentSerif(
            fontSize: 52,
            height: 1,
            color: p.fg,
          ),
        ),
        SizedBox(height: 6),
        Text(
          chapter.title,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 14, color: p.mute),
        ),
        SizedBox(height: 16),
        Center(child: Container(width: 40, height: 2, color: accent)),
        if (next != null) ...[
          SizedBox(height: 30),
          Text(
            t('NEXT'),
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.54,
              color: p.mute,
            ),
          ),
          SizedBox(height: 10),
          Container(
            padding: EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: p.sheet,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: p.line),
            ),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: SizedBox(
                    width: 56,
                    height: 80,
                    child: coverImage(_coverUrl, _cover),
                  ),
                ),
                SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${t('Ch. {n}', {'n': next.ord})} · ${next.title}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          color: p.fg,
                        ),
                      ),
                      SizedBox(height: 6),
                      badge(
                        next.downloaded
                            ? Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Symbols.download_done_rounded,
                                    size: 14,
                                    color: shokoSuccess,
                                  ),
                                  SizedBox(width: 3),
                                  Text(
                                    t('Available offline'),
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: shokoSuccess,
                                    ),
                                  ),
                                ],
                              )
                            : Text(
                                t('Needs internet'),
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: p.mute,
                                ),
                              ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
        if (gap != null) ...[
          SizedBox(height: 10),
          CustomPaint(
            painter: DashedBorder(accent.withValues(alpha: .5), radius: 14),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Icon(Symbols.report_rounded, size: 19, color: p.acc),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      gap.count == 1
                          ? t(
                              'Further ahead, ch. {n} is missing from this source.',
                              {'n': gap.from},
                            )
                          : t(
                              'Further ahead, chs. {from}–{to} are missing from this source.',
                              {'from': gap.from, 'to': gap.to},
                            ),
                      style: TextStyle(fontSize: 12.5, color: p.fg),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        SizedBox(height: 22),
        if (next != null) ...[
          FilledButton.icon(
            icon: Icon(Symbols.play_arrow_rounded, size: 20),
            label: Text(t('Read ch. {n}', {'n': next.ord})),
            onPressed: () => _go(next.ord),
          ),
          SizedBox(height: 8),
        ],
        OutlinedButton(
          style: OutlinedButton.styleFrom(
            minimumSize: Size(0, 52),
            shape: StadiumBorder(),
            foregroundColor: p.fg,
            side: BorderSide(color: p.line),
            textStyle: uiText(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          onPressed: () => Navigator.pop(context),
          child: Text(t('Back to the novel')),
        ),
        if (widget.ord > 1)
          TextButton(
            style: TextButton.styleFrom(
              minimumSize: Size(0, 44),
              foregroundColor: p.mute,
            ),
            onPressed: () => _go(widget.ord - 1),
            child: Text(t('Previous chapter')),
          ),
        if (next != null) ...[
          SizedBox(height: 6),
          Row(
            children: [
              Icon(Symbols.fast_forward_rounded, size: 21, color: p.mute),
              SizedBox(width: 12),
              Expanded(
                child: Text(
                  t('Advance automatically at the end'),
                  style: TextStyle(fontSize: 14.5, color: p.fg),
                ),
              ),
              ShokoSwitch(
                off: p.mute,
                value: _autoAdvance,
                onChanged: (v) {
                  setState(() => _autoAdvance = v);
                  db.setSetting(autoAdvanceKey, v ? '1' : '0');
                },
              ),
            ],
          ),
          if (_autoAdvance) ...[
            SizedBox(height: 18),
            Icon(Symbols.keyboard_arrow_up_rounded, size: 20, color: p.mute),
            Text(
              t('Pull up to continue'),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: p.mute),
            ),
          ],
        ],
      ],
    );
  }

  Widget _body(ReaderPalette p, ChapterRow chapter) {
    final text =
        (_translating && _partial != null
            ? '$_partial\n\n…'
            : (_translated && !_peek ? chapter.translated : null)) ??
        chapter.content ??
        '';
    final words = text.split(RegExp(r'\s+')).length;
    final style = readerTextStyle(
      serif: _serif,
    ).copyWith(fontSize: _font, height: readerLineHeights[_line], color: p.fg);
    return Stack(
      children: [
        NotificationListener<ScrollMetricsNotification>(
          onNotification: _onMetrics,
          child: NotificationListener<ScrollNotification>(
            onNotification: _onScroll,
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              // Holding shows the original while the finger is on the screen.
              onLongPressStart: _translated && _hold
                  ? (_) => setState(() => _peek = true)
                  : null,
              onLongPressEnd: _translated && _hold
                  ? (_) => setState(() => _peek = false)
                  : null,
              onLongPressCancel: _translated && _hold
                  ? () => setState(() => _peek = false)
                  : null,
              // Pages mode: right side advances one screen, left side goes back.
              onTapUp: _pages ? _turnPage : null,
              child: SingleChildScrollView(
                controller: _scroll,
                // Scrollable even with a short chapter, so the advance gesture exists.
                physics: AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(
                  readerMargins[_margin],
                  26,
                  readerMargins[_margin],
                  120,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      t('CHAPTER {n}', {'n': widget.ord}),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.54,
                        color: p.mute,
                      ),
                    ),
                    SizedBox(height: 8),
                    Text(
                      chapter.title,
                      style: GoogleFonts.instrumentSerif(
                        fontSize: 38,
                        height: 1,
                        color: p.fg,
                      ),
                    ),
                    SizedBox(height: 22),
                    SelectionArea(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final paragraph in text.split('\n\n'))
                            Padding(
                              padding: EdgeInsets.only(bottom: _font * .9),
                              child: Text(
                                paragraph,
                                style: style,
                                textAlign: _justify
                                    ? TextAlign.justify
                                    : TextAlign.start,
                              ),
                            ),
                        ],
                      ),
                    ),
                    _chapterEnd(p, chapter),
                  ],
                ),
              ),
            ),
          ),
        ),
        // Footer: how much of the chapter is left.
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: IgnorePointer(
            child: Container(
              padding: EdgeInsets.fromLTRB(
                28,
                24,
                28,
                14 + MediaQuery.paddingOf(context).bottom,
              ),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [p.bg, p.bg, p.bg.withValues(alpha: 0)],
                  stops: [0, .62, 1],
                ),
              ),
              child: ValueListenableBuilder<double>(
                valueListenable: _progress,
                builder: (_, value, _) {
                  if (!_showProgress) return SizedBox.shrink();
                  final minutes = (words * (1 - value) / 200)
                      .ceil(); // ~200 words per minute
                  return Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            '${(value * 100).round()}%',
                            style: TextStyle(fontSize: 12, color: p.mute),
                          ),
                          Text(
                            minutes <= 0
                                ? t('End of the chapter')
                                : minutes == 1
                                ? t('1 min left in the chapter')
                                : t('{n} min left in the chapter', {
                                    'n': minutes,
                                  }),
                            style: TextStyle(fontSize: 12, color: p.mute),
                          ),
                        ],
                      ),
                      SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(1),
                        child: LinearProgressIndicator(
                          value: value,
                          minHeight: 2,
                          backgroundColor: p.line,
                          color: accent,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final chapter = _chapter;
    final p = _p;
    return AnimatedTheme(
      // The reader's notices and buttons follow the reading theme.
      data: Theme.of(context).copyWith(
        colorScheme: Theme.of(context).colorScheme.copyWith(primary: accent),
      ),
      child: Scaffold(
        backgroundColor: p.bg,
        body: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _topBar(p, chapter),
              if (chapter != null) _translationStrip(p),
              Expanded(
                child: _failed
                    ? _errorCard(p)
                    : chapter == null
                    ? Padding(
                        padding: EdgeInsets.fromLTRB(28, 40, 28, 0),
                        child: Skeleton(color: p.chip),
                      )
                    : _body(p, chapter),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
