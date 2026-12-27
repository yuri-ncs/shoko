import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'checker.dart' show sourceOf;
import 'db.dart' show chapterName, chapterNo;
import 'l10n.dart';
import 'main.dart' show db;
import 'manga_image.dart';
import 'manga_ocr.dart';
import 'manga_settings.dart';
import 'models.dart';
import 'page_images.dart';
import 'reader_page.dart' show chapterOpened;
import 'settings_widgets.dart' show pickOption;
import 'shelves.dart' show anonymous;
import 'source.dart';
import 'shortcuts.dart';
import 'sources.dart' show isLocalBook, sourceOrigin;
import 'theme.dart';
import 'translator.dart' show currentTranslator;
import 'verify_page.dart';

/// Paged mode: what a tap at [x] on a screen [width] wide does. The outer
/// thirds turn the page (1 forward, -1 back, in reading order; right to left
/// the story moves on to the left); the middle third gives 0.
int sideTurn(double x, double width, {required bool rtl}) {
  if (width <= 0 || (x >= width / 3 && x <= width * 2 / 3)) return 0;
  return (x < width / 3) == rtl ? 1 : -1;
}

bool mangaUsesSpread(Size viewport) =>
    viewport.width > viewport.height || viewport.shortestSide >= 600;

List<int> mangaSpread(int slot, int count, int perView, {bool rtl = false}) {
  final start = slot * perView;
  final stop = math.min(start + perView, count);
  if (rtl) return [for (var i = stop - 1; i >= start; i--) i];
  return [for (var i = start; i < stop; i++) i];
}

/// Stops the strip where [stop] says, short of where a drag or fling would go.
class _PageGate extends ScrollPhysics {
  final double Function(double from, double to) stop;
  const _PageGate(this.stop, {super.parent});

  @override
  _PageGate applyTo(ScrollPhysics? ancestor) =>
      _PageGate(stop, parent: buildParent(ancestor));

  @override
  double applyBoundaryConditions(ScrollMetrics position, double value) {
    final to = stop(position.pixels, value);
    return to == value
        ? super.applyBoundaryConditions(position, value)
        : value - to;
  }
}

/// Displays downloaded or online pages as a strip, single pages, or spreads.
/// [PageQueue] prioritizes the current view when loading the chapter's images.
class MangaReaderPage extends StatefulWidget {
  final int novelId, ord;
  const MangaReaderPage({super.key, required this.novelId, required this.ord});

  @override
  State<MangaReaderPage> createState() => _MangaReaderState();
}

