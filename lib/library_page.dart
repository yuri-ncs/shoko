import 'dart:io';
import 'dart:ui';
import 'dart:ui' as ui show Image;
import 'dart:typed_data';

import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'banner.dart';
import 'battery_prompt.dart';
import 'checker.dart';
import 'db.dart';
import 'l10n.dart';
import 'sources.dart';
import 'lock.dart' show confirmPin;
import 'main.dart' show db;
import 'novel_page.dart';
import 'shell.dart'
    show aboveIsland, islandBar, islandHidden, libraryChanged, shellTab;
import 'shelves.dart';
import 'settings_pages.dart';
import 'settings_widgets.dart';
import 'theme.dart';
import 'translator.dart' show autoTranslator;
import 'updates_page.dart';
import 'verify_page.dart';

const _sortReversedKey = 'lib_sort_reversed'; // '1' flips the "Sort by" order

/// Search result covers, in memory only. Library covers live in files
/// ([Db.saveCover]).
/// The newest 300 (each search result adds one); one that didn't come is
/// dropped, so it is asked again the next time it shows.
final _covers = <String, Future<Uint8List?>>{};

Future<Uint8List?> _cachedCover(String url, String source) {
  final hit = _covers.remove(url);
  if (hit != null) return _covers[url] = hit; // now the newest
  if (_covers.length >= 300) _covers.remove(_covers.keys.first);
  final load = _covers[url] = loadCover(url, source: source);
  load.then((b) {
    if (b == null && identical(_covers[url], load)) _covers.remove(url);
  });
  return load;
}

/// The cover comes via the novel's source (each source fetches its own site).
Future<Uint8List?> loadCover(String url, {required String source}) async {
  if (url.isEmpty) return null;
  try {
    return await sourceRegistry.byId(source)?.cover(url);
  } on Exception {
    return null;
  }
}

/// Decoded at the width it is shown, not at the size the site sent. The image
/// cache goes by [picture]'s key (a file's path, a fetched cover's bytes), so a
/// cover stays decoded across reloads of the library.
Widget _image(ImageProvider? picture) => picture == null
    ? ColoredBox(
        color: palette.surfaceHigh,
        child: Center(child: Icon(Symbols.book_5_rounded, color: shokoFaint)),
      )
    : LayoutBuilder(
        builder: (context, box) => Image(
          image: ResizeImage.resizeIfNeeded(
            box.maxWidth.isFinite
                ? (box.maxWidth * MediaQuery.devicePixelRatioOf(context))
                      .round()
                : null,
            null,
            picture,
          ),
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => ColoredBox(color: palette.surfaceHigh),
        ),
      );

/// Cover image, at whatever size the parent gives. With [saved], no network.
Widget coverImage(String url, File? saved, String source) =>
    saved != null || url.isEmpty
    ? _image(saved == null ? null : FileImage(saved))
    : FutureBuilder<Uint8List?>(
        future: _cachedCover(url, source),
        builder: (_, snap) =>
            _image(snap.data == null ? null : MemoryImage(snap.data!)),
      );

/// Covers already blurred, by address. A blur filter on screen is redone on
/// every frame (on a phone, the novel page dropped frames while its header
/// showed); this blur is done once, small, into a picture that is then only
/// drawn. Small is enough: the blur hides the detail.
final _blurred = <String, Future<ui.Image?>>{};

/// [bytes] decoded 96 px wide and blurred as the header's 24 px blur looks
/// once the picture is stretched over it.
Future<ui.Image?> blurPicture(Uint8List bytes) async {
  try {
    final codec = await instantiateImageCodec(bytes, targetWidth: 96);
    final source = (await codec.getNextFrame()).image;
    codec.dispose();
    final recorder = PictureRecorder();
    Canvas(recorder).drawImage(
      source,
      Offset.zero,
      Paint()..imageFilter = ImageFilter.blur(sigmaX: 6, sigmaY: 6),
    );
    final picture = recorder.endRecording();
    final out = await picture.toImage(source.width, source.height);
    picture.dispose();
    source.dispose();
    return out;
  } on Object {
    return null; // not a picture the device can read: no background
  }
}

