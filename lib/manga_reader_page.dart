import 'dart:typed_data';

import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'checker.dart' show sourceOf;
import 'l10n.dart';
import 'main.dart' show db;
import 'models.dart';
import 'page_images.dart';
import 'shelves.dart' show anonymous;
import 'source.dart';
import 'sources.dart' show sourceOrigin;
import 'theme.dart';
import 'verify_page.dart';

/// Reader for chapters made of pictures (manga, webtoon): the pages one under
/// the other, in a continuous strip.
///
/// The source gives the list of pages; each picture is fetched when its page
/// is about to show, the one being looked at first ([PageQueue]). A page that
/// came without its picture's address has it looked up at that moment, so a
/// site that works page by page costs a request per page seen, not per page
/// of the chapter.
// shortcut: one reading mode (the vertical strip) and no zoom; paged modes and
// pinch-zoom come with the reader's own settings.
class MangaReaderPage extends StatefulWidget {
  final int novelId, ord;
  const MangaReaderPage({super.key, required this.novelId, required this.ord});

  @override
  State<MangaReaderPage> createState() => _MangaReaderState();
}

class _MangaReaderState extends State<MangaReaderPage> {
  String _novelTitle = '', _chapterTitle = '', _sourceId = '';
  List<MangaPage>? _pages;
  PagesSource? _source;
  PageQueue? _queue;
  String? _error; // why the chapter didn't open
  bool _hasNext = false, _chrome = true, _leaving = false, _finished = false;

  /// How many pictures stay in memory around the page being read.
  static const _inMemory = 24;
  final _bytes = <int, Uint8List>{};
  final _failed = <int, String>{}; // page -> why its picture didn't come
  int _lastWanted = 0;

