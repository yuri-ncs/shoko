import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'chapter_window.dart';
import 'checker.dart' show downloadAllowed, sourceOf, translatesSource;
import 'source.dart' show SourceMissing;
import 'manga_reader_page.dart';
import 'sources.dart'
    show isLocalBook, readsPages, sourceOrigin, sourceRegistry;
import 'db.dart';
import 'gaps.dart';
import 'l10n.dart';
import 'library_page.dart' show coverImage;
import 'main.dart' show db;
import 'models.dart';
import 'shelves.dart';
import 'reader_audio.dart';
import 'reading_timer.dart';
import 'reader_tools.dart';
import 'translation_tools.dart';
import 'settings_pages.dart';
import 'theme.dart';
import 'translator.dart';
import 'shortcuts.dart';
import 'verify_page.dart';

const _lineKey = 'line_height',
    _ttsRateKey = 'tts_rate'; // 1 = the voice's normal speed

/// The voice chosen for a language ("en", "pt"…): "name|locale".
String _ttsVoiceKey(String lang) => 'tts_voice_${lang.split('-').first}';

/// Read-aloud speeds, as multiples of the normal one.
const _ttsRates = [.5, .75, 1.0, 1.25, 1.5, 1.75, 2.0];

/// How far to drag past the end of the chapter to open the next one.
const _pullToAdvance = 140.0;

/// What opening a chapter records, in the novel and the manga reader alike:
/// the reading point and the history (not in anonymous mode), and the
/// Profile's keep-the-screen-on and delete-after-reading. A rule for every
/// opened chapter goes here, so it reaches both readers.
Future<void> chapterOpened(int novelId, int ord, String title) async {
  if (!anonymous.value) {
    await db.openChapter(novelId, ord);
    await db.addHistory(novelId, ord, title, DateTime.now());
  }
  if (await db.getSetting(keepScreenOnKey) != '0') WakelockPlus.enable();
  if (await db.getSetting(autoDeleteReadKey) == '1') {
    await db.clearReadContent(novelId);
  }
}

/// Novel reader (screen 08): "Aa" opens the settings, translation strip on top.
class ReaderPage extends StatefulWidget {
  final int novelId, ord;

  /// Opens already reading aloud (the previous chapter was being read aloud).
  final bool speak;

  /// Opens already scrolling by itself (the previous chapter was).
  final bool autoScroll;
  final ReadingTimer? readingTimer;
  const ReaderPage({
    super.key,
    required this.novelId,
    required this.ord,
    this.speak = false,
    this.autoScroll = false,
    this.readingTimer,
  });

  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

/// Where the next chapter's page comes in from, in page sizes: along the
/// gesture that brings it. Scroll mode reads downward, so the next chapter
/// rises from below (you pulled up past the end) and the previous one comes
/// down from above; Pages turns sideways, so it slides in from the side. A
/// jump through the chapter list has no direction: zero, a fade.
Offset chapterEntry({required int from, required int to, required bool pages}) {
  if ((to - from).abs() != 1) return Offset.zero;
  final sign = to > from ? 1.0 : -1.0;
  return pages ? Offset(sign, 0) : Offset(0, sign);
}

/// The route of a chapter opened from another one ([chapterEntry]). Closing
/// the reader goes back the platform's way, like any page.
class _ChapterRoute extends MaterialPageRoute<void> {
  final Offset from;
  _ChapterRoute({required super.builder, required this.from});

  // The chapter left behind stays still: the new one comes in over it.
  @override
  bool canTransitionFrom(TransitionRoute<dynamic> previousRoute) => false;

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (animation.status == AnimationStatus.reverse) {
      return super.buildTransitions(
        context,
        animation,
        secondaryAnimation,
        child,
      );
    }
    if (MediaQuery.disableAnimationsOf(context)) return child;
    final curved = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
    );
    return from == Offset.zero
        ? FadeTransition(opacity: curved, child: child)
        : SlideTransition(
            position: Tween(begin: from, end: Offset.zero).animate(curved),
            child: child,
          );
  }
}