/// The cover blurred, filling its box: the novel page's backdrop.
Widget blurredCover(String url, File? saved, String source) {
  if (url.isEmpty && saved == null) return const SizedBox.shrink();
  // A new cover is a new file: its path tells it from the old one.
  final key = saved?.path ?? url;
  // A few novels' worth: the page shows one at a time.
  if (_blurred.length > 8) _blurred.remove(_blurred.keys.first);
  return FutureBuilder<ui.Image?>(
    future: _blurred[key] ??=
        (saved != null ? _readCover(saved) : _cachedCover(url, source)).then(
          (b) => b == null ? null : blurPicture(b),
        ),
    builder: (_, snap) => snap.data == null
        ? const SizedBox.shrink()
        : RawImage(
            image: snap.data,
            fit: BoxFit.cover,
            filterQuality: FilterQuality.medium,
          ),
  );
}

/// A stored cover's bytes; null when its file is gone ("Clear" in Storage).
Future<Uint8List?> _readCover(File file) async {
  try {
    return await file.readAsBytes();
  } on FileSystemException {
    return null;
  }
}

/// Small list cover (radius 5, as in the design).
Widget cover(String url, File? saved, String source) => ClipRRect(
  borderRadius: BorderRadius.circular(5),
  child: SizedBox(width: 40, height: 60, child: coverImage(url, saved, source)),
);