  final _scroll = ScrollController();
  final _progress = ValueNotifier<double>(0);
  double _resumeAt = 0;
  DateTime _savedAt = DateTime(0);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScrolled);
    _load();
  }

  @override
  void deactivate() {
    _savePosition(); // a scroll position still exists here; not in dispose
    super.deactivate();
  }

  @override
  void dispose() {
    _queue?.close();
    WakelockPlus.disable();
    _scroll.dispose();
    _progress.dispose();
    super.dispose();
  }

  double? get _fraction {
    if (!_scroll.hasClients) return null;
    final max = _scroll.position.maxScrollExtent;
    return max <= 0 ? null : (_scroll.offset / max).clamp(0.0, 1.0);
  }

  void _savePosition() {
    final f = _fraction;
    if (f == null || anonymous.value || _pages == null) return;
    _savedAt = DateTime.now();
    db.saveScroll(widget.novelId, widget.ord, f);
  }

  void _onScrolled() {
    final f = _fraction;
    if (f == null) return;
    _progress.value = f;
    // Which page is being looked at, by how far down the strip.
    final pages = _pages;
    if (pages != null) {
      _lastWanted = (f * pages.length).floor().clamp(0, pages.length - 1);
      _queue?.focusOn(_lastWanted);
    }
    if (DateTime.now().difference(_savedAt).inSeconds >= 3) _savePosition();
    // Read = reached the end of the strip.
    if (!_finished && f >= .97 && !anonymous.value) {
      _finished = true;
      db.finishChapter(widget.novelId, widget.ord);
    }
  }

  Future<void> _load({bool retried = false}) async {
    if (_error != null) setState(() => _error = null);
    try {
      final novel = await db.novel(widget.novelId);
      final chapter = await db.chapter(widget.novelId, widget.ord);
      if (novel == null) throw ParseException(t('novel removed'));
      if (chapter == null) throw ParseException(t('chapter removed'));
      _sourceId = novel.source;
      final source = sourceOf(novel);
      if (source is! PagesSource) {
        throw ParseException(t('this source does not read pages'));
      }
      final pages = await (source as PagesSource).pages(chapter.url);
      final next = await db.chapter(widget.novelId, widget.ord + 1);
      if (!anonymous.value) {
        await db.openChapter(widget.novelId, widget.ord);
        await db.addHistory(
          widget.novelId,
          widget.ord,
          chapter.title,
          DateTime.now(),
        );
      }
      if (await db.getSetting(keepScreenOnKey) != '0') WakelockPlus.enable();
      if (!mounted) return;
      final saved = novel.pointerOrd == widget.ord ? novel.pointerOffset : 0.0;
      setState(() {
        _novelTitle = novel.title;
        _chapterTitle = chapter.title;
        _source = source as PagesSource;
        _pages = pages;
        _hasNext = next != null;
        _resumeAt = saved > 0 && saved <= 1 ? saved : 0;
        _queue = PageQueue(count: pages.length, load: _loadPage)
          ..focusOn((_resumeAt * pages.length).floor());
      });
      // Back where it was left, by the measure the strip has before the
      // pictures come (every page a placeholder of the same height).
      if (_resumeAt > 0) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!_scroll.hasClients) return;
          _scroll.jumpTo(_resumeAt * _scroll.position.maxScrollExtent);
        });
      }
    } on Exception catch (e) {
      if (!mounted) return;
      if (e is FetchException && e.blocked && !retried) {
        if (await verifySite(context, origin: sourceOrigin(_sourceId))) {
          return _load(retried: true);
        }
      }
      if (!mounted) return;
      setState(
        () => _error = switch (e) {
          SourceMissing() => t(
            'This novel has no source: only chapters already downloaded open. '
            'Add the source again in Settings → Sources.',
          ),
          FetchException(:final message) => message,
          ParseException(:final message) => message,
          _ => '$e',
        },
      );
    }
  }

  /// Fetches the picture of page [index]; looks its address up first when the
  /// page came without one.
  Future<void> _loadPage(int index) async {
    final page = _pages![index];
    try {
      final image = page.image ?? await _source!.pageImage(page.url);
      final bytes = await pageImages.get(image, referer: page.referer);
      if (!mounted) return;
      setState(() {
        _bytes[index] = bytes;
        _failed.remove(index);
        _trim();
      });
    } on Exception catch (e) {
      if (!mounted) return;
      setState(
        () => _failed[index] = switch (e) {
          FetchException(:final message) => message,
          ParseException(:final message) => message,
          _ => '$e',
        },
      );
    }
  }

  /// Lets go of the pictures farthest from the page being read: a long chapter
  /// doesn't stay whole in memory. They are on disk, and load again if wanted.
  void _trim() {
    while (_bytes.length > _inMemory) {
      final far = _bytes.keys.reduce(
        (a, b) => (a - _lastWanted).abs() >= (b - _lastWanted).abs() ? a : b,
      );
      _bytes.remove(far);
      _queue?.forget(far);
    }
  }

  void _retry(int index) {
    setState(() => _failed.remove(index));
    _queue
      ?..forget(index)
      ..want(index);
  }

  void _go(int ord) {
    if (_leaving) return;
    _leaving = true;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute<void>(
        builder: (_) => MangaReaderPage(novelId: widget.novelId, ord: ord),
      ),
    );
  }

  Widget _page(int index) {
    _queue?.want(index);
    final bytes = _bytes[index];
    if (bytes != null) {
      return Image.memory(
        bytes,
        width: double.infinity,
        fit: BoxFit.fitWidth,
        gaplessPlayback: true,
        // Decoded at the screen's width: a page scanned large doesn't cost its
        // full size in memory.
        cacheWidth:
            (MediaQuery.sizeOf(context).width *
                    MediaQuery.devicePixelRatioOf(context))
                .round(),
        semanticLabel: t('Page {n}', {'n': index + 1}),
        errorBuilder: (_, _, _) => _placeholder(
          index,
          t('this page is not a picture the app can show'),
        ),
      );
    }
    return _placeholder(index, _failed[index]);
  }

  /// Stands in for a page whose picture hasn't come: about a page's shape, so
  /// the strip has its length from the start.
  Widget _placeholder(int index, String? failed) => AspectRatio(
    aspectRatio: .69,
    child: Center(
      child: failed == null
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(height: 12),
                Text(
                  '${index + 1}',
                  style: const TextStyle(
                    fontSize: 13,
                    color: Color(0x99F2EDE4),
                  ),
                ),
              ],
            )
          : Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Symbols.broken_image_rounded, color: accentText),
                  const SizedBox(height: 10),
                  Text(
                    '${t('Page {n} did not load', {'n': index + 1})}\n$failed',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 13,
                      height: 1.45,
                      color: Color(0xCCF2EDE4),
                    ),
                  ),
                  TextButton(
                    onPressed: () => _retry(index),
                    child: Text(t('Try again')),
                  ),
                ],
              ),
            ),
    ),
  );

  /// After the last page: on to the next chapter, or back.
  Widget _end() => Padding(
    padding: EdgeInsets.fromLTRB(
      26,
      40,
      26,
      60 + MediaQuery.paddingOf(context).bottom,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          t('END OF'),
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.76,
            color: Color(0x99F2EDE4),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          t('Chapter {n}', {'n': widget.ord}),
          textAlign: TextAlign.center,
          style: GoogleFonts.instrumentSerif(
            fontSize: 44,
            height: 1,
            color: const Color(0xFFF2EDE4),
          ),
        ),
        const SizedBox(height: 26),
        if (_hasNext) ...[
          FilledButton.icon(
            icon: const Icon(Symbols.play_arrow_rounded, size: 20),
            label: Text(t('Read ch. {n}', {'n': widget.ord + 1})),
            onPressed: () => _go(widget.ord + 1),
          ),
          const SizedBox(height: 8),
        ],
        OutlinedButton(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, 52),
            shape: const StadiumBorder(),
            foregroundColor: const Color(0xFFF2EDE4),
            side: const BorderSide(color: Color(0x33F2EDE4)),
          ),
          onPressed: () => Navigator.pop(context),
          child: Text(t('Back to the novel')),
        ),
        if (widget.ord > 1)
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: const Color(0x99F2EDE4),
            ),
            onPressed: () => _go(widget.ord - 1),
            child: Text(t('Previous chapter')),
          ),
      ],
    ),
  );

  Widget _topBar() => Container(
    padding: EdgeInsets.fromLTRB(6, MediaQuery.paddingOf(context).top, 10, 6),
    color: const Color(0xE6141210),
    child: Row(
      children: [
        IconButton(
          icon: const Icon(
            Symbols.arrow_back_rounded,
            color: Color(0xFFF2EDE4),
          ),
          tooltip: t('Back'),
          onPressed: () => Navigator.pop(context),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _novelTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: Color(0x99F2EDE4)),
              ),
              Text(
                '${t('Ch. {n}', {'n': widget.ord})}${_chapterTitle.isEmpty ? '' : ' · $_chapterTitle'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFFF2EDE4),
                ),
              ),
            ],
          ),
        ),
        if (widget.ord > 1)
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(
              Symbols.chevron_left_rounded,
              color: Color(0xFFF2EDE4),
            ),
            tooltip: t('Previous chapter'),
            onPressed: () => _go(widget.ord - 1),
          ),
        if (_hasNext)
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(
              Symbols.chevron_right_rounded,
              color: Color(0xFFF2EDE4),
            ),
            tooltip: t('Next chapter'),
            onPressed: () => _go(widget.ord + 1),
          ),
      ],
    ),
  );

  Widget _failure(String error) => Center(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 30),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Symbols.cloud_alert_rounded, size: 32, color: accentText),
          const SizedBox(height: 12),
          Text(
            '${t('Could not load ch. {n}', {'n': widget.ord})}\n$error',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 13.5,
              height: 1.5,
              color: Color(0xCCF2EDE4),
            ),
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            icon: const Icon(Symbols.refresh_rounded, size: 20),
            label: Text(t('Try again')),
            onPressed: _load,
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final pages = _pages;
    final error = _error;
    return Scaffold(
      backgroundColor: const Color(0xFF0B0A09),
      body: Stack(
        children: [
          if (error != null)
            _failure(error)
          else if (pages == null)
            const Center(child: CircularProgressIndicator(strokeWidth: 2))
          else
            GestureDetector(
              behavior: HitTestBehavior.translucent,
              // A tap hides or shows the bars.
              onTap: () => setState(() => _chrome = !_chrome),
              child: ListView.builder(
                controller: _scroll,
                padding: EdgeInsets.zero,
                // The queue asks for the next pages by itself: no need to
                // build far ahead.
                itemCount: pages.length + 1,
                itemBuilder: (_, i) => i < pages.length ? _page(i) : _end(),
              ),
            ),
          if (_chrome || error != null || pages == null)
            Positioned(top: 0, left: 0, right: 0, child: _topBar()),
          if (_chrome && pages != null)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: IgnorePointer(
                child: Container(
                  padding: EdgeInsets.fromLTRB(
                    22,
                    8,
                    22,
                    10 + MediaQuery.paddingOf(context).bottom,
                  ),
                  color: const Color(0xE6141210),
                  child: ValueListenableBuilder<double>(
                    valueListenable: _progress,
                    builder: (_, value, _) => Row(
                      children: [
                        Text(
                          // Which page, by how far down the strip.
                          t('Page {n} of {total}', {
                            'n':
                                (value * pages.length).floor().clamp(
                                  0,
                                  pages.length - 1,
                                ) +
                                1,
                            'total': pages.length,
                          }),
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0x99F2EDE4),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(1),
                            child: LinearProgressIndicator(
                              value: value,
                              minHeight: 2,
                              backgroundColor: const Color(0x33F2EDE4),
                              color: accent,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
