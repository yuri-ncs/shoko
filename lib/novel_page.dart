import 'dart:async';

import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'chapter_window.dart';
import 'checker.dart'
    show
        chaptersArrived,
        chaptersExpected,
        chaptersFailed,
        chaptersLoading,
        checkNovel,
        downloadAllowed,
        downloadChapters;
import 'db.dart';
import 'models.dart' show FetchException, ParseException;
import 'sources.dart'
    show isLocalBook, readsPages, sourceOrigin, sourceRegistry;
import 'gaps.dart';
import 'glossary_page.dart';
import 'l10n.dart';
import 'library_page.dart' show blurredCover, coverImage;
import 'main.dart' show db;
import 'migrate_page.dart';
import 'permission_sheet.dart';
import 'reader_page.dart';
import 'settings_pages.dart' show addShelfKey, chaptersDescKey;
import 'settings_widgets.dart' show SegBar, pickOption, shokoDanger;
import 'shell.dart' show libraryChanged, pageRoutes;
import 'shelves.dart';
import 'theme.dart';
import 'translator.dart' show autoTranslator;
import 'verify_page.dart' show openInBrowser, verifySite;

/// Novel details (screen 06): cover, continue, gaps right in the list.
/// Puts novel [id] in the library, in the category from the "When adding a
/// novel" setting (fixed, or asking each time).
///
/// If the library already has a novel with the same title (from another
/// source), warns and asks first. Returns false if the user backed out.
Future<bool> addToLibrary(BuildContext context, int id) async {
  final twin = await db.duplicateOf(id);
  if (twin != null) {
    if (!context.mounted) return false;
    final from =
        sourceRegistry.byId(twin.source)?.name ?? t('a removed source');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(t('Already in the library')),
        content: Text(
          t(
            '“{title}” is already in your library, from {source}. '
            'Add this one too?',
            {'title': twin.title, 'source': from},
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(t('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(t('Add')),
          ),
        ],
      ),
    );
    if (ok != true) return false;
  }
  final shelves = await loadShelves(db);
  var shelf = await db.getSetting(addShelfKey) ?? readingShelf;
  if (shelf == 'ask' && context.mounted) {
    final i = await pickOption(
      context,
      t('Add to'),
      shelves.map(storedLabel).toList(),
      0,
    );
    if (i == null) return false; // dismissed: nothing is added
    shelf = shelves[i];
  }
  // Older versions left a renamed or deleted category named here, and the
  // novel would show on no tab.
  if (!shelves.contains(shelf)) shelf = readingShelf;
  await db.addToLibrary(id);
  if (shelf != readingShelf) await db.setShelf([id], shelf);
  libraryChanged.value++;
  return true;
}

/// "today", "yesterday" or "22 Nov": when the chapter arrived.
String shortDay(DateTime at) {
  final now = DateTime.now();
  final days = DateTime(
    now.year,
    now.month,
    now.day,
  ).difference(DateTime(at.year, at.month, at.day)).inDays;
  if (days == 0) return t('today');
  if (days == 1) return t('yesterday');
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${at.day} ${t(months[at.month - 1])}';
}

class NovelPage extends StatefulWidget {
  final int novelId;
  const NovelPage({super.key, required this.novelId});

  @override
  State<NovelPage> createState() => _NovelPageState();
}

class _NovelPageState extends State<NovelPage> with RouteAware {
  bool _more = false; // synopsis expanded
  NovelRow? _novel;
  ChapterRow? _current; // the chapter at the reading point
  bool _downloading = false;
  bool _removed = false; // taken out of the library on this page
  final _scroll = ScrollController();

  /// List filter: 0 all, 1 unread, 2 downloaded, 3 favorites. Remembered per
  /// novel until the app closes.
  static final _filters = <int, int>{};

  /// The list, read by pages: its filter and order are the page's own.
  late final _window = ChapterWindow(
    db,
    widget.novelId,
    filter: _filters[widget.novelId] ?? 0,
  )..addListener(_changed);
  int get _filter => _window.filter;
  bool get _desc => _window.desc;

  /// The last row built: where the screen is, for what a reload reads first.
  int _seen = 0;
  List<int> get _onScreen => [_seen - 50, _seen];

  /// Gaps in the numbering, each with the position (in reading order) of the
  /// chapter after it, and the chapter count they were found for.
  List<(Gap, int)> _gaps = const [];
  int? _gapsTotal;

  final _headerKey = GlobalKey();
  double _headerHeight = 0;

  /// Chapters checked in the selection (by number) and the last one tapped,
  /// which is where a range selection starts from.
  final _picked = <int, ChapterRow>{};
  int? _anchor;