/// Library tab (screens 03, 20 and 24): shelves, cover grid and multi-select.
class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key});

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  List<NovelRow>? _novels;
  List<String> _shelves = defaultShelves;
  Set<String> _hidden = const {};
  String _shelf = defaultShelves.first;
  bool _grid = true, _working = false;
  // Display (screen 45): compact, columns, counter, type label and sort order.
  bool _compact = false, _badge = true, _type = true;
  int _cols = 3, _sort = 0;
  Map<int, int> _recent = {}; // novel -> position in last-read order

  final _selected = <int>{}; // checked ids; non-empty = selection mode
  final _coverTried =
      <int>{}; // one attempt to download the cover per app launch

  bool get _selecting => _selected.isNotEmpty;

  /// Search by title (applies across all categories) and list filters.
  bool _searching = false;
  String _query = '';
  Set<String> _filters = {};
  static const _filterOptions = [
    'With unread',
    'With downloaded chapters',
    'Ongoing',
    'Completed',
  ];

  bool _matches(NovelRow n) {
    final done = n.status.toLowerCase().startsWith('complet');
    return (!_filters.contains(_filterOptions[0]) || n.unread > 0) &&
        (!_filters.contains(_filterOptions[1]) || n.downloaded > 0) &&
        (!_filters.contains(_filterOptions[2]) || !done) &&
        (!_filters.contains(_filterOptions[3]) || done);
  }

  Future<void> _pickFilters() async {
    // The sheet works with the texts on screen; the set keeps the English ones.
    final chosen = await pickMany(
      context,
      t('Filter'),
      _filterOptions.map(t).toList(),
      _filters.map(t).toSet(),
    );
    if (chosen != null && mounted) {
      setState(
        () => _filters = _filterOptions
            .where((o) => chosen.contains(t(o)))
            .toSet(),
      );
    }
  }

  @override
  void initState() {
    super.initState();
    _load();
    libraryChanged.addListener(_onChanged);
    hiddenUnlocked.addListener(_load);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => maybeShowBatteryPrompt(context, db),
    );
  }

  @override
  void dispose() {
    libraryChanged.removeListener(_onChanged);
    hiddenUnlocked.removeListener(_load);
    islandHidden.value = false;
    islandBar.value = null;
    super.dispose();
  }

  double _cardRatio(BuildContext context) {
    final n = _cols + (_compact ? 1 : 0);
    final w = (MediaQuery.sizeOf(context).width - 44 - 12 * (n - 1)) / n;
    // Below the cover: the gap and two lines of title, at the system's text
    // size (a larger font makes the card taller instead of cutting the title).
    final text = 7 + MediaQuery.textScalerOf(context).scale(13) * 1.25 * 2 + 4;
    return w / (w * 1.5 + text);
  }

  // The tab reloads when the page closes (libraryChanged, in main.dart).
  void _openUpdates() => Navigator.push(
    context,
    MaterialPageRoute<void>(builder: (_) => const UpdatesPage()),
  );

  /// "Not checked for 28 days": the new-chapter check hasn't run for [days]
  /// on [count] novels of the shelf (null = all of them). Opens Updates.
  Widget _staleLine(int? count, int days) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: Material(
        color: scheme.error.withValues(alpha: .1),
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: _openUpdates,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
            child: Row(
              children: [
                Icon(
                  Symbols.sync_problem_rounded,
                  size: 18,
                  color: scheme.error,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    count == null
                        ? t('Not checked for {n} days', {'n': days})
                        : t('{k} not checked for {n} days', {
                            'k': count,
                            'n': days,
                          }),
                    style: TextStyle(fontSize: 13, color: scheme.error),
                  ),
                ),
                Text(
                  t('Update now'),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: scheme.error,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  int _layout =
      -1; // last layout from settings; the top button switches it for the session only

  /// Sorts the shelf according to "Sort by" (the list arrives by title).
  List<NovelRow> _sorted(List<NovelRow> list) {
    double progress(NovelRow n) => n.total == 0 ? 0 : n.pointerOrd / n.total;
    switch (_sort) {
      case 0:
        list.sort(
          (a, b) =>
              (_recent[a.id] ?? 1 << 30).compareTo(_recent[b.id] ?? 1 << 30),
        );
      case 1:
        list.sort((a, b) => b.unread.compareTo(a.unread));
      case 3:
        list.sort((a, b) => b.id.compareTo(a.id));
      case 4:
        list.sort((a, b) => progress(b).compareTo(progress(a)));
      case 5:
        DateTime? release(NovelRow n) => n.latestPublished ?? n.lastAdded;
        list.sort((a, b) {
          final first = release(a), second = release(b);
          if (first == second) return a.title.compareTo(b.title);
          if (first == null) return 1;
          if (second == null) return -1;
          return second.compareTo(first);
        });
    }
    return _sortReversed ? list.reversed.toList() : list;
  }

  bool _sortReversed = false; // the arrow next to "Sort by" flips the order

  /// Something changed (a page closed, a check ended): only the tab on
  /// screen reads again now; the others do when they come to the front.
  void _onChanged() {
    if (shellTab.value == 1) _load();
  }

  Future<void> _load() async {
    var novels = await db.novels();
    final shelves = await loadShelves(db);
    final hidden = hiddenUnlocked.value
        ? <String>{}
        : await loadHiddenShelves(db);
    final layout = int.tryParse(await db.getSetting(libLayoutKey) ?? '') ?? 0;
    final cols = int.tryParse(await db.getSetting(libColsKey) ?? '') ?? 3;
    final badge = await db.getSetting(libBadgeKey) != '0';
    final type = await db.getSetting(libTypeKey) != '0';
    final sort = int.tryParse(await db.getSetting(libSortKey) ?? '') ?? 0;
    _sortReversed = await db.getSetting(_sortReversedKey) == '1';
    // One row per novel: the history screen's list is per chapter and stops
    // at 300, so a long binge on one novel pushed every other one out.
    final recent = {
      for (final (i, r) in (await db.recentlyRead(novels.length)).indexed)
        r.id: i,
    };
    if (!mounted) return;
    setState(() {
      if (layout != _layout) {
        _layout = layout;
        _grid = layout != 2;
      }
      _compact = layout == 1;
      _cols = cols.clamp(2, 4);
      _badge = badge;
      _type = type;
      _sort = sort;
      _recent = recent;
      _novels = novels;
      _hidden = hidden;
      _shelves = shelves.where((s) => !hidden.contains(s)).toList();
      if (!_shelves.contains(_shelf)) _shelf = _shelves.first;
    });
    // Novels with no stored cover (added earlier, or whose cover failed): download once.
    var saved = false;
    for (final n in novels.where(
      (n) => n.cover == null && n.coverUrl.isNotEmpty,
    )) {
      if (!_coverTried.add(n.id)) continue;
      final image = await loadCover(n.coverUrl, source: n.source);
      if (image == null) continue;
      await db.saveCover(n.id, image);
      saved = true;
    }
    if (saved) {
      novels = await db.novels();
      if (mounted) setState(() => _novels = novels);
    }
  }

  /// Pull to refresh: checks the category on screen (the Updates screen
  /// checks them all).
  Future<void> _refresh() async {
    final result = await checkAll(db, onNew: announceNew, shelf: _shelf);
    await _load();
    if (result.failed > 0 && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            t('Could not check {n} novel(s)', {'n': result.failed}),
          ),
          action: result.blocked
              ? SnackBarAction(
                  label: t('Verify'),
                  onPressed: () async {
                    if (await verifySite(
                      context,
                      origin: sourceOrigin(result.blockedSources.first),
                    )) {
                      await _refresh();
                    }
                  },
                )
              : null,
        ),
      );
    }
  }

  void _setSelection(Set<int> ids) {
    setState(() {
      _selected
        ..clear()
        ..addAll(ids);
    });
    islandHidden.value = _selecting;
    islandBar.value = _selecting ? _selectionBar() : null;
  }

  void _toggle(int id) => _setSelection(
    _selected.contains(id) ? ({..._selected}..remove(id)) : {..._selected, id},
  );

  void _say(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  void _open(NovelRow n) => Navigator.push(
    context,
    MaterialPageRoute<void>(builder: (_) => NovelPage(novelId: n.id)),
  );

  Future<String?> _askShelfName() async {
    final text = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(t('New category')),
        content: TextField(
          controller: text,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(labelText: t('Name')),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(t('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(t('Create')),
          ),
        ],
      ),
    );
    final name = text.text.trim();
    text.dispose();
    if (ok != true || name.isEmpty) return null;
    if (!await addShelf(db, name)) {
      _say(t('A category with that name already exists'));
      return null;
    }
    return name;
  }

  Future<void> _newShelf() async {
    final name = await _askShelfName();
    if (name == null) return;
    await _load();
    if (mounted) setState(() => _shelf = name);
  }

  // ------------------------------------------------- selection actions

  Future<void> _markRead() async {
    final ids = _selected.toList();
    final before = _novels!.where((n) => _selected.contains(n.id)).toList();
    await db.markNovelsRead(ids);
    _setSelection({});
    libraryChanged.value++;
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(t('{n} novel(s) marked as read', {'n': ids.length})),
        action: SnackBarAction(
          label: t('Undo'),
          onPressed: () async {
            for (final n in before) {
              await db.restorePointer(n);
            }
            libraryChanged.value++;
          },
        ),
      ),
    );
  }

  /// A sideways swipe on the list moves to the category next door.
  void _swipeShelf(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0;
    if (v.abs() < 300 || _selecting || _query.trim().isNotEmpty) return;
    final i = _shelves.indexOf(_shelf) + (v < 0 ? 1 : -1);
    if (i >= 0 && i < _shelves.length) setState(() => _shelf = _shelves[i]);
  }

  Future<void> _downloadSelected() async {
    final targets = _novels!.where((n) => _selected.contains(n.id)).toList();
    _setSelection({});
    setState(() => _working = true);
    var total = 0;
    for (final n in targets) {
      total += await downloadChapters(
        db,
        n.id,
        afterOrd: n.pointerOrd,
        translate: await autoTranslator(db, novelId: n.id),
      );
    }
    libraryChanged.value++;
    if (mounted) setState(() => _working = false);
    _say(
      total == 0
          ? t('No chapters downloaded')
          : t('{n} chapter(s) ready to read offline', {'n': total}),
    );
  }

  Future<void> _moveSelected() async {
    final count = _selected.length;
    final target = await showModalBottomSheet<String>(
      context: context,
      sheetAnimationStyle: shokoSheetMotion,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 10, 22, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: palette.ink(.25),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                count == 1
                    ? t('Move 1 novel to')
                    : t('Move {n} novels to', {'n': count}),
                style: GoogleFonts.instrumentSerif(fontSize: 28, height: 1.1),
              ),
              const SizedBox(height: 10),
              for (final s in _shelves)
                InkWell(
                  onTap: () => Navigator.pop(ctx, s),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 50),
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(color: palette.ink(.06)),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          s == _shelf
                              ? Symbols.radio_button_checked_rounded
                              : Symbols.radio_button_unchecked_rounded,
                          fill: s == _shelf ? 1 : 0,
                          color: s == _shelf ? accentText : shokoFaint,
                        ),
                        const SizedBox(width: 14),
                        Text(
                          storedLabel(s),
                          style: const TextStyle(fontSize: 15),
                        ),
                      ],
                    ),
                  ),
                ),
              InkWell(
                onTap: () => Navigator.pop(ctx, ''),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 50),
                  child: Row(
                    children: [
                      Icon(Symbols.add_rounded, color: accentText),
                      const SizedBox(width: 14),
                      Text(
                        t('New category'),
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: accentText,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (target == null) return;
    final shelf = target.isEmpty ? await _askShelfName() : target;
    if (shelf == null) return;
    await db.setShelf(_selected.toList(), shelf);
    _setSelection({});
    await _load();
    _say(t('Moved to {shelf}', {'shelf': storedLabel(shelf)}));
  }

  Future<void> _removeSelected() async {
    final count = _selected.length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          count == 1
              ? t('Remove 1 novel?')
              : t('Remove {n} novels?', {'n': count}),
        ),
        content: Text(
          t('The progress and the downloaded chapters will be deleted.'),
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
    await db.deleteNovels(_selected.toList());
    _setSelection({});
    libraryChanged.value++;
  }

  // ------------------------------------------------------------ pieces

  Widget _card(NovelRow n) {
    final scheme = Theme.of(context).colorScheme;
    final picked = _selected.contains(n.id);
    return Semantics(
      button: true,
      selected: _selecting ? picked : null,
      label:
          '${n.title}${n.unread > 0 ? ', ${t('{n} unread chapters', {'n': n.unread})}' : ''}',
      child: Press(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _selecting ? _toggle(n.id) : _open(n),
          onLongPress: () => _toggle(n.id),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AspectRatio(
                aspectRatio: 2 / 3,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      coverImage(n.coverUrl, n.cover, n.source),
                      if (_selecting)
                        // Checked = dimmed, with an accent-color ring and a check mark (screen 24).
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 150),
                          decoration: BoxDecoration(
                            color: picked
                                ? const Color(0x66141210)
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: picked ? accent : Colors.transparent,
                              width: 3,
                            ),
                          ),
                          alignment: Alignment.topLeft,
                          padding: const EdgeInsets.all(3),
                          child: Icon(
                            picked
                                ? Symbols.check_circle_rounded
                                : Symbols.radio_button_unchecked_rounded,
                            fill: picked ? 1 : 0,
                            color: picked ? accent : const Color(0xFFF2EDE4),
                          ),
                        )
                      else ...[
                        if (_badge && n.unread > 0)
                          Positioned(
                            top: 6,
                            right: 6,
                            child: Container(
                              constraints: const BoxConstraints(minWidth: 22),
                              height: 22,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                              ),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: scheme.primary,
                                borderRadius: BorderRadius.circular(11),
                              ),
                              child: Text(
                                '${n.unread}',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: scheme.onPrimary,
                                ),
                              ),
                            ),
                          ),
                        if (_type)
                          Positioned(
                            left: 6,
                            bottom: 9,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xD1141210),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                readsPages(n.source) ? 'MANGA' : 'NOVEL',
                                style: TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: .76,
                                  color: Color(0xFFF2EDE4),
                                ),
                              ),
                            ),
                          ),
                      ],
                      // Reading progress.
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        height: 3,
                        child: ColoredBox(
                          color: const Color(0x73000000),
                          child: FractionallySizedBox(
                            alignment: Alignment.centerLeft,
                            widthFactor: n.total == 0
                                ? 0
                                : (n.pointerOrd / n.total)
                                      .clamp(0, 1)
                                      .toDouble(),
                            child: ColoredBox(color: scheme.primary),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 7),
              Text(
                n.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  height: 1.25,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(NovelRow n) {
    final scheme = Theme.of(context).colorScheme;
    final stale = staleLabel(n.checkedAt, DateTime.now());
    final picked = _selected.contains(n.id);
    return ListTile(
      tileColor: picked ? accent.withValues(alpha: .13) : null,
      contentPadding: const EdgeInsets.symmetric(horizontal: 22),
      leading: cover(n.coverUrl, n.cover, n.source),
      title: Text(
        n.title,
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        stale ??
            '${t('Ch. {n}', {'n': chapterNo(n.pointerOrd, n.pointerTitle)})}${n.stoppedAt.isEmpty ? '' : ' · ${n.stoppedAt}'}',
        style: TextStyle(
          fontSize: 12.5,
          color: stale == null ? scheme.onSurfaceVariant : scheme.error,
        ),
      ),
      trailing: _selecting
          ? Icon(
              picked
                  ? Symbols.check_circle_rounded
                  : Symbols.radio_button_unchecked_rounded,
              fill: picked ? 1 : 0,
              color: picked ? accent : shokoFaint,
            )
          : _badge && n.unread > 0
          ? Badge(label: Text('${n.unread}'))
          : null,
      onTap: () => _selecting ? _toggle(n.id) : _open(n),
      onLongPress: () => _toggle(n.id),
    );
  }

  /// Screen 20: empty shelf on first use, with the way to add novels.
  Widget _empty() {
    final scheme = Theme.of(context).colorScheme;
    Widget ghost(double angle, Alignment align) => Align(
      alignment: align,
      child: Transform.rotate(
        angle: angle,
        child: CustomPaint(
          painter: DashedBorder(palette.ink(.22), radius: 8),
          child: const SizedBox(width: 66, height: 96),
        ),
      ),
    );
    return Column(
      children: [
        const SizedBox(height: 56),
        SizedBox(
          width: 150,
          height: 130,
          child: Stack(
            children: [
              ghost(-.17, const Alignment(-.75, .5)),
              ghost(.17, const Alignment(.75, .5)),
              Align(
                alignment: const Alignment(0, -.6),
                child: CustomPaint(
                  painter: DashedBorder(
                    accent.withValues(alpha: .6),
                    radius: 8,
                  ),
                  child: Container(
                    width: 66,
                    height: 100,
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainer,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(Symbols.add_rounded, color: accentText),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Text(
          t('Your shelf is empty'),
          style: GoogleFonts.instrumentSerif(fontSize: 30, height: 1.05),
        ),
        const SizedBox(height: 14),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 34),
          child: Text(
            t('Add novels through search, with the title or the page link.'),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              height: 1.5,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(height: 28),
        GroupCard(
          children: [
            InkWell(
              onTap: () => shellTab.value = 2,
              child: Container(
                constraints: const BoxConstraints(minHeight: 58),
                padding: const EdgeInsets.fromLTRB(16, 8, 14, 8),
                child: Row(
                  children: [
                    Icon(Symbols.explore_rounded, color: accentText),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            t('Search for a novel'),
                            style: const TextStyle(fontSize: 15),
                          ),
                          Text(
                            t('In the Explore tab'),
                            style: TextStyle(
                              fontSize: 12.5,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      Symbols.chevron_right_rounded,
                      size: 20,
                      color: shokoFaint,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// Shelf with nothing (the others have novels): short block, as on screen 03.
  Widget _emptyShelf() => Padding(
    padding: const EdgeInsets.fromLTRB(40, 60, 40, 0),
    child: Column(
      children: [
        Icon(Symbols.book_5_rounded, size: 36, color: shokoFaint),
        const SizedBox(height: 10),
        Text(
          t('Nothing here'),
          style: GoogleFonts.instrumentSerif(fontSize: 24),
        ),
        const SizedBox(height: 10),
        Text(
          t('No novels on this shelf. Hold a cover to move it.'),
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13.5, height: 1.5, color: palette.muted),
        ),
      ],
    ),
  );

  // The line under the open category slides to the next one, with the same
  // spring as the app's other switches. Its place is measured after each
  // frame: the tabs have the width of their names.
  final _tabsKey = GlobalKey();
  final _tabKeys = <String, GlobalKey>{};
  (double, double)? _underline; // left and width, inside the row of tabs

  void _placeUnderline() {
    final ctx = _tabKeys[_shelf]?.currentContext;
    final tab = ctx?.findRenderObject() as RenderBox?;
    final row = _tabsKey.currentContext?.findRenderObject() as RenderBox?;
    if (ctx == null || tab == null || row == null || !mounted) return;
    final at = (
      tab.localToGlobal(Offset.zero, ancestor: row).dx,
      tab.size.width,
    );
    if (at == _underline) return;
    setState(() => _underline = at);
    // A category off to the side (reached by swiping) comes into view.
    Scrollable.ensureVisible(
      ctx,
      alignment: .5,
      duration: const Duration(milliseconds: 300),
    );
  }

  Widget _tabs(List<NovelRow> all) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _placeUnderline());
    final still = MediaQuery.disableAnimationsOf(context);
    final line = _underline;
    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: shokoLine)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(22, 18, 22, 0),
        child: Stack(
          key: _tabsKey,
          children: [
            if (line != null)
              AnimatedPositioned(
                duration: Duration(milliseconds: still ? 150 : 450),
                curve: still ? Curves.linear : shokoSpring,
                left: line.$1,
                width: line.$2,
                bottom: 0,
                height: 2,
                child: ColoredBox(color: accent),
              ),
            Row(
              children: [
                for (final s in _shelves)
                  Padding(
                    padding: const EdgeInsets.only(right: 24),
                    child: Semantics(
                      key: _tabKeys[s] ??= GlobalKey(),
                      button: true,
                      selected: s == _shelf,
                      child: Press(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => setState(() => _shelf = s),
                          child: Padding(
                            padding: const EdgeInsets.only(bottom: 14),
                            child: TweenAnimationBuilder<Color?>(
                              tween: ColorTween(
                                end: s == _shelf ? palette.fg : shokoDim,
                              ),
                              duration: const Duration(milliseconds: 200),
                              builder: (_, color, _) => Text.rich(
                                TextSpan(
                                  text: storedLabel(s),
                                  children: [
                                    TextSpan(
                                      text:
                                          // In selection, only the active tab shows the count.
                                          _selecting && s != _shelf
                                          ? ''
                                          : '  ${all.where((n) => n.shelf == s).length}',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w500,
                                        color: shokoDim,
                                      ),
                                    ),
                                  ],
                                ),
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: color,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                if (_hidden.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: IconButton(
                      icon: Icon(
                        Symbols.lock_rounded,
                        size: 20,
                        color: shokoDim,
                      ),
                      tooltip: t('Show hidden categories'),
                      visualDensity: VisualDensity.compact,
                      onPressed: () async {
                        if (await confirmPin(context)) {
                          hiddenUnlocked.value = true;
                        }
                      },
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: IconButton(
                    icon: Icon(Symbols.add_rounded, size: 20, color: shokoDim),
                    tooltip: t('New category'),
                    visualDensity: VisualDensity.compact,
                    onPressed: _newShelf,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _action(
    IconData icon,
    String label,
    VoidCallback onTap, {
    Color? color,
  }) => InkWell(
    borderRadius: BorderRadius.circular(16),
    onTap: onTap,
    child: SizedBox(
      width: 70,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color ?? palette.fg),
            const SizedBox(height: 3),
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: color ?? palette.fg,
              ),
            ),
          ],
        ),
      ),
    ),
  );

  /// Selection action bar (screen 24). It is drawn by the [Shell], in place of
  /// the island: see [islandBar].
  Widget _selectionBar() => ClipRRect(
    borderRadius: BorderRadius.circular(28),
    child: BackdropFilter(
      filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
        decoration: BoxDecoration(
          color: palette.pill.withValues(alpha: .92),
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: palette.ink(.09)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            _action(Symbols.done_all_rounded, t('Read'), _markRead),
            _action(Symbols.download_rounded, t('Download'), _downloadSelected),
            _action(
              Symbols.drive_file_move_rounded,
              t('Move'),
              _moveSelected,
              color: accentText,
            ),
            _action(
              Symbols.delete_rounded,
              t('Remove'),
              _removeSelected,
              color: shokoDanger,
            ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final novels = _novels;
    final scheme = Theme.of(context).colorScheme;
    final visible =
        novels?.where((n) => !_hidden.contains(n.shelf)).toList() ??
        const <NovelRow>[];
    final query = _query.trim().toLowerCase();
    // Searching covers the whole library; otherwise, just the open category.
    final shown = _sorted(
      visible
          .where(
            (n) =>
                (query.isEmpty
                    ? n.shelf == _shelf
                    : n.title.toLowerCase().contains(query) ||
                          n.author.toLowerCase().contains(query)) &&
                _matches(n),
          )
          .toList(),
    );
    final unread = shown.fold<int>(0, (a, n) => a + n.unread);
    // Checks that stopped: one line for the shelf instead of one per cover.
    final now = DateTime.now();
    final stale = [
      for (final n in shown)
        if (staleLabel(n.checkedAt, now) != null) now.difference(n.checkedAt!),
    ];
    return PopScope(
      // Back leaves selection before leaving the app.
      canPop: !_selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _setSelection({});
      },
      child: SafeArea(
        bottom: false,
        child: Stack(
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_selecting)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(6, 6, 10, 0),
                    child: Row(
                      children: [
                        IconButton(
                          icon: const Icon(Symbols.close_rounded),
                          tooltip: t('Leave selection'),
                          onPressed: () => _setSelection({}),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            _selected.length == 1
                                ? t('1 selected')
                                : t('{n} selected', {'n': _selected.length}),
                            style: const TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Symbols.select_all_rounded),
                          tooltip: t('Select all'),
                          onPressed: () =>
                              _setSelection(shown.map((n) => n.id).toSet()),
                        ),
                      ],
                    ),
                  )
                else
                  ScreenTitle(
                    t('Library'),
                    actions: [
                      IconButton(
                        icon: Icon(
                          _searching
                              ? Symbols.search_off_rounded
                              : Symbols.search_rounded,
                        ),
                        tooltip: _searching ? t('Close search') : t('Search'),
                        onPressed: () => setState(() {
                          _searching = !_searching;
                          _query = '';
                        }),
                      ),
                      IconButton(
                        icon: Icon(
                          Symbols.filter_list_rounded,
                          color: _filters.isEmpty ? null : accentText,
                        ),
                        tooltip: _filters.isEmpty
                            ? t('Filter')
                            : t('Filter ({n} on)', {'n': _filters.length}),
                        onPressed: _pickFilters,
                      ),
                      IconButton(
                        icon: const Icon(Symbols.sync_rounded),
                        tooltip: t('Updates'),
                        onPressed: _openUpdates,
                      ),
                      IconButton(
                        icon: Icon(
                          _grid
                              ? Symbols.grid_view_rounded
                              : Symbols.view_list_rounded,
                        ),
                        tooltip: _grid ? t('View as list') : t('View as grid'),
                        onPressed: () => setState(() => _grid = !_grid),
                      ),
                    ],
                  ),
                if (_searching && !_selecting)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 8, 18, 0),
                    child: TextField(
                      autofocus: true,
                      textInputAction: TextInputAction.search,
                      onChanged: (v) => setState(() => _query = v),
                      style: const TextStyle(fontSize: 15),
                      decoration: InputDecoration(
                        hintText: t('Search the library…'),
                        hintStyle: TextStyle(color: shokoDim),
                        fillColor: scheme.surfaceContainer,
                        contentPadding: const EdgeInsets.symmetric(
                          vertical: 13,
                        ),
                        border: const OutlineInputBorder(
                          borderRadius: BorderRadius.all(Radius.circular(24)),
                          borderSide: BorderSide.none,
                        ),
                        prefixIcon: Icon(
                          Symbols.search_rounded,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                if (visible.isNotEmpty ||
                    _shelves.length > defaultShelves.length)
                  _tabs(visible),
                if (shown.isNotEmpty && _selecting) const SizedBox(height: 16),
                if (shown.isNotEmpty && !_selecting)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 14, 22, 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            shown.length == 1
                                ? t('1 title · {unread} unread', {
                                    'unread': unread,
                                  })
                                : t('{n} titles · {unread} unread', {
                                    'n': shown.length,
                                    'unread': unread,
                                  }),
                            style: TextStyle(
                              fontSize: 12.5,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                        // Current order; tapping opens the "Sort by" sheet.
                        InkWell(
                          onTap: () async {
                            final i = await pickOption(
                              context,
                              t('Sort by'),
                              librarySorts.map(t).toList(),
                              _sort,
                            );
                            if (i == null) return;
                            await db.setSetting(libSortKey, '$i');
                            setState(() => _sort = i);
                          },
                          child: Row(
                            children: [
                              Text(
                                t(
                                  librarySorts[_sort.clamp(
                                    0,
                                    librarySorts.length - 1,
                                  )],
                                ),
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        // The arrow flips the order.
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          iconSize: 15,
                          color: scheme.onSurfaceVariant,
                          icon: Icon(
                            _sortReversed
                                ? Symbols.arrow_upward_rounded
                                : Symbols.arrow_downward_rounded,
                          ),
                          tooltip: t('Reverse the order'),
                          onPressed: () {
                            setState(() => _sortReversed = !_sortReversed);
                            db.setSetting(
                              _sortReversedKey,
                              _sortReversed ? '1' : '0',
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                if (stale.isNotEmpty && !_selecting)
                  _staleLine(
                    stale.length == shown.length ? null : stale.length,
                    stale.reduce((a, b) => a > b ? a : b).inDays,
                  ),
                if (_working) const LinearProgressIndicator(minHeight: 2),
                Expanded(
                  child: BackToTop(
                    bottom: aboveIsland,
                    child: novels == null
                        // Loading: skeleton, never an empty screen or a spinner.
                        ? ListView(
                            physics: const NeverScrollableScrollPhysics(),
                            padding: const EdgeInsets.fromLTRB(22, 18, 22, 0),
                            children: const [
                              SkeletonRow(),
                              SkeletonRow(),
                              SkeletonRow(),
                              SkeletonRow(),
                            ],
                          )
                        : GestureDetector(
                            onHorizontalDragEnd: _swipeShelf,
                            child: RefreshIndicator(
                              onRefresh: _refresh,
                              child: shown.isEmpty
                                  // ListView so the pull gesture works even when empty.
                                  ? ListView(
                                      padding: const EdgeInsets.only(
                                        bottom: 130,
                                      ),
                                      children: [
                                        visible.isEmpty
                                            ? _empty()
                                            : _emptyShelf(),
                                      ],
                                    )
                                  : _grid
                                  ? GridView.count(
                                      crossAxisCount:
                                          _cols + (_compact ? 1 : 0),
                                      mainAxisSpacing: _compact ? 14 : 18,
                                      crossAxisSpacing: 12,
                                      // 2:3 cover plus two title lines and the check notice.
                                      childAspectRatio: _cardRatio(context),
                                      padding: const EdgeInsets.fromLTRB(
                                        22,
                                        0,
                                        22,
                                        130,
                                      ),
                                      children: shown.map(_card).toList(),
                                    )
                                  : ListView(
                                      padding: const EdgeInsets.only(
                                        bottom: 130,
                                      ),
                                      children: shown.map(_row).toList(),
                                    ),
                            ),
                          ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