class _MangaReaderState extends State<MangaReaderPage>
    with WidgetsBindingObserver {
  String _novelTitle = '', _chapterTitle = '', _nextTitle = '', _sourceId = '';
  List<MangaPage>? _pages;
  PagesSource? _source;

  /// The chapter's pictures on disk, when it was downloaded.
  List<File>? _stored;
  PageQueue? _queue;
  String? _error; // why the chapter didn't open
  bool _hasNext = false, _chrome = true, _leaving = false, _finished = false;
  final _prefs = <String, String>{};

  static const _memoryBudget = 36 * 1024 * 1024;
  int _memoryUsed = 0;
  int _preload = 1;
  (int, int) _onlineBudget = (2, 1);
  StreamSubscription<List<ConnectivityResult>>? _network;
  final _bytes = <int, Uint8List>{};
  final _failed = <int, String>{}; // page -> why its picture didn't come
  int _lastWanted = 0;

  /// Width over height of the pages whose picture has come. It stays after the
  /// picture leaves memory, so a page keeps its height when scrolled back to.
  final _ratios = <int, double>{};

  /// The farthest page read, or resumed at. Pages before it are behind.
  int _furthest = 0;

  final _scroll = ScrollController();
  final _progress = ValueNotifier<double>(0);
  final _stripViewport = GlobalKey();
  final _stripItems = <int, GlobalKey>{};
  bool _stripFocusScheduled = false;

  /// The page index stays in reading order across direction and layout changes.
  bool _paged = false,
      _rtl = true,
      _taps = true,
      _zoomed = false,
      _atEnd = false;
  PageController? _pager;
  int _at = 0, _perView = 1;
  int get _viewCount => ((_pages?.length ?? 0) + _perView - 1) ~/ _perView;
  int get _viewAt => _atEnd ? _viewCount : _at ~/ _perView;
  Size _viewport = Size.zero;
  final _zoom = TransformationController();
  double _resumeAt = 0;
  DateTime _savedAt = DateTime(0);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScrolled);
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _viewport = MediaQuery.sizeOf(context);
    if (_paged) _syncPageLayout();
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
    updateShortcuts(db); // this work goes first on the app icon
    WidgetsBinding.instance.removeObserver(this);
    _queue?.close();
    _network?.cancel();
    // Going to another chapter, the next reader starts before this one is
    // disposed of: the screen is its own by now.
    if (!_leaving) WakelockPlus.disable();
    _scroll.dispose();
    _pager?.dispose();
    _zoom.dispose();
    _progress.dispose();
    super.dispose();
  }

  double? get _fraction {
    if (_paged) {
      final n = _pages?.length ?? 0;
      return n == 0 ? null : (n == 1 ? 1.0 : _at / (n - 1));
    }
    if (!_scroll.hasClients) return null;
    final max = _scroll.position.maxScrollExtent;
    return max <= 0 ? null : (_scroll.offset / max).clamp(0.0, 1.0);
  }

  double get _pagedProgress {
    final count = _pages!.length;
    final last = math.min(count - 1, (_viewAt + 1) * _perView - 1);
    return count == 1 ? 1 : last / (count - 1);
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
    _scheduleStripFocus();
    _reached(f);
  }

  void _scheduleStripFocus() {
    if (_stripFocusScheduled) return;
    _stripFocusScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _stripFocusScheduled = false;
      if (!mounted) return;
      final current = _visibleStripPage();
      if (current == null) return;
      if (_ratios.containsKey(current)) {
        _furthest = math.max(_furthest, current);
      }
      _focusOn(current);
    });
  }

  /// Where page [index] starts in the strip and its height; null if the list
  /// hasn't built it.
  (double top, double height)? _stripBox(int index) {
    final box = _stripItems[index]?.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (viewport == null) return null;
    return (viewport.getOffsetToReveal(box, 0).offset, box.size.height);
  }

  /// A page still loading holds the scroll: going on, at its bottom; going
  /// back, at its top. One that failed lets it through.
  double _stopAt(double from, double to) {
    final view = _scroll.position.viewportDimension;
    var stop = to;
    for (final i in _stripItems.keys) {
      if (_ratios.containsKey(i) || _failed.containsKey(i)) continue;
      final box = _stripBox(i);
      if (box == null) continue;
      final (top, height) = box;
      if (to > from && i >= _furthest && top + height > from) {
        stop = math.min(stop, math.max(from, top + height - view));
      } else if (to < from && i < _furthest && top <= from) {
        stop = math.max(stop, math.min(from, top));
      }
    }
    return stop;
  }

  /// How far the strip has to move so that what is being read stays in place
  /// when page [index] takes the height of its picture.
  double _shiftFor(int index, double ratio) {
    final box = _paged || !_scroll.hasClients ? null : _stripBox(index);
    if (box == null) return 0;
    final (top, height) = box;
    final position = _scroll.position;
    final above = position.pixels - top;
    if (above <= -position.viewportDimension) return 0; // still below
    final share = index < _furthest ? 1.0 : (above / height).clamp(0.0, 1.0);
    return share * (_viewport.width / ratio - height);
  }

  int? _visibleStripPage() {
    final viewport = _stripViewport.currentContext?.findRenderObject();
    if (viewport is! RenderBox || !viewport.attached || !viewport.hasSize) {
      return null;
    }
    final center = viewport.size.height / 2;
    for (final MapEntry(:key, :value) in _stripItems.entries) {
      final box = value.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
      final bottom = box
          .localToGlobal(Offset(0, box.size.height), ancestor: viewport)
          .dy;
      if (top <= center && bottom > center) return key;
    }
    return null;
  }

  void _focusOn(int index) {
    _lastWanted = index;
    _queue?.focusOn(index, visiblePages: _paged ? _perView : 1);
    _trim();
  }

  /// Saves where the chapter is (every 3 s) and marks it read at its end:
  /// the bottom of the strip or the last page.
  void _reached(double f) {
    if (DateTime.now().difference(_savedAt).inSeconds >= 3) _savePosition();
    final pagedEnd = _paged && _viewAt >= _viewCount - 1;
    if (!_finished && (f >= .97 || pagedEnd) && !anonymous.value) {
      _finished = true;
      db.finishChapter(widget.novelId, widget.ord);
    }
  }

  void _syncPageLayout() {
    final perView = _prefs[mangaSpreadsKey] == '1' && mangaUsesSpread(_viewport)
        ? 2
        : 1;
    final old = _pager;
    if (old != null && perView == _perView) return;
    _perView = perView;
    _pager = PageController(initialPage: _viewAt, keepPage: false);
    if (old != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
      _zoom.value = Matrix4.identity();
      _zoomed = false;
    }
    _updatePreload();
    _focusOn(_at ~/ _perView * _perView);
    _progress.value = _pagedProgress;
  }

  /// Paged mode: a page or spread came into view. The final slot holds the
  /// chapter navigation.
  void _onPage(int i) {
    final pages = _pages;
    if (pages == null || pages.isEmpty) return;
    setState(() {
      _atEnd = i == _viewCount;
      _at = _atEnd ? pages.length - 1 : i * _perView;
      _zoomed = false;
    });
    _focusOn(_at);
    _zoom.value = Matrix4.identity();
    final f = _fraction ?? 0;
    _progress.value = _pagedProgress;
    _reached(f);
  }

  /// Paged mode: one page forward ([step] 1) or back (-1), in reading order.
  void _turn(int step) {
    final pager = _pager;
    if (pager == null || !pager.hasClients) return;
    final to = (pager.page ?? 0).round() + step;
    if (to < 0 || to > _viewCount) return;
    pager.animateToPage(
      to,
      duration: Duration(
        milliseconds: MediaQuery.disableAnimationsOf(context) ? 1 : 250,
      ),
      curve: Curves.easeOutCubic,
    );
  }

  /// A tap: on the sides it turns the page (with that setting on, in paged
  /// mode); in the middle, or anywhere otherwise, it hides or shows the bars.
  void _onTap(TapUpDetails d) {
    final turn = _paged && _taps
        ? sideTurn(d.localPosition.dx, _viewport.width, rtl: _rtl)
        : 0;
    turn == 0 ? setState(() => _chrome = !_chrome) : _turn(turn);
  }

  Future<void> _load({bool retried = false}) async {
    if (_error != null) setState(() => _error = null);
    try {
      final novel = await db.novel(widget.novelId);
      final chapter = await db.chapter(widget.novelId, widget.ord);
      if (novel == null) throw ParseException(t('novel removed'));
      if (chapter == null) throw ParseException(t('chapter removed'));
      _sourceId = novel.source;
      // Downloaded: read from disk, with no source and no internet.
      final stored = db.storedPages(chapter);
      PagesSource? source;
      if (stored == null) {
        if (novel.lockedChapters.containsKey(chapter.url)) {
          throw ParseException(
            t('This chapter is not yet available for free.'),
          );
        }
        final found = sourceOf(novel);
        if (found is! PagesSource) {
          throw ParseException(t('this source does not read pages'));
        }
        source = found as PagesSource;
      }
      final pages =
          stored?.map((_) => const MangaPage()).toList() ??
          await source!.pages(chapter.url);
      if (pages.isEmpty) throw ParseException(t('This chapter has no pages'));
      final next = await db.chapter(widget.novelId, widget.ord + 1);
      await chapterOpened(widget.novelId, widget.ord, chapter.title);
      final prefs = await Future.wait(mangaReaderKeys.map(db.getSetting));
      if (!mounted) return;
      for (final (index, value) in prefs.indexed) {
        if (value != null) _prefs[mangaReaderKeys[index]] = value;
      }
      final saved = novel.pointerOrd == widget.ord ? novel.pointerOffset : 0.0;
      setState(() {
        _novelTitle = novel.title;
        _chapterTitle = chapter.title;
        _source = source;
        _stored = stored;
        _pages = pages;
        _hasNext = next != null;
        _nextTitle = next?.title ?? '';
        _resumeAt = saved > 0 && saved <= 1 ? saved : 0;
        _paged = _prefs[mangaModeKey] == '1';
        _rtl = _prefs[mangaRtlKey] != '0';
        _taps = _prefs[mangaTapsKey] != '0';
        _at = (_resumeAt * (pages.length - 1)).round();
        _furthest = math.min(
          pages.length - 1,
          (_resumeAt * pages.length).floor(),
        );
        _queue = PageQueue(count: pages.length, load: _loadPage);
        _updatePreload();
        if (_paged) {
          _syncPageLayout();
        } else {
          _focusOn(_furthest);
        }
        if (!_paged) _progress.value = _resumeAt;
      });
      if (stored == null) unawaited(_watchNetwork());
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_paged) {
          _reached(_fraction ?? 0);
        } else if (_scroll.hasClients) {
          // Restore the strip position while every unloaded page is still
          // represented by a placeholder of the same height.
          if (_resumeAt > 0) {
            _scroll.jumpTo(_resumeAt * _scroll.position.maxScrollExtent);
          }
          _scheduleStripFocus();
        }
      });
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
          SourceMissing() when isLocalBook(_sourceId) => t(
            'Import the original file again in Profile → Import a book.',
          ),
          SourceMissing() => t(
            'This novel has no source: only chapters already downloaded open. '
            'Add the source again in Profile → Sources.',
          ),
          FetchException(:final message) => message,
          ParseException(:final message) => message,
          _ => '$e',
        },
      );
    }
  }

  Future<void> _watchNetwork() async {
    final connectivity = Connectivity();
    try {
      final initial = await connectivity.checkConnectivity();
      if (!mounted) return;
      _networkChanged(initial);
      _network = connectivity.onConnectivityChanged.listen(
        _networkChanged,
        onError: (Object _) {},
      );
    } on Exception {
      // The conservative default is enough if network type is unavailable.
    }
  }

  void _networkChanged(List<ConnectivityResult> connection) {
    if (!mounted) return;
    _onlineBudget = switch (connection) {
      [ConnectivityResult.none] => (1, 0),
      _
          when connection.contains(ConnectivityResult.wifi) ||
              connection.contains(ConnectivityResult.ethernet) =>
        (3, 4),
      _ => (2, 1),
    };
    _updatePreload();
    _trim();
  }

  void _updatePreload() {
    final (parallel, budget) = _stored != null ? (2, 4) : _onlineBudget;
    final typical = _bytes.isEmpty
        ? 1
        : math.max(1, _memoryUsed ~/ _bytes.length);
    _preload = math.min(
      budget,
      math.max(0, _memoryBudget ~/ typical - _perView),
    );
    _queue?.configure(parallel: parallel, ahead: _preload);
  }

  /// Fetches the picture of page [index]; looks its address up first when the
  /// page came without one.
  Future<void> _loadPage(int index) async {
    final page = _pages![index];
    try {
      final stored = _stored;
      final Uint8List bytes;
      if (stored != null) {
        bytes = await stored[index].readAsBytes();
      } else {
        final image = page.image ?? await _source!.pageImage(page.url);
        bytes = await pageImages.get(image, referer: page.referer);
      }
      final ratio = _ratios[index] ?? await mangaPictureRatio(bytes);
      if (!mounted) return;
      final shift = _shiftFor(index, ratio);
      if (shift != 0) _scroll.position.correctBy(shift);
      setState(() {
        _ratios[index] = ratio;
        _bytes[index] = bytes;
        _memoryUsed += bytes.lengthInBytes;
        _failed.remove(index);
        _updatePreload();
        _trim(justLoaded: index);
      });
      if (!_paged) _scheduleStripFocus();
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
  void _trim({int? justLoaded}) {
    if (_memoryUsed <= _memoryBudget && _bytes.length <= 24) return;
    final keepThrough = _lastWanted + (_paged ? _perView : 1) + _preload;
    final candidates =
        _bytes.keys
            .where(
              (i) =>
                  i != justLoaded && (i < _lastWanted - 1 || i >= keepThrough),
            )
            .toList()
          ..sort(
            (a, b) =>
                (b - _lastWanted).abs().compareTo((a - _lastWanted).abs()),
          );
    for (final i in candidates) {
      if (_memoryUsed <= _memoryBudget && _bytes.length <= 24) break;
      _memoryUsed -= _bytes.remove(i)!.lengthInBytes;
      _queue?.forget(i);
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

  void _showImageControls() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      sheetAnimationStyle: shokoSheetMotion,
      backgroundColor: palette.surface,
      builder: (context) => StatefulBuilder(
        builder: (context, updateSheet) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                GroupTitle(t('IMAGE ADJUSTMENTS')),
                MangaImageControls(
                  settings: MangaImageSettings.fromPrefs(_prefs),
                  onChanged: (key, value, persist) {
                    if (!mounted) return;
                    setState(() => _prefs[key] = value);
                    updateSheet(() {});
                    if (persist) unawaited(db.setSetting(key, value));
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _translateVisiblePage() async {
    final pages = _pages;
    if (pages == null || _atEnd) return;
    final visible = _paged
        ? mangaSpread(_viewAt, pages.length, _perView)
        : [_visibleStripPage() ?? _lastWanted];
    final ready = visible.where(_bytes.containsKey).toList();
    if (ready.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(t('Wait for the page image to load.'))),
      );
      return;
    }
    final selected = ready.length == 1
        ? 0
        : await pickOption(context, t('Translate page'), [
            for (final i in ready) t('Page {n}', {'n': i + 1}),
          ], -1);
    if (selected == null || !mounted) return;
    final index = ready[selected];
    final bytes = _bytes[index];
    if (bytes == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      sheetAnimationStyle: shokoSheetMotion,
      backgroundColor: palette.surface,
      builder: (_) => MangaOcrSheet(
        pageNumber: index + 1,
        bytes: bytes,
        translator: () => currentTranslator(db, novelId: widget.novelId),
      ),
    );
  }

  Widget _page(
    int index, {
    bool half = false,
    bool contain = false,
    Alignment alignment = Alignment.center,
  }) {
    _queue?.want(index);
    final bytes = _bytes[index];
    if (bytes != null) {
      return MangaPicture(
        bytes: bytes,
        settings: MangaImageSettings.fromPrefs(_prefs),
        fit: half || contain ? BoxFit.contain : BoxFit.fitWidth,
        alignment: alignment,
        cacheWidth: math.max(
          1,
          (_viewport.width *
                  MediaQuery.devicePixelRatioOf(context) /
                  (half ? 2 : 1))
              .round(),
        ),
        ratio: _ratios[index] ?? mangaPageRatio,
        label: t('Page {n}', {'n': index + 1}),
        errorBuilder: (_, _, _) => _placeholder(
          index,
          t('this page is not a picture the app can show'),
        ),
      );
    }
    return _placeholder(index, _failed[index]);
  }

  Widget _pagedView(List<MangaPage> pages) => PageView.builder(
    key: ObjectKey(_pager),
    controller: _pager,
    reverse: _rtl,
    physics: _zoomed ? const NeverScrollableScrollPhysics() : null,
    onPageChanged: _onPage,
    itemCount: _viewCount + 1,
    itemBuilder: (_, slot) {
      if (slot == _viewCount) {
        return Center(child: SingleChildScrollView(child: _end()));
      }
      final indices = mangaSpread(slot, pages.length, _perView, rtl: _rtl);
      final active = slot == _viewAt;
      final Widget content;
      if (indices.length == 2) {
        content = Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          textDirection: TextDirection.ltr,
          children: [
            Expanded(
              child: _page(
                indices.first,
                half: true,
                alignment: Alignment.centerRight,
              ),
            ),
            Expanded(
              child: _page(
                indices.last,
                half: true,
                alignment: Alignment.centerLeft,
              ),
            ),
          ],
        );
      } else if (_perView == 2) {
        content = SizedBox.expand(child: _page(indices.single, contain: true));
      } else {
        content = Center(
          child: SingleChildScrollView(child: _page(indices.single)),
        );
      }
      return InteractiveViewer(
        transformationController: active ? _zoom : null,
        maxScale: 4,
        onInteractionEnd: active
            ? (_) {
                final zoomed = _zoom.value.getMaxScaleOnAxis() > 1.01;
                if (zoomed != _zoomed) setState(() => _zoomed = zoomed);
              }
            : null,
        child: content,
      );
    },
  );

  Widget _stripView(List<MangaPage> pages) =>
      NotificationListener<ScrollUpdateNotification>(
        onNotification: (n) {
          if (n.dragDetails != null && (n.scrollDelta ?? 0) > 2 && _chrome) {
            setState(() => _chrome = false);
          }
          return false;
        },
        child: SizedBox.expand(
          key: _stripViewport,
          child: InteractiveViewer(
            maxScale: 4,
            onInteractionEnd: (_) => _scheduleStripFocus(),
            child: ListView.builder(
              controller: _scroll,
              physics: _PageGate(_stopAt),
              padding: EdgeInsets.zero,
              itemCount: pages.length + 1,
              itemBuilder: (_, i) => i == pages.length
                  ? _end()
                  : KeyedSubtree(
                      key: _stripItems.putIfAbsent(i, GlobalKey.new),
                      child: _page(i),
                    ),
            ),
          ),
        ),
      );

  /// Stands in for a page whose picture isn't in memory: its own shape once
  /// known, before that about a page's, so the strip has its length.
  Widget _placeholder(int index, String? failed) => AspectRatio(
    aspectRatio: failed == null
        ? _ratios[index] ?? mangaPageRatio
        : mangaPageRatio,
    child: Center(
      child: failed == null
          ? FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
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
              ),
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
          t('Chapter {n}', {'n': chapterNo(widget.ord, _chapterTitle)}),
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
            label: Text(
              t('Read ch. {n}', {'n': chapterNo(widget.ord + 1, _nextTitle)}),
            ),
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
                chapterName(widget.ord, _chapterTitle),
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
        if (_pages != null) ...[
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(
              Symbols.translate_rounded,
              color: Color(0xFFF2EDE4),
            ),
            tooltip: t('Translate page'),
            onPressed: _atEnd ? null : _translateVisiblePage,
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(Symbols.tune_rounded, color: Color(0xFFF2EDE4)),
            tooltip: t('Image adjustments'),
            onPressed: _showImageControls,
          ),
        ],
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

  String _pageLabel(double progress, int count) {
    if (_paged && !_atEnd) {
      final pages = mangaSpread(_viewAt, count, _perView);
      if (pages.length > 1) {
        return t('Pages {first}–{last} of {total}', {
          'first': pages.first + 1,
          'last': pages.last + 1,
          'total': count,
        });
      }
      return t('Page {n} of {total}', {'n': _at + 1, 'total': count});
    }
    return t('Page {n} of {total}', {
      'n': (progress * count).floor().clamp(0, count - 1) + 1,
      'total': count,
    });
  }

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
              onTapUp: _onTap,
              child: _paged ? _pagedView(pages) : _stripView(pages),
            ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: _slide(
              shown: _chrome || error != null || pages == null,
              from: -1,
              child: _topBar(),
            ),
          ),
          if (pages != null)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: _slide(
                shown: _chrome,
                from: 1,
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
                            _pageLabel(value, pages.length),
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
            ),
        ],
      ),
    );
  }

  /// A bar that slides out of the screen ([from] -1 up, 1 down) and fades
  /// when hidden, and lets taps through while it is away.
  Widget _slide({
    required bool shown,
    required double from,
    required Widget child,
  }) {
    final motion = Duration(
      milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 220,
    );
    return IgnorePointer(
      ignoring: !shown,
      child: AnimatedSlide(
        offset: Offset(0, shown ? 0 : from),
        duration: motion,
        curve: Curves.easeOutCubic,
        child: AnimatedOpacity(
          opacity: shown ? 1 : 0,
          duration: motion,
          child: child,
        ),
      ),
    );
  }
}