  @override
  void initState() {
    super.initState();
    _load();
    chaptersArrived.addListener(_onArrived);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute) pageRoutes.subscribe(this, route);
  }

  /// Back from the reader (after however many chapters) or any other page:
  /// what was read there shows in the list.
  @override
  void didPopNext() => _load();

  @override
  void dispose() {
    pageRoutes.unsubscribe(this);
    chaptersArrived.removeListener(_onArrived);
    _window.dispose();
    _scroll.dispose();
    if (_removed) _dropRemoved().ignore();
    super.dispose();
  }

  /// A piece of a chapter list was stored: counts and the rows on screen are
  /// read again, which is cheap now that the list is read by pages.
  void _onArrived() {
    if (chaptersArrived.value.$1 == widget.novelId) _load();
  }

  /// Reads the novel, the count and the rows on screen. The gaps are found
  /// again only when the number of chapters changed, and not while the list
  /// is still arriving: that reads every title.
  Future<void> _load() async {
    final id = widget.novelId;
    final novel = await db.novel(id);
    final detect = await db.getSetting(detectGapsKey) == '1';
    final desc = await db.getSetting(chaptersDescKey) != '0';
    final current = novel == null
        ? null
        : (await db.chaptersBetween(
            id,
            novel.pointerOrd,
            novel.pointerOrd + 1,
          )).firstOrNull;
    var gaps = _gaps, total = _gapsTotal;
    if (!detect || novel == null) {
      (gaps, total) = (const [], null);
    } else if (total != novel.total && !chaptersLoading.value.contains(id)) {
      final titles = await db.chapterTitles(id, from: 0, limit: null);
      gaps = await placedGapsApart(titles);
      total = titles.length;
    }
    _window.desc = desc;
    await _window.reload(around: _onScreen);
    if (!mounted) return;
    setState(() {
      _novel = novel;
      _current = current;
      _gaps = gaps;
      _gapsTotal = total;
    });
  }

  /// Gap rows by list position: only in the whole list, and only while the
  /// gaps found are for the list as it is.
  Map<int, Gap> _gapRows() => _filter == 0 && _gapsTotal == _window.count
      ? gapRows(_gaps, _window.count, desc: _desc)
      : const {};

  /// Pull to refresh: checks this novel's source for new chapters.
  Future<void> _refresh({bool retried = false}) async {
    final novel = _novel;
    if (novel == null || isLocalBook(novel.source)) return;
    try {
      final n = await checkNovel(db, novel);
      await _load();
      if (n > 0) libraryChanged.value++;
      _say(
        n == 0
            ? t('No new chapters')
            : n == 1
            ? t('1 new chapter')
            : t('{n} new chapters', {'n': n}),
      );
    } on Exception catch (e) {
      if (!mounted) return;
      if (e is FetchException && e.blocked && !retried) {
        if (await verifySite(context, origin: sourceOrigin(novel.source))) {
          return _refresh(retried: true);
        }
      }
      final name = sourceRegistry.byId(novel.source)?.name ?? t('The source');
      _say(t('{name} did not respond', {'name': name}));
    }
  }

  // The list reloads in [didPopNext] when the reader closes.
  void _read(int ord) => Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) => ReaderPage(novelId: widget.novelId, ord: ord),
    ),
  );

  /// Downloads the next chapters from the reading point: asks how many.
  Future<void> _download() async {
    final novel = _novel;
    if (novel == null || _downloading) return;
    if (sourceRegistry.byId(novel.source) == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(t('Novel without a source: nowhere to download from')),
        ),
      );
      return;
    }
    const sizes = [5, 20, 50, 0]; // 0 = everything ahead
    final choice = await pickOption(context, t('Download'), [
      for (final n in sizes)
        n == 0 ? t('All unread') : t('Next {n} chapters', {'n': n}),
    ], 1);
    if (choice == null || !mounted) return;
    setState(() => _downloading = true);
    final allowed = await downloadAllowed(db);
    final n = await downloadChapters(
      db,
      novel.id,
      afterOrd: novel.pointerOrd,
      limit: sizes[choice] == 0 ? novel.total : sizes[choice],
      translate: await autoTranslator(db, novelId: novel.id),
    );
    await _load();
    if (!mounted) return;
    setState(() => _downloading = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            if (allowed && n > 0) ...[
              Icon(
                Symbols.download_done_rounded,
                fill: 1,
                size: 20,
                color: shokoSuccess,
              ),
              SizedBox(width: 10),
            ],
            Expanded(
              child: Text(
                !allowed
                    ? t('No Wi-Fi: the "Download only on Wi-Fi" setting is on')
                    : n == 0
                    ? t('No chapters downloaded')
                    : '${novel.title} · ${n == 1 ? t('1 chapter downloaded') : t('{n} chapters downloaded', {'n': n})}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The preview becomes a library novel, in the "When adding a novel" category.
  Future<void> _addToLibrary() async {
    final novel = _novel;
    if (novel == null || novel.inLibrary) return;
    if (!await addToLibrary(context, novel.id)) return;
    await _load();
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(t('Added to the library'))));
    await maybeAskNotifications(context);
  }

  Future<void> _remove() async {
    final novel = _novel;
    if (novel == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(t('Remove {title}?', {'title': novel.title})),
        content: Text(
          t(
            'The progress and the downloaded chapters of this novel will be deleted.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(t('Cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(t('Remove')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    // An imported book has no source to read it from again: nothing to show.
    if (isLocalBook(novel.source)) {
      await db.deleteNovel(novel.id);
      libraryChanged.value++;
      if (mounted) Navigator.pop(context);
      return;
    }
    await db.removeFromLibrary(novel.id);
    _removed = true;
    libraryChanged.value++;
    if (!mounted) return _dropRemoved();
    await _load();
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(t('Removed from the library'))));
  }

  /// Page closed on a novel removed in it and not added back: it goes for
  /// good, as a preview opened from search does.
  Future<void> _dropRemoved() async {
    final novel = await db.novel(widget.novelId);
    if (novel == null || novel.inLibrary) return;
    await db.deleteNovel(novel.id);
    libraryChanged.value++;
  }

  bool _shown(NovelRow novel, ChapterRow c) => switch (_filter) {
    1 => !novel.isRead(c),
    2 => c.downloaded,
    3 => c.bookmarked,
    _ => true,
  };

  /// Long press: checks the chapter; with selection open, checks from the last
  /// one tapped to this one (a whole range at once, read from the database:
  /// most of it is off screen).
  Future<void> _pick(ChapterRow c, {bool range = false}) async {
    final from = _anchor, novel = _novel!;
    if (range && from != null && from != c.ord) {
      final lo = from < c.ord ? from : c.ord, hi = from < c.ord ? c.ord : from;
      final rows = await db.chaptersBetween(widget.novelId, lo, hi + 1);
      if (!mounted) return;
      setState(() {
        _picked.addAll({
          for (final r in rows)
            if (_shown(novel, r)) r.ord: r,
        });
        _anchor = c.ord;
      });
      return;
    }
    setState(() {
      if (_picked.remove(c.ord) == null) _picked[c.ord] = c;
      _anchor = _picked.isEmpty ? null : c.ord;
    });
  }

  void _clearPicked() => setState(() {
    _picked.clear();
    _anchor = null;
  });

  void _say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  /// "Read to here": the reading point moves to the checked chapter; earlier
  /// ones count as read, later ones go back to unread.
  Future<void> _readUpTo() async {
    await db.setPointer(widget.novelId, _picked.keys.single);
    _clearPicked();
    await _load();
  }

  /// Are all the checked chapters read? Then the action marks them unread.
  bool _pickedRead(NovelRow novel) => _picked.values.every(novel.isRead);

  Future<void> _markPicked() async {
    final novel = _novel;
    if (novel == null) return;
    await db.markChapters(
      widget.novelId,
      _picked.keys.toList(),
      read: !_pickedRead(novel),
    );
    _clearPicked();
    await _load();
  }

  Future<void> _bookmarkPicked() async {
    final ords = _picked.keys.toList();
    // All favorites already = the tap removes; otherwise, favorites the rest.
    final all = _picked.values.every((c) => c.bookmarked);
    await db.setBookmarked(widget.novelId, ords, !all);
    _clearPicked();
    await _load();
  }

  Future<void> _downloadPicked() async {
    final novel = _novel;
    if (novel == null || _downloading) return;
    if (sourceRegistry.byId(novel.source) == null) {
      return _say(t('Novel without a source: nowhere to download from'));
    }
    final ords = _picked.keys.toSet();
    _clearPicked();
    setState(() => _downloading = true);
    final allowed = await downloadAllowed(db);
    final n = await downloadChapters(
      db,
      novel.id,
      afterOrd: 0,
      ords: ords,
      translate: await autoTranslator(db, novelId: novel.id),
    );
    await _load();
    if (!mounted) return;
    setState(() => _downloading = false);
    _say(
      !allowed
          ? t('Downloads only on Wi-Fi (setting in Profile → Downloads)')
          : n == 1
          ? t('1 chapter downloaded')
          : t('{n} chapters downloaded', {'n': n}),
    );
  }

  Future<void> _deletePicked() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(t('Delete the downloads of the chosen chapters?')),
        content: Text(
          t('They can be downloaded again while the source has them.'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(t('Cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(t('Delete')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final n = await db.clearContentOf(widget.novelId, _picked.keys.toList());
    _clearPicked();
    await _load();
    _say(
      n == 0
          ? t('None of the chosen ones was downloaded')
          : n == 1
          ? t('1 download deleted')
          : t('{n} downloads deleted', {'n': n}),
    );
  }

  /// Scrolls the list to chapter [ord], or to the next one showing.
  Future<void> _jumpTo(int ord) async {
    var best = await db.chapterPosition(
      widget.novelId,
      ord,
      filter: _filter,
      desc: _desc,
    );
    final count = _window.count;
    if (!mounted || count == 0 || !_scroll.hasClients) return;
    best = best.clamp(0, count - 1);
    final gaps = _gapRows();
    for (final at in gaps.keys.toList()..sort()) {
      if (at <= best) best++;
    }
    final pos = _scroll.position;
    // Every row has the same height (the list's prototype), so the total
    // length gives it: header + rows + the 40 of space at the end.
    final row =
        (pos.maxScrollExtent + pos.viewportDimension - _headerHeight - 40) /
        (count + gaps.length);
    _scroll.jumpTo(
      (_headerHeight + best * row - pos.viewportDimension * .3).clamp(
        0.0,
        pos.maxScrollExtent,
      ),
    );
  }

  /// Asks for a chapter number (starts on the one you are reading) and scrolls
  /// the list to it.
  Future<void> _askJump() async {
    final at = _novel?.pointerOrd ?? 0;
    final text = TextEditingController(text: at > 0 ? '$at' : '');
    text.selection = TextSelection(
      baseOffset: 0,
      extentOffset: text.text.length,
    );
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(t('Go to chapter')),
        content: TextField(
          controller: text,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: t('Chapter number')),
          onSubmitted: (_) => Navigator.pop(ctx, true),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(t('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(t('Go')),
          ),
        ],
      ),
    );
    final ord = int.tryParse(text.text.trim());
    if (ok == true && ord != null) _jumpTo(ord);
  }

  /// Opens the system share sheet with the novel's link; where there is none
  /// (tests), copies it.
  Future<void> _share(String link) async {
    try {
      await const MethodChannel('shoko/window').invokeMethod('share', link);
    } on Exception {
      await Clipboard.setData(ClipboardData(text: link));
      _say(t('Link copied'));
    }
  }

  Widget _pickAction(
    IconData icon,
    String label,
    VoidCallback? onTap, {
    Color? color,
  }) => Expanded(
    child: Opacity(
      opacity: onTap == null ? .35 : 1,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          // A gap between the labels: in English two of them met.
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: color ?? palette.fg),
              const SizedBox(height: 3),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: color ?? palette.fg,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  /// Selection action bar, in the same design as the library's (screen 24).
  Widget _pickBar() => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      child: Container(
        padding: const EdgeInsets.fromLTRB(6, 6, 6, 8),
        decoration: BoxDecoration(
          color: palette.pill.withValues(alpha: .96),
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: palette.ink(.09)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                IconButton(
                  icon: const Icon(Symbols.close_rounded, size: 20),
                  tooltip: t('Leave selection'),
                  onPressed: _clearPicked,
                ),
                Expanded(
                  child: Text(
                    _picked.length == 1
                        ? t('Ch. {n} · hold another to select the range', {
                            'n': chapterNo(
                              _picked.keys.single,
                              _picked.values.single.title,
                            ),
                          })
                        : t('{n} chapters', {'n': _picked.length}),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: shokoSoft),
                  ),
                ),
              ],
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _pickAction(
                  Symbols.done_all_rounded,
                  t('Read to here'),
                  _picked.length == 1 ? _readUpTo : null,
                ),
                _pickedRead(_novel!)
                    ? _pickAction(
                        Symbols.remove_done_rounded,
                        t('Mark unread'),
                        _markPicked,
                      )
                    : _pickAction(
                        Symbols.check_rounded,
                        t('Mark read'),
                        _markPicked,
                      ),
                if (!isLocalBook(_novel!.source))
                  _pickAction(
                    Symbols.download_rounded,
                    t('Download'),
                    _downloading ? null : _downloadPicked,
                  ),
                _pickAction(
                  Symbols.star_rounded,
                  t('Favorite'),
                  _bookmarkPicked,
                  color: accentText,
                ),
                if (!isLocalBook(_novel!.source))
                  _pickAction(
                    Symbols.delete_rounded,
                    t('Delete'),
                    _deletePicked,
                    color: shokoDanger,
                  ),
              ],
            ),
          ],
        ),
      ),
    ),
  );

  static String _range(Gap g) => g.count == 1
      ? t('Ch. {n}', {'n': g.from})
      : t('Chs. {from}–{to}', {'from': g.from, 'to': g.to});

  Widget _round(IconData icon, String tooltip, VoidCallback onTap) => Tooltip(
    message: tooltip,
    child: Material(
      color: Color(0x80141210),
      shape: CircleBorder(),
      child: InkWell(
        customBorder: CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: 42,
          height: 42,
          child: Icon(icon, color: Color(0xFFF2EDE4)),
        ),
      ),
    ),
  );

  Widget _stat(String value, String label) => Expanded(
    child: Column(
      children: [
        Text(
          value,
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        SizedBox(height: 2),
        Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    ),
  );

  Widget _header(NovelRow novel) {
    final scheme = Theme.of(context).colorScheme;
    final current = _current;
    final missing = _gaps.fold<int>(0, (a, g) => a + g.$1.count);
    // While the list is still arriving, the number the source announced.
    final expected = chaptersExpected[novel.id] ?? 0;
    final total = expected > novel.total ? expected : novel.total;
    // No source = the novel's source was removed: no checking or downloading.
    final source = sourceRegistry.byId(novel.source);
    // The novel's address, as its source gave it.
    final link = novel.url;
    final divider = BorderSide(color: shokoLine);
    return Stack(
      children: [
        // Background: the cover itself, blurred, darkening to the screen color.
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: 340,
          // Clipped: the blur spills past its box, and showed as a lighter
          // band under the numbers.
          child: ClipRect(
            child: Stack(
              fit: StackFit.expand,
              children: [
                blurredCover(novel.coverUrl, novel.cover, novel.source),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      // Ends in the screen's own colour, or a band shows where
                      // the blurred cover stops.
                      colors: [
                        Color(0x4D141210),
                        Theme.of(context).scaffoldBackgroundColor,
                      ],
                      stops: [0, .94],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(14, 6, 14, 0),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _round(
                      Symbols.arrow_back_rounded,
                      t('Back'),
                      () => Navigator.pop(context),
                    ),
                    Row(
                      spacing: 8,
                      children: [
                        if (novel.inLibrary && !readsPages(novel.source))
                          _round(
                            Symbols.translate_rounded,
                            t('Translation glossary'),
                            () => Navigator.push(
                              context,
                              MaterialPageRoute<void>(
                                builder: (_) =>
                                    GlossaryPage(db: db, novel: novel),
                              ),
                            ),
                          ),
                        if (link.isNotEmpty)
                          _round(
                            Symbols.share_rounded,
                            t('Share the novel link'),
                            () => _share(link),
                          ),
                        if (link.isNotEmpty)
                          _round(
                            Symbols.open_in_new_rounded,
                            t('Open in browser'),
                            () => openInBrowser(context, link),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(22, 26, 22, 0),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Container(
                      width: 118,
                      height: 174,
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: palette.ink(.1)),
                        boxShadow: [
                          BoxShadow(
                            color: Color(0xBF000000),
                            blurRadius: 40,
                            offset: Offset(0, 18),
                            spreadRadius: -12,
                          ),
                        ],
                      ),
                      child: coverImage(
                        novel.coverUrl,
                        novel.cover,
                        novel.source,
                      ),
                    ),
                    SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${readsPages(novel.source) ? 'MANGA' : 'NOVEL'}${switch (novel.status.toLowerCase()) {
                              'ongoing' => ' · ${t('ONGOING')}',
                              'completed' => ' · ${t('COMPLETED')}',
                              _ => '',
                            }}',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.05,
                              color: shokoSoft,
                            ),
                          ),
                          SizedBox(height: 7),
                          Text(
                            novel.title,
                            style: GoogleFonts.instrumentSerif(
                              fontSize: 33,
                              height: .98,
                            ),
                          ),
                          if (novel.author.isNotEmpty) ...[
                            SizedBox(height: 7),
                            Text(
                              novel.author,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                margin: EdgeInsets.fromLTRB(22, 20, 22, 0),
                padding: EdgeInsets.symmetric(vertical: 12),
                decoration: BoxDecoration(
                  border: Border(top: divider, bottom: divider),
                ),
                child: Row(
                  children: [
                    _stat('$total', t('chapters')),
                    Container(width: 1, height: 34, color: shokoLine),
                    _stat('${novel.unread + total - novel.total}', t('unread')),
                    Container(width: 1, height: 34, color: shokoLine),
                    _stat('${novel.downloaded}', t('downloaded')),
                  ],
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(22, 18, 22, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          minimumSize: Size(0, 54),
                          textStyle: uiText(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        icon: Icon(
                          Symbols.play_arrow_rounded,
                          fill: 1,
                          size: 24,
                        ),
                        label: Text(
                          current == null
                              ? t('Start')
                              : t('Continue · ch. {n}', {
                                  'n': chapterNo(current.ord, current.title),
                                }),
                          overflow: TextOverflow.ellipsis,
                        ),
                        onPressed: novel.total == 0
                            ? null
                            : () => _read(current?.ord ?? 1),
                      ),
                    ),
                    SizedBox(width: 10),
                    // Bookmark (screen 06): filled = it's in the library.
                    Tooltip(
                      message: novel.inLibrary
                          ? t('Remove from the library')
                          : t('Add to the library'),
                      child: Press(
                        child: Material(
                          color: scheme.surfaceContainer,
                          shape: CircleBorder(),
                          child: InkWell(
                            customBorder: CircleBorder(),
                            onTap: novel.inLibrary ? _remove : _addToLibrary,
                            child: SizedBox(
                              width: 54,
                              height: 54,
                              child: Icon(
                                Symbols.bookmark_rounded,
                                fill: novel.inLibrary ? 1 : 0,
                                color: novel.inLibrary
                                    ? accent
                                    : scheme.onSurface,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (!isLocalBook(novel.source)) ...[
                      SizedBox(width: 10),
                      Tooltip(
                        message: t('Download chapters'),
                        child: Material(
                          color: scheme.surfaceContainer,
                          shape: CircleBorder(),
                          child: InkWell(
                            customBorder: CircleBorder(),
                            onTap: _download,
                            child: SizedBox(
                              width: 54,
                              height: 54,
                              child: _downloading
                                  ? Padding(
                                      padding: EdgeInsets.all(17),
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : Icon(Symbols.download_rounded),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              // Synopsis: three lines, with "Read more" to open the rest.
              if (novel.synopsis.isNotEmpty)
                Padding(
                  padding: EdgeInsets.fromLTRB(22, 16, 22, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        novel.synopsis,
                        maxLines: _more ? null : 3,
                        overflow: _more ? null : TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14.5,
                          height: 1.55,
                          color: shokoSoft,
                        ),
                      ),
                      Press(
                        child: InkWell(
                          onTap: () => setState(() => _more = !_more),
                          child: Padding(
                            padding: EdgeInsets.only(top: 6, bottom: 2),
                            child: Text(
                              _more ? t('Read less') : t('Read more'),
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: accentText,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              Container(
                margin: EdgeInsets.fromLTRB(22, 18, 22, 0),
                padding: EdgeInsets.fromLTRB(14, 10, 12, 10),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainer,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  crossAxisAlignment: source == null
                      ? CrossAxisAlignment.start
                      : CrossAxisAlignment.center,
                  children: [
                    Icon(
                      isLocalBook(novel.source)
                          ? Symbols.folder_rounded
                          : source == null
                          ? Symbols.link_off_rounded
                          : Symbols.public_rounded,
                      color: source == null
                          ? accentText
                          : scheme.onSurfaceVariant,
                    ),
                    SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            t('Source'),
                            style: TextStyle(
                              fontSize: 12,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          Text(
                            isLocalBook(novel.source)
                                ? t('Imported file')
                                : source?.name ?? t('No source'),
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (source == null && !isLocalBook(novel.source))
                            Padding(
                              padding: EdgeInsets.only(top: 4, right: 4),
                              child: Text(
                                t(
                                  'The source of this novel is not installed, or Shoko switched it off because it froze the app. What was downloaded still opens; updates and downloads come back with the source, in Profile → Sources.',
                                ),
                                style: TextStyle(
                                  fontSize: 12.5,
                                  height: 1.45,
                                  color: shokoSoft,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (novel.inLibrary && !isLocalBook(novel.source))
                      IconButton(
                        icon: Icon(Symbols.swap_horiz_rounded),
                        tooltip: t('Switch source'),
                        onPressed: () async {
                          await Navigator.push(
                            context,
                            MaterialPageRoute<void>(
                              builder: (_) => MigratePage(novelId: novel.id),
                            ),
                          );
                          await _load();
                        },
                      ),
                  ],
                ),
              ),
              if (missing > 0)
                Container(
                  margin: EdgeInsets.fromLTRB(16, 18, 16, 0),
                  padding: EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: .12),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    children: [
                      Icon(Symbols.report_rounded, color: accentText),
                      SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              missing == 1
                                  ? t('1 chapter missing')
                                  : t('{n} chapters missing', {'n': missing}),
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              '${_gaps.take(3).map((g) => _range(g.$1)).join(', ')}'
                              '${_gaps.length > 3 ? '…' : ''} · ${t('detected when updating')}',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: shokoSoft,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              Padding(
                padding: EdgeInsets.fromLTRB(22, 24, 12, 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    // The total is in the numbers above; with a filter on,
                    // how many it keeps.
                    Text(
                      _filter == 0
                          ? t('Chapters')
                          : _window.count == 1
                          ? t('1 chapter')
                          : t('{n} chapters', {'n': _window.count}),
                      style: sectionTitle(),
                    ),
                    Spacer(),
                    IconButton(
                      icon: Icon(Symbols.manage_search_rounded, size: 20),
                      color: shokoSoft,
                      tooltip: t('Go to chapter'),
                      onPressed: _askJump,
                    ),
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        foregroundColor: shokoSoft,
                        textStyle: uiText(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      iconAlignment: IconAlignment.end,
                      icon: Icon(
                        _desc
                            ? Symbols.arrow_downward_rounded
                            : Symbols.arrow_upward_rounded,
                        size: 16,
                      ),
                      label: Text(_desc ? t('Newest') : t('Oldest')),
                      onPressed: () {
                        _window.desc = !_desc;
                        db.setSetting(chaptersDescKey, _desc ? '1' : '0');
                        _window.reload(around: _onScreen);
                      },
                    ),
                  ],
                ),
              ),
              if (_filter == 0 && novel.lockedChapters.isNotEmpty)
                Padding(
                  padding: EdgeInsets.fromLTRB(22, 0, 22, 12),
                  child: Row(
                    children: [
                      Icon(
                        Symbols.lock_rounded,
                        size: 18,
                        color: scheme.onSurfaceVariant,
                      ),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          t('{chapters} · Not yet available for free', {
                            'chapters': novel.lockedChapters.values
                                .map((title) {
                                  final number = chapterNumber(title);
                                  return number == null
                                      ? title
                                      : t('Chapter {n}', {'n': number});
                                })
                                .join(', '),
                          }),
                          style: TextStyle(color: scheme.onSurfaceVariant),
                        ),
                      ),
                    ],
                  ),
                ),
              // The chapter list of a novel just opened arrives in pieces.
              if (novel.latestUrl.isEmpty && source != null)
                Padding(
                  padding: EdgeInsets.fromLTRB(22, 0, 22, 10),
                  child: Row(
                    children: [
                      if (chaptersLoading.value.contains(novel.id)) ...[
                        SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        SizedBox(width: 10),
                      ],
                      Expanded(
                        child: Text(
                          chaptersLoading.value.contains(novel.id)
                              ? t('Updating the chapter list…')
                              : '${t('The chapter list is incomplete. Pull down to load the rest.')}'
                                    '${chaptersFailed[novel.id] == null ? '' : '\n${chaptersFailed[novel.id]}'}',
                          style: TextStyle(fontSize: 12.5, color: shokoSoft),
                        ),
                      ),
                    ],
                  ),
                ),
              Padding(
                padding: EdgeInsets.fromLTRB(22, 0, 22, 8),
                child: SegBar(
                  [t('All'), t('Unread'), t('Downloaded'), t('Favorites')],
                  _filter,
                  (i) {
                    _window.filter = _filters[widget.novelId] = i;
                    _window.reload(around: _onScreen);
                  },
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _gapRow(Gap g) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      // Shorter than a chapter row: the list gives every row that height.
      padding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: CustomPaint(
        painter: DashedBorder(scheme.primary.withValues(alpha: .5)),
        child: Padding(
          padding: EdgeInsets.fromLTRB(14, 6, 10, 6),
          child: Row(
            children: [
              Icon(Symbols.report_rounded, size: 20, color: accentText),
              SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t('{range} missing', {'range': _range(g)}),
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: accentText,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      t('No source has it yet'),
                      style: TextStyle(
                        fontSize: 12.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _chapterRow(NovelRow novel, ChapterRow c) {
    final scheme = Theme.of(context).colorScheme;
    // Older versions of a source may have included a locked chapter.
    final locked = !c.downloaded && novel.lockedChapters.containsKey(c.url);
    final done = novel.progressOf(c);
    final read = done >= 1;
    final picked = _picked.containsKey(c.ord);
    return InkWell(
      onTap: locked ? null : () => _picked.isEmpty ? _read(c.ord) : _pick(c),
      onLongPress: locked ? null : () => _pick(c, range: _picked.isNotEmpty),
      child: Container(
        padding: EdgeInsets.fromLTRB(22, 6, 16, 6),
        decoration: BoxDecoration(
          color: picked ? accent.withValues(alpha: .13) : null,
          border: Border(bottom: BorderSide(color: palette.ink(.06))),
        ),
        // One line: the source's own title (it carries the chapter's real
        // number), its marks, then the date.
        child: Row(
          children: [
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      c.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        // Unread = full color and bold; read = dimmed.
                        fontWeight: FontWeight.w600,
                        color: read ? shokoDim : scheme.onSurface,
                      ),
                    ),
                  ),
                  if (locked) ...[
                    SizedBox(width: 6),
                    Icon(
                      Symbols.lock_rounded,
                      size: 16,
                      semanticLabel: t(
                        'This chapter is not yet available for free.',
                      ),
                    ),
                  ],
                  if (c.bookmarked) ...[
                    SizedBox(width: 6),
                    Icon(
                      Symbols.star_rounded,
                      fill: 1,
                      size: 16,
                      color: accentText,
                      semanticLabel: t('Favorite chapter'),
                    ),
                  ],
                  // Stopped halfway: how far.
                  if (done > 0 && !read) ...[
                    SizedBox(width: 8),
                    Text(
                      '${(done * 100).round().clamp(1, 99)}%',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: accentText,
                      ),
                    ),
                  ],
                  // NEW: arrived in a check and hasn't been opened yet.
                  if (c.addedAt != null && done == 0) ...[
                    SizedBox(width: 8),
                    Container(
                      padding: EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: .14),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        t('NEW'),
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          letterSpacing: .8,
                          color: accentText,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            // Release date, when the source gives it; otherwise, the date the
            // chapter arrived in the app.
            if ((c.publishedAt ?? c.addedAt) case final date?) ...[
              SizedBox(width: 10),
              Text(
                shortDay(date),
                maxLines: 1,
                style: TextStyle(
                  fontSize: 12.5,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
            SizedBox(
              width: 44,
              height: 44,
              child: read
                  ? Icon(
                      Symbols.check_rounded,
                      color: shokoFaint,
                      semanticLabel: t('Read'),
                    )
                  : c.downloaded
                  ? Icon(
                      Symbols.download_done_rounded,
                      color: accentText,
                      semanticLabel: t('Available offline'),
                    )
                  : Icon(
                      Symbols.download_rounded,
                      color: scheme.onSurfaceVariant,
                      semanticLabel: t('Not downloaded'),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  /// Gives the list its row height.
  static final _sample = ChapterRow.fromMap({
    'id': 0,
    'novel_id': 0,
    'ord': 1,
    'title': '',
    'url': '',
  });

  @override
  Widget build(BuildContext context) {
    final novel = _novel;
    if (novel == null) return Scaffold(body: SizedBox.shrink());
    // With a filter, the list already has holes on purpose: gaps don't apply.
    final gaps = _gapRows();
    final rows = _window.count + gaps.length;
    // The header's height, kept for [_jumpTo] when it has scrolled away.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final h = _headerKey.currentContext?.size?.height;
      if (h != null) _headerHeight = h;
    });
    return PopScope(
      // Back with selection open only closes the selection.
      canPop: _picked.isEmpty,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _clearPicked();
      },
      child: Scaffold(
        bottomNavigationBar: _picked.isEmpty ? null : _pickBar(),
        // Visible, draggable scrollbar: with hundreds of chapters, scrolling by
        // finger doesn't cut it.
        body: Stack(
          children: [
            BackToTop(
              child: RefreshIndicator(
                onRefresh: _refresh,
                child: RawScrollbar(
                  controller: _scroll,
                  interactive: true,
                  thumbVisibility: true,
                  thickness: 6,
                  minThumbLength: 64,
                  crossAxisMargin: 3,
                  mainAxisMargin: 8,
                  radius: Radius.circular(3),
                  thumbColor: palette.ink(.38),
                  child: CustomScrollView(
                    controller: _scroll,
                    // Pullable even when the list is shorter than the screen.
                    physics: AlwaysScrollableScrollPhysics(),
                    slivers: [
                      SliverToBoxAdapter(
                        child: KeyedSubtree(
                          key: _headerKey,
                          child: _header(novel),
                        ),
                      ),
                      if (rows == 0 && novel.total > 0)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(40, 36, 40, 0),
                            child: Text(
                              t('No chapters in this filter.'),
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 14, color: shokoSoft),
                            ),
                          ),
                        )
                      else if (rows > 0)
                        // Rows are built only as they come on screen (a novel can
                        // have thousands), all with the height of a chapter row;
                        // a row whose page is still being read stays blank.
                        SliverPrototypeExtentList.builder(
                          prototypeItem: _chapterRow(novel, _sample),
                          itemCount: rows,
                          itemBuilder: (_, i) {
                            _seen = i;
                            final gap = gaps[i];
                            if (gap != null) return _gapRow(gap);
                            final c = _window.at(
                              i - gaps.keys.where((at) => at < i).length,
                            );
                            return c == null
                                ? SizedBox.shrink()
                                : _chapterRow(novel, c);
                          },
                        ),
                      SliverToBoxAdapter(child: SizedBox(height: 40)),
                    ],
                  ),
                ),
              ),
            ),
            // Behind the status bar: the list no longer runs under the clock.
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: MediaQuery.paddingOf(context).top + 28,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Theme.of(
                          context,
                        ).scaffoldBackgroundColor.withValues(alpha: .92),
                        Theme.of(
                          context,
                        ).scaffoldBackgroundColor.withValues(alpha: 0),
                      ],
                      stops: const [.45, 1],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A novel being opened from a search result. The page's skeleton shows at
/// once, with the cover and the title the result already has, while [load]
/// fetches the novel; when it is done this becomes the [NovelPage] itself, in
/// the same screen.
class NovelOpening extends StatefulWidget {
  final String title, coverUrl, source;

  /// Fetches and stores the novel; gives its id in the database.
  final Future<int> Function() load;
  const NovelOpening({
    super.key,
    required this.title,
    required this.coverUrl,
    required this.source,
    required this.load,
  });

  @override
  State<NovelOpening> createState() => _NovelOpeningState();
}

class _NovelOpeningState extends State<NovelOpening>
    with SingleTickerProviderStateMixin {
  int? _id;
  String? _error; // why it failed; null while loading

  // The bars pulse like the app's other skeletons; still with reduced motion.
  late final _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );
  late final _fade = Tween(begin: .45, end: 1.0).animate(_pulse);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _pulse.stop();
    } else if (!_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  Future<void> _load({bool retried = false}) async {
    if (_error != null) setState(() => _error = null);
    try {
      final id = await widget.load();
      if (mounted) setState(() => _id = id);
    } on Exception catch (e) {
      if (!mounted) return;
      if (e is FetchException &&
          e.blocked &&
          !retried &&
          await verifySite(context, origin: sourceOrigin(widget.source))) {
        return _load(retried: true);
      }
      if (!mounted) return;
      setState(
        () => _error = switch (e) {
          FetchException(:final message) => message,
          ParseException(:final message) => message,
          _ => '$e',
        },
      );
    }
  }

  /// A bar standing in for a text of the page that hasn't come yet: [height]
  /// is the text's line, the bar inside it is thinner.
  Widget _bar(
    double width,
    double height, {
    double thick = 11,
    Alignment at = Alignment.centerLeft,
  }) => SizedBox(
    height: height,
    child: Align(
      alignment: at,
      child: FadeTransition(
        opacity: _fade,
        child: Container(
          width: width,
          height: thick,
          decoration: BoxDecoration(
            color: palette.ink(.1),
            borderRadius: BorderRadius.circular(thick / 2),
          ),
        ),
      ),
    ),
  );

  /// One of the round buttons over the cover, as on the page.
  Widget _round([IconData? icon, VoidCallback? onTap]) => Material(
    color: const Color(0x80141210),
    shape: const CircleBorder(),
    child: InkWell(
      customBorder: const CircleBorder(),
      onTap: onTap,
      child: SizedBox(
        width: 42,
        height: 42,
        child: icon == null ? null : Icon(icon, color: const Color(0xFFF2EDE4)),
      ),
    ),
  );

  // The page itself, piece by piece and with the same measures as
  // [_NovelPageState._header]: what the result already told is real (cover,
  // title, source), the rest is bars in the place of each text. When the novel
  // arrives nothing moves.
  @override
  Widget build(BuildContext context) {
    final id = _id;
    if (id != null) return NovelPage(novelId: id);
    final error = _error;
    final scheme = Theme.of(context).colorScheme;
    final divider = BorderSide(color: shokoLine);
    final cover = coverImage(widget.coverUrl, null, widget.source);

    Widget stat() => Expanded(
      child: Column(
        children: [
          _bar(34, 22, thick: 13, at: Alignment.center),
          const SizedBox(height: 2),
          _bar(58, 16, thick: 9, at: Alignment.center),
        ],
      ),
    );
    Widget circle() => Container(
      width: 54,
      height: 54,
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        shape: BoxShape.circle,
      ),
    );

    return Scaffold(
      body: SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        child: Stack(
          children: [
            // Background: the cover itself, blurred, darkening to the screen.
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: 340,
              child: ClipRect(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    blurredCover(widget.coverUrl, null, widget.source),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            const Color(0x4D141210),
                            Theme.of(context).scaffoldBackgroundColor,
                          ],
                          stops: const [0, .94],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Tooltip(
                          message: t('Back'),
                          child: _round(
                            Symbols.arrow_back_rounded,
                            () => Navigator.pop(context),
                          ),
                        ),
                        if (error == null)
                          Row(spacing: 8, children: [_round(), _round()]),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 26, 22, 0),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Container(
                          width: 118,
                          height: 174,
                          clipBehavior: Clip.antiAlias,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: palette.ink(.1)),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0xBF000000),
                                blurRadius: 40,
                                offset: Offset(0, 18),
                                spreadRadius: -12,
                              ),
                            ],
                          ),
                          child: cover,
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                readsPages(widget.source) ? 'MANGA' : 'NOVEL',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 1.05,
                                  color: shokoSoft,
                                ),
                              ),
                              const SizedBox(height: 7),
                              Text(
                                widget.title,
                                style: GoogleFonts.instrumentSerif(
                                  fontSize: 33,
                                  height: .98,
                                ),
                              ),
                              const SizedBox(height: 7),
                              // The author.
                              if (error == null) _bar(110, 19),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(26, 44, 26, 0),
                      child: Column(
                        children: [
                          Icon(
                            Symbols.cloud_alert_rounded,
                            size: 32,
                            color: accentText,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            '${t('Could not load.')}\n$error',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13.5,
                              height: 1.5,
                              color: shokoSoft,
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
                    )
                  else ...[
                    // Chapters, unread and downloaded.
                    Container(
                      margin: const EdgeInsets.fromLTRB(22, 20, 22, 0),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      decoration: BoxDecoration(
                        border: Border(top: divider, bottom: divider),
                      ),
                      child: Row(
                        children: [
                          stat(),
                          Container(width: 1, height: 34, color: shokoLine),
                          stat(),
                          Container(width: 1, height: 34, color: shokoLine),
                          stat(),
                        ],
                      ),
                    ),
                    // Start, bookmark and download.
                    Padding(
                      padding: const EdgeInsets.fromLTRB(22, 18, 22, 0),
                      child: Row(
                        children: [
                          Expanded(
                            child: FadeTransition(
                              opacity: _fade,
                              child: Container(
                                height: 54,
                                decoration: BoxDecoration(
                                  color: palette.ink(.1),
                                  borderRadius: BorderRadius.circular(27),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          circle(),
                          const SizedBox(width: 10),
                          circle(),
                        ],
                      ),
                    ),
                    // Synopsis: three lines and "Read more".
                    Padding(
                      padding: const EdgeInsets.fromLTRB(22, 16, 22, 0),
                      child: LayoutBuilder(
                        builder: (_, box) => Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final part in const [1.0, .96, .7])
                              _bar(box.maxWidth * part, 22.5),
                            _bar(64, 27),
                          ],
                        ),
                      ),
                    ),
                    // The source is known: it is where the result came from.
                    Container(
                      margin: const EdgeInsets.fromLTRB(22, 18, 22, 0),
                      padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainer,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Symbols.public_rounded,
                            color: scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 12),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                t('Source'),
                                style: TextStyle(
                                  fontSize: 12,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                              Text(
                                sourceRegistry.byId(widget.source)?.name ?? '',
                                style: const TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    // "N chapters", the filter bar and the first rows.
                    Padding(
                      padding: const EdgeInsets.fromLTRB(22, 24, 12, 6),
                      child: _bar(150, 48, thick: 20),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(22, 0, 22, 8),
                      child: FadeTransition(
                        opacity: _fade,
                        child: Container(
                          height: 34,
                          decoration: BoxDecoration(
                            color: palette.ink(.1),
                            borderRadius: BorderRadius.circular(17),
                          ),
                        ),
                      ),
                    ),
                    for (var i = 0; i < 5; i++)
                      Container(
                        padding: const EdgeInsets.fromLTRB(22, 12, 16, 12),
                        decoration: BoxDecoration(
                          border: Border(
                            bottom: BorderSide(color: palette.ink(.06)),
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _bar(64, 21, thick: 13),
                                  const SizedBox(height: 3),
                                  _bar(190, 18),
                                ],
                              ),
                            ),
                            SizedBox(
                              width: 44,
                              height: 44,
                              child: _bar(
                                20,
                                20,
                                thick: 20,
                                at: Alignment.center,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