class _ReaderPageState extends State<ReaderPage>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  late int _ord = widget.ord;
  late final _timer = widget.readingTimer ?? ReadingTimer();
  final _audio = ReaderAudio();
  bool _paused = false, _audioActive = false;
  late bool _readOnLoad = widget.speak;
  int _speechId = 0;
  late BookPreferences _prefs;
  int _gestures = 0;
  final _foundKey = GlobalKey();
  int? _found;
  ChapterRow? _chapter, _next;
  String _novelTitle = '', _coverUrl = '', _source = '', _error = '';
  String _chapterUrl = ''; // for "Open in browser" when the source fails
  File? _cover;
  Gap? _gapAhead; // first gap after this chapter, if the detector is on
  bool _autoAdvance = true;
  ScrollController? _scroll;
  bool _finished = false; // already marked this chapter as read
  final _progress = ValueNotifier<double>(0); // 0..1 of the chapter
  bool _failed = false, _hasNext = false, _leaving = false, _sheetOpen = false;
  String _fontId = '1'; // one of readerFontIds
  String _to = 'pt'; // language the chapter is translated into
  String _from = 'en'; // the source's language
  // A translator is set up and the novel isn't already in [_to]: only then
  // does the strip over the text offer translating.
  bool _offerTranslation = false;
  bool _volumeKeys = true; // in Pages, the volume buttons turn the page

  // Top bar and translation strip: they float over the text. A tap on the
  // text hides or shows them; reading on (scrolling forward) hides them.
  bool _chrome = true;
  final _chromeKey = GlobalKey();
  double _chromeHeight = 0; // measured; the text starts below it

  // Read aloud: the paragraph being spoken, null when silent.
  FlutterTts? _tts;
  int? _speaking;
  double _ttsRate = 1;
  final _spokenKey = GlobalKey();
  bool _translated = false,
      _translating = false; // showing the translation / translating right now
  double _font = 18, _pull = 0;
  int _line = 1, _theme = 2; // indices in readerLineHeights and readerPalettes

  // Screen 44 defaults: follow the app theme, margins, justify, progress footer.
  bool _follow = false, _justify = false, _showProgress = true;
  // Pages mode (a tap advances one screen) and hold to see the original.
  bool _pages = false, _hold = true, _peek = false;
  int _margin = 1;
  // Space after paragraphs and first-line indent: indices into
  // readerParagraphGaps and readerIndents.
  int _gap = 1, _indent = 0;
  // The owner's theme, last of [_themes]; warm light from 0 to 1; screen
  // brightness from 0 to 1, or null for the system's own.
  ReaderPalette _mine = readerThemes(null, null).last;
  double _warmth = 0;
  double? _brightness;
  List<ReaderPalette> get _themes => [...readerPalettes, _mine];
  ReaderPalette get _p =>
      (_follow ? readerPalettes[palette.light ? 0 : 2] : _themes[_theme])
          .warmed(_warmth);

  // Auto-scroll: null off, true scrolling, false paused (the top bar then
  // offers to go on). The speed is an index into readerScrollSpeeds.
  bool? _autoScroll;
  int _speed = 3;
  late final _scrollTicker = createTicker(_scrollTick);
  Duration? _lastTick;
  final _textKey = GlobalKey();
  double _shortChapterPixels = 0;

  @override
  void initState() {
    super.initState();
    _timer.onElapsed = _timerElapsed;
    if (_readOnLoad) _attachAudio();
    translationPartial.addListener(_onPartial);
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lastTick = null; // Never count time spent outside the foreground.
    if (state == AppLifecycleState.paused) _savePosition();
  }

  @override
  void deactivate() {
    _savePosition(); // a scroll position still exists here; not in dispose
    super.deactivate();
  }

  @override
  void dispose() {
    updateShortcuts(db); // this novel goes first on the app icon
    WidgetsBinding.instance.removeObserver(this);
    // Going to another chapter, the next reader starts before this one is
    // disposed of: the screen and the voice are its own by now.
    if (!_leaving) {
      WakelockPlus.disable();
      // The previous chapter may have set it even if this one failed to load.
      _applyBrightness(null);
    }
    _pages = false; // gives the volume buttons back
    _captureVolume();
    if (!_leaving) _timer.dispose();
    if (_speaking != null) _tts?.stop();
    if (!_leaving) _audio.stop();
    _audio.dispose();
    _scrollTicker.dispose();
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
      db.saveScroll(widget.novelId, _ord, f);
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
    if (max > 0 && s.offset >= max * .97) _finishChapter();
  }

  void _finishChapter() {
    if (!_finished && _partial == null && !anonymous.value) {
      _finished = true;
      db.finishChapter(widget.novelId, _ord);
    }
  }

  bool _retrying = false; // retrying, with the error card still on screen

  Future<void> _load({bool retried = false}) async {
    // After a failure, the card stays and the button becomes "Trying…".
    setState(() => _retrying = _failed);
    try {
      // A work read as pictures has its own reader. Everything that opens a
      // chapter comes through here, so this is where the two part ways.
      final novel = await db.novel(widget.novelId);
      if (novel != null && readsPages(novel.source)) {
        if (!mounted || _leaving) return;
        _leaving = true;
        Navigator.pushReplacement(
          context,
          PageRouteBuilder<void>(
            pageBuilder: (_, _, _) =>
                MangaReaderPage(novelId: widget.novelId, ord: _ord),
            transitionDuration: Duration.zero,
          ),
        );
        return;
      }
      final first = await db.chapter(widget.novelId, _ord);
      if (first == null) throw ParseException(t('chapter removed'));
      _chapterUrl = first.url;
      // The previous chapter may still be fetching this one: wait for it
      // instead of fetching twice.
      final pending = prefetchingChapterContent[first.id];
      if (pending != null) await pending;
      ChapterRow? chapter = pending == null
          ? first
          : await db.chapter(widget.novelId, _ord) ?? first;
      if (chapter.content == null) {
        if (novel == null) throw ParseException(t('novel removed'));
        final content = await sourceOf(novel).chapter(chapter.url);
        await db.saveContent(chapter.id, content.text, published: content.date);
        chapter = await db.chapter(widget.novelId, _ord);
      }
      // Only counts as opened once the text exists.
      await chapterOpened(widget.novelId, _ord, chapter?.title ?? '');
      final next = await db.chapter(widget.novelId, _ord + 1);
      _prefs = await BookPreferences.load(db, novel);
      _gestures = (int.tryParse(await _prefs.get(readerGesturesKey) ?? '') ?? 0)
          .clamp(0, 3);
      final autoAdvance = await _prefs.get(autoAdvanceKey) != '0';
      Gap? gapAhead;
      if (await _prefs.get(detectGapsKey) == '1') {
        // From a little before this chapter (a number to count from) to a
        // few hundred ahead: a gap further on shows when you get nearer.
        gapAhead = findGaps(
          await db.chapterTitles(widget.novelId, from: _ord - 20),
        ).where((g) => g.beforeOrd > _ord).firstOrNull;
      }
      final font = double.tryParse(await _prefs.get(readerFontKey) ?? '') ?? 18;
      final line =
          double.tryParse(await _prefs.get(_lineKey) ?? '') ??
          readerLineHeights[1];
      final theme = await _prefs.get(readerThemeKey);
      final fontId = await _prefs.get(readerSerifKey) ?? '1';
      _volumeKeys = await _prefs.get(readerVolumeKeysKey) != '0';
      _ttsRate = double.tryParse(await _prefs.get(_ttsRateKey) ?? '') ?? 1;
      _follow = await _prefs.get(readerFollowAppKey) == '1';
      _justify = await _prefs.get(readerJustifyKey) == '1';
      _pages = await _prefs.get(readerModeKey) == '1';
      _hold = await _prefs.get(readerHoldOriginalKey) != '0';
      _showProgress = await _prefs.get(readerProgressKey) != '0';
      _margin = (int.tryParse(await _prefs.get(readerMarginKey) ?? '') ?? 1)
          .clamp(0, 2);
      _gap = (int.tryParse(await _prefs.get(readerParagraphKey) ?? '') ?? 1)
          .clamp(0, 2);
      _indent = (int.tryParse(await _prefs.get(readerIndentKey) ?? '') ?? 0)
          .clamp(0, 2);
      _speed = (int.tryParse(await _prefs.get(readerScrollSpeedKey) ?? '') ?? 3)
          .clamp(0, readerScrollSpeeds.length - 1);
      _mine = readerThemes(
        await _prefs.get(readerMineBgKey),
        await _prefs.get(readerMineFgKey),
      ).last;
      _warmth = (double.tryParse(await _prefs.get(readerWarmthKey) ?? '') ?? 0)
          .clamp(0.0, 1.0);
      _brightness = double.tryParse(
        await _prefs.get(readerBrightnessKey) ?? '',
      )?.clamp(0.01, 1.0);
      _to = await translateTo(db);
      // A novel from a source in that language is already in it.
      final from = sourceRegistry.byId(novel?.source ?? '');
      _offerTranslation =
          (await db.getSetting(translatorKey) ?? 'off') != 'off' &&
          (from == null || translatesSource(from, _to));
      final auto =
          _offerTranslation && await db.getSetting(autoTranslateKey) == '1';
      _from = from?.lang ?? 'en';
      if (!mounted || _leaving) return;
      _applyBrightness(_brightness);
      final themeIndex = _themes.indexWhere((p) => p.label == theme);
      setState(() {
        _failed = false;
        _retrying = false;
        _chapter = chapter;
        _novelTitle = novel?.title ?? '';
        _coverUrl = novel?.coverUrl ?? '';
        _source = novel?.source ?? '';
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
        _fontId = fontId;
        _translated = auto && chapter?.translated != null;
        // [novel] was read before openChapter, which only moves the pointer
        // forward to this chapter at its start: 0 either way.
        final saved = novel?.pointerOrd == _ord ? novel!.pointerOffset : 0.0;
        // Values above 1 are old positions, stored in pixels.
        _scroll = ScrollController(initialScrollOffset: saved > 1 ? saved : 0)
          ..addListener(_onScrolled);
        _resumeAt = saved > 1 ? 0 : saved;
      });
      _restore(_resumeAt);
      WidgetsBinding.instance.addPostFrameCallback((_) => _onScrolled());
      _captureVolume();
      _prefetchNext();
      // Scrolling by itself into this chapter: on from its first frame.
      if (widget.autoScroll && !_pages && !_timer.expired && !_readOnLoad) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_timer.expired && !_readOnLoad) _setAutoScroll(true);
        });
      }
      // Narrate the complete translation, never a streaming excerpt.
      if (auto && chapter?.translated == null) {
        await _toggleTranslation(automatic: true);
        if (!mounted || _leaving) return;
      } else if (auto) {
        _warmNext();
      }
      if (_readOnLoad && !_timer.expired && !_paused && _speaking == null) {
        _speak(0);
      }
    } on Exception catch (e) {
      if (_readOnLoad && mounted && !_leaving) {
        _audio.stop();
        _audioActive = false;
      }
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
            SourceMissing() when isLocalBook(sourceId ?? '') => t(
              'Import the original file again in Profile → Import a book.',
            ),
            SourceMissing() => t(
              'This novel has no source: only chapters already downloaded open. '
              'Add the source again in Profile → Sources.',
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
  Future<void> _toggleTranslation({bool automatic = false}) async {
    final chapter = _chapter;
    if (chapter == null || _translating) return;
    if (!automatic) _stopSpeaking();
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
      final fresh = await db.chapter(widget.novelId, _ord);
      if (mounted) {
        final at = _partial == null ? _fraction : null;
        setState(() {
          _chapter = fresh;
          _translated = fresh?.translated != null;
          _translating = false;
          _lastTick = null; // Wait for the full text to be laid out.
          _partial = null;
        });
        _restore(at);
        _warmNext();
      }
      return;
    }
    final translate = await currentTranslator(db, novelId: widget.novelId);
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
      final fresh = await db.chapter(widget.novelId, _ord);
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
          _lastTick = null;
          _partial = null;
        });
      }
    }
  }

  double _resumeAt = 0; // fraction stored when this chapter was opened
  String? _partial; // start of the translation, while the rest is still coming
  void _onPartial() {
    final v = translationPartial.value;
    if (v == null || !_translating || !mounted) return;
    // Resuming mid-chapter, the partial excerpt (just the start) would move
    // you out of place: wait for the whole translation.
    if (_resumeAt > .05) return;
    if (v.$1 == (_chapter?.content ?? '').hashCode) {
      _shortChapterPixels = 0;
      setState(() => _partial = v.$2);
    }
  }

  Future<void> _warmNext() => warmTranslations(
    db,
    novelId: widget.novelId,
    afterOrd: _ord,
    prefetchNext: _prefetchNext,
  );

  /// Fetches the next chapter's text while you read this one, so advancing
  /// doesn't wait for the network. Respects "Download only on Wi-Fi".
  Future<void> _prefetchNext() async {
    final next = _next;
    if (next == null || next.content != null) return;
    if (!await downloadAllowed(db)) return;
    await (prefetchingChapterContent[next.id] ??= () async {
      try {
        final owner = await db.novel(widget.novelId);
        if (owner == null) return;
        final fetched = await sourceOf(owner).chapter(next.url);
        await db.saveContent(next.id, fetched.text, published: fetched.date);
      } on Exception {
        // Opening the chapter tries again and shows the error there.
      } finally {
        prefetchingChapterContent.remove(next.id);
      }
    }());
    final fresh = await db.chapter(widget.novelId, next.ord);
    if (mounted && fresh != null) setState(() => _next = fresh);
  }

  void _go(int ord, {bool speak = false, bool autoScroll = false}) {
    if (_leaving) return;
    if (!speak) _stopSpeaking();
    if (_sheetOpen && !(ModalRoute.of(context)?.isCurrent ?? false)) {
      Navigator.pop(context);
    }
    _leaving = true;
    _scrollTicker.stop();
    Navigator.pushReplacement(
      context,
      _ChapterRoute(
        from: chapterEntry(from: _ord, to: ord, pages: _pages),
        builder: (_) => ReaderPage(
          novelId: widget.novelId,
          ord: ord,
          speak: speak,
          autoScroll: autoScroll,
          readingTimer: _timer,
        ),
      ),
    );
  }

  /// Starts ([on] true), pauses (false) or ends (null) auto-scroll. Reading
  /// aloud moves the text its own way, so the two don't run together.
  void _setAutoScroll(bool? on) {
    if (on == true) {
      _timer.expired = false;
      _stopSpeaking();
      _anchor = null; // from here on the text moves: no stored point to hold
      _lastTick = null;
      if (!_scrollTicker.isActive) _scrollTicker.start();
    } else {
      _scrollTicker.stop();
    }
    setState(() {
      _autoScroll = on;
      if (on == true) _chrome = false; // out of the way, as when reading on
    });
  }

  /// One frame of auto-scroll: moves the text at the chosen pace in lines
  /// per minute, so a bigger font or looser spacing doesn't make it faster.
  /// At the end it goes on into the next chapter, if advancing at the end is
  /// on, or stops.
  void _scrollTick(Duration elapsed) {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) {
      return;
    }
    final s = _scroll;
    final previous = _lastTick;
    _lastTick = elapsed;
    if (previous == null || s == null || !s.hasClients) return;
    final seconds = (elapsed - previous).inMicroseconds / 1e6;
    final lineHeight = _font * readerLineHeights[_line];
    final perSecond = readerScrollSpeeds[_speed] * lineHeight / 60;
    final max = s.position.maxScrollExtent;
    final distance = perSecond * seconds;
    if (max <= 0) {
      // Let a single screen take as long as scrolling through its text.
      if (_translating) return;
      final height = _textKey.currentContext?.size?.height;
      if (height == null) return;
      _shortChapterPixels += distance;
      if (_shortChapterPixels < height || _shortChapterPixels < lineHeight) {
        return;
      }
      _finishChapter();
    } else {
      _shortChapterPixels = 0;
      final target = s.offset + distance;
      if (target < max) return s.jumpTo(target);
      if (s.offset != max) s.jumpTo(max);
      if (_translating) return;
    }
    if (!_timer.stopAtEnd() && _hasNext && _autoAdvance) {
      _go(_ord + 1, autoScroll: true);
    } else {
      _setAutoScroll(null);
    }
  }

  /// Screen brightness while reading: [value] from 0 to 1, or null to give it
  /// back to the system. Android keeps it to this window: leaving the app
  /// restores the brightness elsewhere by itself.
  void _applyBrightness(double? value) => _window
      .invokeMethod<void>('brightness', value ?? -1.0)
      .catchError((_) {}); // no activity to answer in the tests

  /// The text on screen: the translation, its first part while it arrives, or
  /// the original.
  String get _text {
    final chapter = _chapter;
    if (chapter == null) return '';
    return (_translating && _partial != null
            ? '$_partial\n\n…'
            : (_translated && !_peek ? chapter.translated : null)) ??
        chapter.content ??
        '';
  }

  void _timerElapsed() {
    if (!mounted || _leaving) return;
    _stopSpeaking();
    if (_autoScroll != null) _setAutoScroll(null);
    setState(() => _chrome = true);
  }

  void _attachAudio() {
    _audio.attach((command) {
      if (!mounted || _leaving) return;
      switch (command) {
        case ReaderAudioCommand.play:
          if (_paused && _chapter != null) _speak(_speaking ?? 0);
        case ReaderAudioCommand.pause:
          _pauseSpeaking();
        case ReaderAudioCommand.stop:
          _stopSpeaking();
      }
    });
  }

  void _pauseSpeaking() {
    if (_paused) return;
    _speechId++;
    _tts?.stop();
    _audio.pause();
    setState(() => _paused = true);
  }

  // Paused Flutter apps produce no frames to build a replacement route.
  // Load the next chapter here to keep speaking with the screen off.
  void _continueInBackground() {
    _scroll?.removeListener(_onScrolled);
    final previous = _scroll;
    _scroll = null;
    WidgetsBinding.instance.addPostFrameCallback((_) => previous?.dispose());
    setState(() {
      _ord++;
      _found = null;
      _readOnLoad = true;
      _chapter = _next = null;
      _hasNext = _translated = _finished = false;
      _anchor = null;
      _partial = null;
      _speaking = null;
    });
    _load();
  }

  /// Reads one paragraph per TTS request so the voice can follow the text.
  Future<void> _speak(int i) async {
    if (_translating) return;
    final paragraphs = _text.split('\n\n');
    while (i < paragraphs.length && paragraphs[i].trim().isEmpty) {
      i++;
    }
    if (i >= paragraphs.length) {
      _finishChapter();
      if (_timer.stopAtEnd() || !_hasNext) {
        _stopSpeaking();
      } else if (WidgetsBinding.instance.lifecycleState ==
              AppLifecycleState.paused ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.hidden) {
        _continueInBackground();
      } else {
        _speaking = null;
        _go(_ord + 1, speak: true);
      }
      return;
    }
    final tts = _engine;
    if (_autoScroll != null) _setAutoScroll(null); // the voice leads now
    final request = ++_speechId;
    bool cancelled() => !mounted || _leaving || request != _speechId;
    final start = !_audioActive || _paused;
    _timer.expired = false;
    setState(() {
      _paused = false;
      _found = null;
      _speaking = i;
    });
    _captureVolume();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _spokenKey.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          alignment: .15,
          duration: const Duration(milliseconds: 300),
        );
      }
    });
    try {
      if (start) {
        _attachAudio();
        _audioActive = true;
        final ok = await _audio.play(
          label: t('Read aloud'),
          playLabel: t('Resume'),
          pauseLabel: t('Pause'),
          stopLabel: t('Stop'),
        );
        if (cancelled()) return;
        if (!ok) {
          _stopSpeaking();
          _say(t('Audio unavailable'));
          return;
        }
      }
      await tts.setLanguage(_ttsLang);
      if (cancelled()) return;
      // Speed and voice are read on every paragraph: a change made while
      // listening is heard from the next one. The plugin doubles the rate on
      // Android, where 1 is the normal speed.
      await tts.setSpeechRate(_ttsRate / 2);
      final voice = (await db.getSetting(_ttsVoiceKey(_ttsLang)))?.split('|');
      if (cancelled()) return;
      if (voice != null && voice.length == 2) {
        await tts.setVoice({'name': voice[0], 'locale': voice[1]});
      }
      if (cancelled()) return;
      if (await tts.speak(paragraphs[i]) == 0 && !cancelled()) {
        _stopSpeaking();
        _say(t('Audio unavailable'));
      }
    } on Exception catch (e) {
      if (cancelled()) return;
      _stopSpeaking();
      _say(t('Could not read aloud: {error}', {'error': e}));
    }
  }

  void _stopSpeaking() {
    _readOnLoad = false;
    _speechId++;
    _audioActive = false;
    _paused = false;
    _audio.stop();
    if (_speaking == null) return;
    _tts?.stop();
    if (!mounted) return;
    setState(() => _speaking = null);
    _captureVolume();
  }

  /// The plugin routes its callbacks to the current reader.
  FlutterTts get _engine => _tts ??= FlutterTts()
    ..setErrorHandler((error) {
      if (!mounted || _leaving || _paused || !_audioActive) return;
      _stopSpeaking();
      _say(t('Could not read aloud: {error}', {'error': error}));
    })
    ..setCompletionHandler(() {
      final at = _speaking;
      if (at != null && mounted && !_leaving && !_paused) _speak(at + 1);
    });

  /// The language the text on screen is read in.
  String get _ttsLang => !_translated
      ? 'en-US'
      : _to == 'pt'
      ? 'pt-BR'
      : _to;

  /// Picks the voice for the language being read; the first option is the
  /// device's own.
  Future<void> _pickVoice() async {
    final lang = _ttsLang;
    final base = lang.split('-').first;
    final all = await _engine.getVoices;
    final voices =
        [
          for (final v in (all is List ? all : const []).whereType<Map>())
            if ('${v['locale']}'.split('-').first == base)
              (
                name: '${v['name']}',
                locale: '${v['locale']}',
                online: v['network_required'] == '1',
              ),
        ]..sort(
          // by accent, then name: "Voice 3" stays among its own
          (a, b) => a.locale == b.locale
              ? a.name.compareTo(b.name)
              : a.locale.compareTo(b.locale),
        );
    final chosen = await db.getSetting(_ttsVoiceKey(lang));
    if (!mounted) return;
    final pick = await showModalBottomSheet<String>(
      context: context,
      sheetAnimationStyle: shokoSheetMotion,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: 12),
          children: [
            ListTile(
              title: Text(t('Device default')),
              trailing: chosen == null
                  ? Icon(Symbols.check_rounded, color: accentText)
                  : null,
              onTap: () => Navigator.pop(ctx, ''),
            ),
            for (final (i, v) in voices.indexed)
              ListTile(
                title: Text(t('Voice {n}', {'n': i + 1})),
                subtitle: Text(
                  v.online ? '${v.locale} · ${t('needs internet')}' : v.locale,
                ),
                trailing: chosen == '${v.name}|${v.locale}'
                    ? Icon(Symbols.check_rounded, color: accentText)
                    : null,
                onTap: () => Navigator.pop(ctx, '${v.name}|${v.locale}'),
              ),
          ],
        ),
      ),
    );
    if (pick == null) return;
    pick.isEmpty
        ? await db.deleteSetting(_ttsVoiceKey(lang))
        : await db.setSetting(_ttsVoiceKey(lang), pick);
    if (pick.isEmpty) await _engine.clearVoice();
  }

  void _speakFromHere() {
    final count = _text.split('\n\n').length;
    _speak(((_fraction ?? 0) * count).floor().clamp(0, count - 1));
  }

  /// Hides or shows the bars. They float over the text, so it doesn't move.
  void _toggleChrome() => setState(() => _chrome = !_chrome);

  /// Keeps [_chromeHeight] equal to the bars' height (it changes when the
  /// translation strip comes in), so the text starts just below them.
  void _measureChrome() {
    final h = _chromeKey.currentContext?.size?.height;
    if (h != null && (h - _chromeHeight).abs() > .5) {
      setState(() => _chromeHeight = h);
    }
  }

  Future<void> _findText() async {
    if (_autoScroll == true) _setAutoScroll(false);
    if (_speaking != null && !_paused) _pauseSpeaking();
    final result = await Navigator.push<int>(
      context,
      MaterialPageRoute(builder: (_) => ChapterSearch(_text.split('\n\n'))),
    );
    if (result == null || !mounted) return;
    _anchor = null;
    setState(() => _found = result);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final match = _foundKey.currentContext;
      if (match != null) Scrollable.ensureVisible(match, alignment: .35);
    });
  }

  Future<void> _compare() async {
    if (_autoScroll == true) _setAutoScroll(false);
    _stopSpeaking();
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => TranslationToolsPage(db: db, chapter: _chapter!),
      ),
    );
    if (!mounted) return;
    final updated = await db.chapter(widget.novelId, _ord);
    if (mounted && updated != null) setState(() => _chapter = updated);
  }

  void _onTap(Offset at) {
    // Scrolling by itself: a tap pauses it, and the bars offer to go on.
    if (_autoScroll == true) {
      _setAutoScroll(false);
      return setState(() => _chrome = true);
    }
    final x = at.dx / MediaQuery.sizeOf(context).width;
    if ((_gestures == 0 ? _pages : _gestures != 3) && (x < .3 || x > .7)) {
      return _turnPage(_gestures == 2 ? x < .3 : x > .7);
    }
    _toggleChrome();
  }

  // Taps are read from the raw touches: the text's selection takes the tap
  // gesture for itself, so a GestureDetector around it never hears one.
  Offset? _downAt;
  DateTime _downTime = DateTime(0);
  bool _downOnControls = false; // the touch began on the end-of-chapter card

  void _pointerDown(PointerDownEvent e) {
    // A touch that stops a scroll in motion is not a tap.
    final moving = _scroll?.position.isScrollingNotifier.value ?? false;
    _downAt = _downOnControls || moving ? null : e.position;
    _downOnControls = false;
    _downTime = DateTime.now();
  }

  void _pointerUp(PointerUpEvent e) {
    final at = _downAt;
    _downAt = null;
    if (at == null ||
        (e.position - at).distance > 18 ||
        DateTime.now().difference(_downTime).inMilliseconds > 300) {
      return;
    }
    _onTap(e.position);
  }

  static const _window = MethodChannel('shoko/window');

  /// The reader the volume buttons belong to: going to the next chapter opens
  /// a new reader before this one is disposed of.
  static _ReaderPageState? _volumeOwner;

  /// In Pages, the volume buttons turn the page (down = forward). The activity
  /// (MainActivity.kt) hands them over while asked to; Flutter alone never
  /// sees them. Not while reading aloud: then they are the volume.
  void _captureVolume() {
    final on = _pages && _volumeKeys && _speaking == null;
    if (!on && _volumeOwner != this) return;
    _volumeOwner = on ? this : null;
    _window.setMethodCallHandler(
      on
          ? (call) async {
              if (call.method == 'volume' && mounted) {
                _turnPage(call.arguments == true);
              }
            }
          : null,
    );
    // No activity to answer in the tests.
    _window.invokeMethod<void>('volumeKeys', on).catchError((_) {});
  }

  /// Chapter list, opened by tapping the title: jumps to any chapter. Read
  /// by pages, around the chapter open: a novel can have thousands.
  Future<void> _chapterList() async {
    final all = ChapterWindow(db, widget.novelId, desc: false);
    final at = await db.chapterPosition(widget.novelId, _ord, desc: false);
    await all.reload(around: [at - 3, at + 20]);
    if (!mounted) return all.dispose();
    final p = _p;
    const extent = 52.0;
    final list = ScrollController(
      initialScrollOffset: at < 3 ? 0 : (at - 3) * extent,
    );
    final ord = await showModalBottomSheet<int>(
      context: context,
      sheetAnimationStyle: shokoSheetMotion,
      backgroundColor: p.sheet,
      builder: (ctx) => SafeArea(
        child: ListenableBuilder(
          listenable: all,
          builder: (_, _) => ListView.builder(
            controller: list,
            itemExtent: extent,
            itemCount: all.count,
            itemBuilder: (_, i) {
              final c = all.at(i);
              if (c == null) return const SizedBox.shrink();
              final here = c.ord == _ord;
              return InkWell(
                onTap: () => Navigator.pop(ctx, c.ord),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 22),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      c.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: here ? FontWeight.w700 : FontWeight.w400,
                        color: here ? p.acc : p.fg,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
    list.dispose();
    all.dispose();
    if (ord != null && ord != _ord) _go(ord);
  }

  /// Pages mode: moves one screen forward or back.
  void _turnPage(bool forward) {
    _anchor = null; // turned by hand: the stored position no longer counts
    final s = _scroll;
    if (s == null || !s.hasClients) return;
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
    // A finger on the text takes over from auto-scroll.
    if (n is ScrollStartNotification &&
        n.dragDetails != null &&
        _autoScroll == true) {
      _setAutoScroll(false);
    }
    // Reading on: the bars step aside (a tap brings them back).
    if (n is ScrollUpdateNotification &&
        n.dragDetails != null &&
        (n.scrollDelta ?? 0) > 2 &&
        _chrome &&
        !_sheetOpen) {
      setState(() => _chrome = false);
    }
    if (n is OverscrollNotification &&
        n.overscroll > 0 &&
        _hasNext &&
        _autoAdvance) {
      _pull += n.overscroll;
      if (_pull >= _pullToAdvance) _go(_ord + 1);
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
      // As tall as its rows, beyond the default 9/16 of the screen.
      isScrollControlled: true,
      barrierColor:
          Colors.transparent, // the text stays visible to see the effect
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, sheetSetState) {
          final p = _p;
          void change(String key, String value, VoidCallback apply) {
            setState(apply);
            sheetSetState(() {});
            _prefs.set(key, value);
          }

          BoxDecoration pill(bool on, {double radius = 20}) => BoxDecoration(
            color: on ? p.chip : Colors.transparent,
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(color: on ? accent : p.line),
          );
          // [note]: the current choice by name, when the control only
          // shows it (the fonts are all "Aa").
          Widget row(String label, Widget control, {String? note}) => Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w500,
                        color: p.fg,
                      ),
                    ),
                    if (note != null)
                      Text(note, style: TextStyle(fontSize: 12, color: p.mute)),
                  ],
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
                    change(readerFontKey, '$v', () => _font = v);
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
          // A setting from 0 to 1 that applies while the finger moves and is
          // saved when it lets go.
          Widget slider(
            IconData icon,
            String label,
            double value,
            void Function(double) apply,
            void Function(double) save, {
            Widget? trailing,
            bool idle = false, // not in use (brightness on Auto): grayed
          }) => Row(
            children: [
              Icon(icon, size: 20, color: p.mute),
              SizedBox(width: 8),
              SizedBox(
                width: 86,
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w500,
                    color: p.fg,
                  ),
                ),
              ),
              Expanded(
                child: Slider(
                  value: value,
                  label: label,
                  semanticFormatterCallback: (v) => '${(v * 100).round()}%',
                  activeColor: idle ? p.mute : accent,
                  inactiveColor: p.line,
                  onChanged: (v) {
                    setState(() => apply(v));
                    sheetSetState(() {});
                  },
                  onChangeEnd: save,
                ),
              ),
              ?trailing,
            ],
          );
          // Options side by side under their label, sharing the width.
          Widget choice(
            String label,
            String key,
            int selected,
            List<String> labels,
            void Function(int) pick,
          ) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w500,
                  color: p.fg,
                ),
              ),
              SizedBox(height: 8),
              Row(
                children: [
                  for (final (i, text) in labels.indexed) ...[
                    if (i > 0) SizedBox(width: 8),
                    Expanded(
                      child: Semantics(
                        button: true,
                        selected: i == selected,
                        child: GestureDetector(
                          onTap: () => change(key, '$i', () => pick(i)),
                          child: Container(
                            height: 38,
                            alignment: Alignment.center,
                            decoration: pill(i == selected),
                            child: Text(
                              text,
                              style: TextStyle(fontSize: 13.5, color: p.fg),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          );
          Future<void> editMine() async {
            await editMineColors(ctx);
            final mine = readerThemes(
              await db.getSetting(readerMineBgKey),
              await db.getSetting(readerMineFgKey),
            ).last;
            if (!mounted) return;
            setState(() => _mine = mine);
            if (ctx.mounted) sheetSetState(() {});
          }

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
            // Scrolls when the screen is short: it no longer fits in the
            // default sheet height since the read-aloud rows came in.
            child: SingleChildScrollView(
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
                  SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextButton.icon(
                          onPressed: () {
                            Navigator.pop(ctx);
                            _findText();
                          },
                          icon: Icon(Symbols.search_rounded, color: p.acc),
                          label: Text(
                            t('Find in chapter'),
                            style: TextStyle(color: p.fg),
                          ),
                        ),
                      ),
                      if (_chapter?.translated != null && !_translating)
                        Expanded(
                          child: TextButton.icon(
                            onPressed: () {
                              Navigator.pop(ctx);
                              _compare();
                            },
                            icon: Icon(Symbols.translate_rounded, color: p.acc),
                            label: Text(
                              t('Compare texts'),
                              style: TextStyle(color: p.fg),
                            ),
                          ),
                        ),
                    ],
                  ),
                  row(
                    t('Only for this book'),
                    Switch(
                      value: _prefs.enabled,
                      onChanged: (on) async {
                        await _prefs.enable(on);
                        if (!ctx.mounted) return;
                        if (!on) {
                          _go(_ord);
                        } else {
                          sheetSetState(() {});
                        }
                      },
                    ),
                  ),
                  SizedBox(height: 12),
                  Row(
                    children: [
                      for (final (i, th) in _themes.indexed) ...[
                        if (i > 0) SizedBox(width: 8),
                        Expanded(
                          child: Semantics(
                            button: true,
                            selected: i == _theme,
                            label: t('{name} theme', {'name': th.name}),
                            child: GestureDetector(
                              // Tapping "Mine" once more opens its colors.
                              onTap: () => th.label == mineTheme && i == _theme
                                  ? editMine()
                                  : change(
                                      readerThemeKey,
                                      th.label,
                                      () => _theme = i,
                                    ),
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
                  if (_themes[_theme].label == mineTheme && !_follow)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton.icon(
                        style: TextButton.styleFrom(foregroundColor: p.acc),
                        icon: Icon(Symbols.palette_rounded, size: 18),
                        label: Text(t('Your colors')),
                        onPressed: editMine,
                      ),
                    ),
                  SizedBox(height: 10),
                  slider(
                    Symbols.brightness_6_rounded,
                    t('Brightness'),
                    _brightness ?? .5,
                    (v) {
                      _brightness = v;
                      _applyBrightness(v);
                    },
                    (v) => _prefs.set(readerBrightnessKey, '$v'),
                    idle: _brightness == null,
                    trailing: Semantics(
                      button: true,
                      selected: _brightness == null,
                      child: GestureDetector(
                        onTap: () {
                          setState(() => _brightness = null);
                          sheetSetState(() {});
                          _applyBrightness(null);
                          _prefs.set(readerBrightnessKey, null);
                        },
                        child: Container(
                          height: 34,
                          padding: EdgeInsets.symmetric(horizontal: 12),
                          alignment: Alignment.center,
                          decoration: pill(_brightness == null),
                          child: Text(
                            t('Auto'),
                            style: TextStyle(fontSize: 13, color: p.fg),
                          ),
                        ),
                      ),
                    ),
                  ),
                  slider(
                    Symbols.wb_twilight_rounded,
                    t('Warm light'),
                    _warmth,
                    (v) => _warmth = v,
                    (v) => _prefs.set(readerWarmthKey, '$v'),
                  ),
                  SizedBox(height: 10),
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
                          sizeStep(t('Smaller text'), 14, -1),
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
                          sizeStep(t('Larger text'), 21, 1),
                        ],
                      ),
                    ),
                  ),
                  SizedBox(height: 18),
                  row(
                    t('Font'),
                    Row(
                      children: [
                        // Each pill shows "Aa" in its own font.
                        for (final (i, id) in readerFontIds.indexed) ...[
                          if (i > 0) SizedBox(width: 8),
                          Semantics(
                            button: true,
                            selected: _fontId == id,
                            label: t('{name} font', {
                              'name': readerFontNames[i],
                            }),
                            child: GestureDetector(
                              onTap: () => change(
                                readerSerifKey,
                                id,
                                () => _fontId = id,
                              ),
                              child: Container(
                                width: 48,
                                height: 40,
                                alignment: Alignment.center,
                                decoration: pill(_fontId == id),
                                child: ExcludeSemantics(
                                  child: Text(
                                    'Aa',
                                    style: readerTextStyle(
                                      id,
                                    ).copyWith(fontSize: 16, color: p.fg),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    note:
                        readerFontNames[readerFontIds
                            .indexOf(_fontId)
                            .clamp(0, readerFontNames.length - 1)],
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
                  choice(
                    t('Space between paragraphs'),
                    readerParagraphKey,
                    _gap,
                    [t('Tight'), t('Normal'), t('Loose')],
                    (i) => _gap = i,
                  ),
                  SizedBox(height: 14),
                  choice(t('First-line indent'), readerIndentKey, _indent, [
                    t('Off'),
                    t('Short'),
                    t('Long'),
                  ], (i) => _indent = i),
                  // Pages turn by tap: there is nothing to scroll.
                  if (!_pages) ...[
                    SizedBox(height: 18),
                    row(
                      t('Auto-scroll'),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(21),
                              border: Border.all(color: p.line),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (final (step, icon, label) in [
                                  (-1, Symbols.remove_rounded, t('Slower')),
                                  (1, Symbols.add_rounded, t('Faster')),
                                ]) ...[
                                  if (step > 0)
                                    SizedBox(
                                      width: 26,
                                      child: Text(
                                        '${_speed + 1}',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w600,
                                          color: p.fg,
                                        ),
                                      ),
                                    ),
                                  IconButton(
                                    icon: Icon(icon, size: 20, color: p.fg),
                                    tooltip: label,
                                    onPressed: () {
                                      final next = (_speed + step).clamp(
                                        0,
                                        readerScrollSpeeds.length - 1,
                                      );
                                      change(
                                        readerScrollSpeedKey,
                                        '$next',
                                        () => _speed = next,
                                      );
                                    },
                                  ),
                                ],
                              ],
                            ),
                          ),
                          SizedBox(width: 8),
                          IconButton.filled(
                            icon: Icon(
                              _autoScroll == true
                                  ? Symbols.pause_rounded
                                  : Symbols.play_arrow_rounded,
                            ),
                            tooltip: _autoScroll == true
                                ? t('Pause auto-scroll')
                                : t('Start auto-scroll'),
                            onPressed: () {
                              Navigator.pop(ctx);
                              _setAutoScroll(_autoScroll != true);
                            },
                          ),
                        ],
                      ),
                      note: t('{n} lines a minute', {
                        'n': readerScrollSpeeds[_speed],
                      }),
                    ),
                  ],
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
                                t('Translate to {language}', {
                                  'language': t(languageName(_to)),
                                }),
                                style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w500,
                                  color: p.fg,
                                ),
                              ),
                              Text(
                                t(
                                  'Original in {language} · machine translation',
                                  {'language': t(languageName(_from))},
                                ),
                                style: TextStyle(fontSize: 12.5, color: p.mute),
                              ),
                            ],
                          ),
                        ),
                        _translating
                            ? SizedBox(
                                width: 24,
                                height: 24,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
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
                  SizedBox(height: 14),
                  InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: _translating
                        ? null
                        : () {
                            Navigator.pop(ctx);
                            _speaking == null
                                ? _speakFromHere()
                                : _stopSpeaking();
                          },
                    child: Row(
                      children: [
                        Icon(
                          _speaking == null
                              ? Symbols.text_to_speech_rounded
                              : Symbols.stop_circle_rounded,
                          color: p.acc,
                        ),
                        SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _speaking == null
                                    ? t('Read aloud')
                                    : t('Stop reading aloud'),
                                style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w500,
                                  color: p.fg,
                                ),
                              ),
                              if (_speaking == null)
                                Text(
                                  t('From where you are in the chapter'),
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: p.mute,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(height: 14),
                  choice(t('Edge taps'), readerGesturesKey, _gestures, [
                    t('Auto'),
                    t('Next →'),
                    t('← Next'),
                    t('Off'),
                  ], (i) => _gestures = i),
                  SizedBox(height: 10),
                  PopupMenuButton<ReadingLimit>(
                    initialValue: _timer.limit,
                    onSelected: (limit) {
                      _timer.select(limit);
                      sheetSetState(() {});
                    },
                    itemBuilder: (_) => [
                      for (final limit in ReadingLimit.values)
                        PopupMenuItem(value: limit, child: Text(limit.label)),
                    ],
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: row(
                        t('Sleep timer'),
                        Text(
                          _timer.limit.label,
                          style: TextStyle(color: p.acc),
                        ),
                        note: t('Stops read aloud and auto-scroll'),
                      ),
                    ),
                  ),
                  row(
                    t('Voice speed'),
                    Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(21),
                        border: Border.all(color: p.line),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final (step, icon, label) in [
                            (-1, Symbols.remove_rounded, t('Slower')),
                            (1, Symbols.add_rounded, t('Faster')),
                          ]) ...[
                            if (step > 0)
                              SizedBox(
                                width: 52,
                                child: Text(
                                  '${_ttsRate.toString().replaceAll(RegExp(r'\.0$'), '')}×',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: p.fg,
                                  ),
                                ),
                              ),
                            IconButton(
                              icon: Icon(icon, size: 20, color: p.fg),
                              tooltip: label,
                              onPressed: () {
                                final at = _ttsRates.indexOf(_ttsRate);
                                final next =
                                    _ttsRates[((at < 0 ? 2 : at) + step).clamp(
                                      0,
                                      _ttsRates.length - 1,
                                    )];
                                change(
                                  _ttsRateKey,
                                  '$next',
                                  () => _ttsRate = next,
                                );
                              },
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  SizedBox(height: 6),
                  InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: _pickVoice,
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: 10),
                      child: row(
                        t('Voice'),
                        Icon(Symbols.chevron_right_rounded, color: p.mute),
                      ),
                    ),
                  ),
                ],
              ),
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
          child: Semantics(
            button: true,
            hint: t('Chapters'),
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: chapter == null ? null : _chapterList,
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
                    chapter == null ? t('Ch. {n}', {'n': _ord}) : chapter.name,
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
          ),
        ),
        if (_speaking != null)
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: Icon(
              _paused
                  ? Symbols.play_circle_rounded
                  : Symbols.pause_circle_rounded,
              color: p.acc,
            ),
            tooltip: _paused
                ? t('Resume reading aloud')
                : t('Pause reading aloud'),
            onPressed: () => _paused ? _speak(_speaking!) : _pauseSpeaking(),
          ),
        if (_speaking != null)
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: Icon(Symbols.stop_circle_rounded, color: p.acc),
            tooltip: t('Stop reading aloud'),
            onPressed: _stopSpeaking,
          ),
        if (_autoScroll != null)
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: Icon(
              _autoScroll!
                  ? Symbols.pause_circle_rounded
                  : Symbols.play_circle_rounded,
              color: p.acc,
            ),
            tooltip: _autoScroll!
                ? t('Pause auto-scroll')
                : t('Resume auto-scroll'),
            onPressed: () => _setAutoScroll(!_autoScroll!),
          ),
        if (chapter != null && _ord > 1)
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: Icon(Symbols.chevron_left_rounded, color: p.fg),
            tooltip: t('Previous chapter'),
            onPressed: () => _go(_ord - 1),
          ),
        if (_hasNext)
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: Icon(Symbols.chevron_right_rounded, color: p.fg),
            tooltip: t('Next chapter'),
            onPressed: () => _go(_ord + 1),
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
                    ? t('Translated from {language}', {
                        'language': t(languageName(_from)),
                      })
                    : t('Original in {language}', {
                        'language': t(languageName(_from)),
                      }),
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
              t('Could not load ch. {n}', {'n': _ord}),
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

  /// Screen 28, the end of the chapter. With a next one, only that: a tap on
  /// it opens it, as does pulling up past the end. With none, you're caught
  /// up, and the way back.
  Widget _chapterEnd(ReaderPalette p, ChapterRow chapter) {
    final next = _next;
    final gap = _gapAhead;
    if (next == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(height: 40),
          Text(
            t("You're caught up"),
            textAlign: TextAlign.center,
            style: GoogleFonts.instrumentSerif(
              fontSize: 34,
              height: 1.1,
              color: p.fg,
            ),
          ),
          SizedBox(height: 8),
          Text(
            t('No more chapters for now.'),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, color: p.mute),
          ),
          SizedBox(height: 26),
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
          if (_ord > 1)
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: Size(0, 44),
                foregroundColor: p.mute,
              ),
              onPressed: () => _go(_ord - 1),
              child: Text(t('Previous chapter')),
            ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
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
        Semantics(
          button: true,
          child: Material(
            color: p.sheet,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: BorderSide(color: p.line),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => _go(next.ord),
              child: Padding(
                padding: EdgeInsets.all(12),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: SizedBox(
                        width: 56,
                        height: 80,
                        child: coverImage(_coverUrl, _cover, _source),
                      ),
                    ),
                    SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            next.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                              color: p.fg,
                            ),
                          ),
                          SizedBox(height: 6),
                          Container(
                            padding: EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: p.chip,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: next.downloaded
                                ? Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Symbols.download_done_rounded,
                                        size: 14,
                                        color: shokoSuccess,
                                      ),
                                      SizedBox(width: 3),
                                      Flexible(
                                        child: Text(
                                          t('Available offline'),
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w600,
                                            color: shokoSuccess,
                                          ),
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
                    Icon(Symbols.chevron_right_rounded, color: p.mute),
                  ],
                ),
              ),
            ),
          ),
        ),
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
    );
  }

  Widget _body(ReaderPalette p, ChapterRow chapter) {
    final text = _text;
    final words = RegExp(r'\S+').allMatches(text).length;
    final style = readerTextStyle(
      _fontId,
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
              // Hides or shows the bars; in Pages mode the sides turn the page.
              child: Listener(
                onPointerDown: _pointerDown,
                onPointerUp: _pointerUp,
                child: SingleChildScrollView(
                  controller: _scroll,
                  // Scrollable even with a short chapter, so the advance gesture exists.
                  physics: AlwaysScrollableScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(
                    readerMargins[_margin],
                    26 + _chromeHeight,
                    readerMargins[_margin],
                    120,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        t('CHAPTER {n}', {'n': _ord}),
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
                        key: _textKey,
                        child: withoutAppTextSize(
                          context,
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (final (i, paragraph)
                                  in text.split('\n\n').indexed)
                                Padding(
                                  padding: EdgeInsets.only(
                                    bottom: _font * readerParagraphGaps[_gap],
                                  ),
                                  // The paragraph being read aloud is marked.
                                  child: DecoratedBox(
                                    key: i == _found
                                        ? _foundKey
                                        : (i == _speaking ? _spokenKey : null),
                                    decoration: BoxDecoration(
                                      color: i == _found
                                          ? p.acc.withValues(alpha: .22)
                                          : (i == _speaking ? p.chip : null),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: ReaderParagraph(
                                      paragraph,
                                      style: style,
                                      indent: _font * readerIndents[_indent],
                                      justify: _justify,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      // The card's buttons are not taps on the text.
                      Listener(
                        onPointerDown: (_) => _downOnControls = true,
                        child: _chapterEnd(p, chapter),
                      ),
                    ],
                  ),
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
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // The text fades out above the footer; behind the percentage
                // it is gone, so the two never overlap.
                Container(
                  height: 24,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.topCenter,
                      colors: [p.bg, p.bg.withValues(alpha: 0)],
                    ),
                  ),
                ),
                Container(
                  color: p.bg,
                  padding: EdgeInsets.fromLTRB(
                    28,
                    0,
                    28,
                    14 + MediaQuery.paddingOf(context).bottom,
                  ),
                  child: ValueListenableBuilder<double>(
                    valueListenable: _progress,
                    builder: (_, value, _) {
                      if (!_showProgress) return SizedBox.shrink();
                      return Column(
                        children: [
                          Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: Text(
                              '${(value * 100).round()}%  ·  ${t('{n} min left', {'n': minutesLeft(words, value)})}',
                              style: TextStyle(fontSize: 12, color: p.mute),
                            ),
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
              ],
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
    WidgetsBinding.instance.addPostFrameCallback((_) => _measureChrome());
    // The bars always show while loading or on the error card.
    final shown = _chrome || _failed || chapter == null;
    final still = MediaQuery.disableAnimationsOf(context);
    final motion = Duration(milliseconds: still ? 0 : 220);
    return AnimatedTheme(
      // The reader's notices and buttons follow the reading theme.
      data: Theme.of(context).copyWith(
        colorScheme: Theme.of(context).colorScheme.copyWith(primary: accent),
      ),
      child: Scaffold(
        backgroundColor: p.bg,
        body: SafeArea(
          bottom: false,
          child: Stack(
            children: [
              Positioned.fill(
                child: _failed
                    ? Padding(
                        padding: EdgeInsets.only(top: _chromeHeight),
                        child: _errorCard(p),
                      )
                    : chapter == null
                    ? Padding(
                        padding: EdgeInsets.fromLTRB(
                          28,
                          40 + _chromeHeight,
                          28,
                          0,
                        ),
                        child: Skeleton(color: p.chip),
                      )
                    : _body(p, chapter),
              ),
              // Over the text, sliding up out of the way when hidden.
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  ignoring: !shown,
                  child: AnimatedSlide(
                    offset: Offset(0, shown ? 0 : -1),
                    duration: motion,
                    curve: Curves.easeOutCubic,
                    child: AnimatedOpacity(
                      opacity: shown ? 1 : 0,
                      duration: motion,
                      child: ColoredBox(
                        color: p.bg,
                        child: Column(
                          key: _chromeKey,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _topBar(p, chapter),
                            if (chapter != null) ...[
                              if (_offerTranslation ||
                                  chapter.translated != null)
                                _translationStrip(p),
                              SizedBox(height: 6),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
