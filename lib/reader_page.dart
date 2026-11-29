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
import 'sources.dart' show readsPages, sourceOrigin, sourceRegistry;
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

/// Novel reader (screen 08): "Aa" opens the settings, translation strip on top.
class ReaderPage extends StatefulWidget {
  final int novelId, ord;

  /// Opens already reading aloud (the previous chapter was being read aloud).
  final bool speak;
  const ReaderPage({
    super.key,
    required this.novelId,
    required this.ord,
    this.speak = false,
  });

  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends State<ReaderPage> with WidgetsBindingObserver {
  ChapterRow? _chapter, _next;
  String _novelTitle = '', _coverUrl = '', _source = '', _error = '';
  String _chapterUrl = ''; // for "Open in browser" when the source fails
  Uint8List? _cover;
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
    updateShortcuts(db); // this novel goes first on the app icon
    WidgetsBinding.instance.removeObserver(this);
    // Going to another chapter, the next reader starts before this one is
    // disposed of: the screen and the voice are its own by now.
    if (!_leaving) WakelockPlus.disable();
    _pages = false; // gives the volume buttons back
    _captureVolume();
    if (_speaking != null) _tts?.stop();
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
                MangaReaderPage(novelId: widget.novelId, ord: widget.ord),
            transitionDuration: Duration.zero,
          ),
        );
        return;
      }
      final first = await db.chapter(widget.novelId, widget.ord);
      if (first == null) throw ParseException(t('chapter removed'));
      _chapterUrl = first.url;
      // The previous chapter may still be fetching this one: wait for it
      // instead of fetching twice.
      final pending = _prefetching[first.id];
      if (pending != null) await pending;
      ChapterRow? chapter = pending == null
          ? first
          : await db.chapter(widget.novelId, widget.ord) ?? first;
      if (chapter.content == null) {
        if (novel == null) throw ParseException(t('novel removed'));
        final content = await sourceOf(novel).chapter(chapter.url);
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
      final next = await db.chapter(widget.novelId, widget.ord + 1);
      final autoAdvance = await db.getSetting(autoAdvanceKey) != '0';
      Gap? gapAhead;
      if (await db.getSetting(detectGapsKey) == '1') {
        // From a little before this chapter (a number to count from) to a
        // few hundred ahead: a gap further on shows when you get nearer.
        gapAhead = findGaps(
          await db.chapterTitles(widget.novelId, from: widget.ord - 20),
        ).where((g) => g.beforeOrd > widget.ord).firstOrNull;
      }
      final font =
          double.tryParse(await db.getSetting(readerFontKey) ?? '') ?? 18;
      final line =
          double.tryParse(await db.getSetting(_lineKey) ?? '') ??
          readerLineHeights[1];
      final theme = await db.getSetting(readerThemeKey);
      final fontId = await db.getSetting(readerSerifKey) ?? '1';
      _volumeKeys = await db.getSetting(readerVolumeKeysKey) != '0';
      _ttsRate = double.tryParse(await db.getSetting(_ttsRateKey) ?? '') ?? 1;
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
      _to = await translateTo(db);
      // A novel from a source in that language is already in it.
      final from = sourceRegistry.byId(novel?.source ?? '');
      _offerTranslation =
          (await db.getSetting(translatorKey) ?? 'off') != 'off' &&
          (from == null || translatesSource(from, _to));
      final auto =
          _offerTranslation && await db.getSetting(autoTranslateKey) == '1';
      _from = from?.lang ?? 'en';
      if (!mounted) return;
      final themeIndex = readerPalettes.indexWhere((p) => p.label == theme);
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
      _captureVolume();
      _prefetchNext();
      if (widget.speak) _speak(0);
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
  Future<void> _toggleTranslation() async {
    final chapter = _chapter;
    if (chapter == null || _translating) return;
    _stopSpeaking(); // the text and its language are about to change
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
    await _prefetchNext(); // shares the fetch instead of doing a second one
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

  /// Chapter fetches under way, by chapter id: the next reader waits for it.
  static final _prefetching = <int, Future<void>>{};

  /// Fetches the next chapter's text while you read this one, so advancing
  /// doesn't wait for the network. Respects "Download only on Wi-Fi".
  Future<void> _prefetchNext() async {
    final next = _next;
    if (next == null || next.content != null) return;
    if (!await downloadAllowed(db)) return;
    await (_prefetching[next.id] ??= () async {
      try {
        final owner = await db.novel(widget.novelId);
        if (owner == null) return;
        final fetched = await sourceOf(owner).chapter(next.url);
        await db.saveContent(next.id, fetched.text, published: fetched.date);
      } on Exception {
        // Opening the chapter tries again and shows the error there.
      } finally {
        _prefetching.remove(next.id);
      }
    }());
    final fresh = await db.chapter(widget.novelId, next.ord);
    if (mounted && fresh != null) setState(() => _next = fresh);
  }

  void _go(int ord, {bool speak = false}) {
    if (_leaving) return;
    _leaving = true;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute<void>(
        builder: (_) =>
            ReaderPage(novelId: widget.novelId, ord: ord, speak: speak),
      ),
    );
  }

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

  /// Reads the chapter aloud from paragraph [i], one paragraph at a time, and
  /// goes on to the next chapter at the end.
  // shortcut: only while the app is open (no foreground service or lock-screen
  // controls); upgrade to an audio service if it has to survive the background.
  Future<void> _speak(int i) async {
    final paragraphs = _text.split('\n\n');
    while (i < paragraphs.length && paragraphs[i].trim().isEmpty) {
      i++;
    }
    if (i >= paragraphs.length) {
      _stopSpeaking();
      if (!anonymous.value) db.finishChapter(widget.novelId, widget.ord);
      if (_hasNext) _go(widget.ord + 1, speak: true);
      return;
    }
    final tts = _engine;
    setState(() => _speaking = i);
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
      await tts.setLanguage(_ttsLang);
      // Speed and voice are read on every paragraph: a change made while
      // listening is heard from the next one. The plugin doubles the rate on
      // Android, where 1 is the normal speed.
      await tts.setSpeechRate(_ttsRate / 2);
      final voice = (await db.getSetting(_ttsVoiceKey(_ttsLang)))?.split('|');
      if (voice != null && voice.length == 2) {
        await tts.setVoice({'name': voice[0], 'locale': voice[1]});
      }
      await tts.speak(paragraphs[i]);
    } on Exception catch (e) {
      _stopSpeaking();
      _say(t('Could not read aloud: {error}', {'error': e}));
    }
  }

  void _stopSpeaking() {
    if (_speaking == null) return;
    _tts?.stop();
    if (!mounted) return;
    setState(() => _speaking = null);
    _captureVolume();
  }

  /// Starts reading aloud at the paragraph closest to where you are.
  FlutterTts get _engine => _tts ??= FlutterTts()
    ..setCompletionHandler(() {
      final at = _speaking;
      if (at != null && mounted) _speak(at + 1);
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

  void _speakFromHere() =>
      _speak(((_fraction ?? 0) * _text.split('\n\n').length).floor());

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

  /// A tap on the text. In Pages the sides turn the page; anywhere else it
  /// hides or shows the bars.
  void _onTap(Offset at) {
    final x = at.dx / MediaQuery.sizeOf(context).width;
    if (_pages && (x < .3 || x > .7)) return _turnPage(x > .7);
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
    final at = await db.chapterPosition(
      widget.novelId,
      widget.ord,
      desc: false,
    );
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
              final here = c.ord == widget.ord;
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
    if (ord != null && ord != widget.ord) _go(ord);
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
            db.setSetting(key, value);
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
              Column(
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
                              onTap: () => change(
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
                    onTap: () {
                      Navigator.pop(ctx);
                      _speaking == null ? _speakFromHere() : _stopSpeaking();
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
                    chapter == null
                        ? t('Ch. {n}', {'n': widget.ord})
                        : chapter.name,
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
            icon: Icon(Symbols.stop_circle_rounded, color: p.acc),
            tooltip: t('Stop reading aloud'),
            onPressed: _stopSpeaking,
          ),
        if (chapter != null && widget.ord > 1)
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: Icon(Symbols.chevron_left_rounded, color: p.fg),
            tooltip: t('Previous chapter'),
            onPressed: () => _go(widget.ord - 1),
          ),
        if (_hasNext)
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: Icon(Symbols.chevron_right_rounded, color: p.fg),
            tooltip: t('Next chapter'),
            onPressed: () => _go(widget.ord + 1),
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
          t('Chapter {n}', {'n': chapterNo(widget.ord, chapter.title)}),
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
            label: Text(
              t('Read ch. {n}', {'n': chapterNo(next.ord, next.title)}),
            ),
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
    final text = _text;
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
                            for (final (i, paragraph)
                                in text.split('\n\n').indexed)
                              Padding(
                                padding: EdgeInsets.only(bottom: _font * .9),
                                // The paragraph being read aloud is marked.
                                child: DecoratedBox(
                                  key: i == _speaking ? _spokenKey : null,
                                  decoration: BoxDecoration(
                                    color: i == _speaking ? p.chip : null,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    paragraph,
                                    style: style,
                                    textAlign: _justify
                                        ? TextAlign.justify
                                        : TextAlign.start,
                                  ),
                                ),
                              ),
                          ],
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
                              '${(value * 100).round()}%',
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
