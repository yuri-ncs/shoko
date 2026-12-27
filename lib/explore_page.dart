import 'dart:async';
import 'dart:convert';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'checker.dart' show chaptersArrived, loadChapterList;
import 'source.dart';
import 'source_tile.dart';
import 'sources.dart';
import 'l10n.dart';
import 'library_page.dart' show coverImage;
import 'main.dart' show db;
import 'models.dart';
import 'novel_page.dart';
import 'permission_sheet.dart';
import 'settings_widgets.dart' show SegBar;
import 'shell.dart' show aboveIsland, libraryChanged, shellTab;
import 'sources_page.dart';
import 'theme.dart';
import 'verify_page.dart';

const _recentKey = 'recent_searches';

class _Catalog {
  final rows = <SearchResult>[];
  final seen = <String>{};
  int page = 1;
  bool loading = false;
  bool more = true;
  SourceResults? failure;
}

/// Explore tab (screens 04 and 05): search by name or link, recent searches.
/// Open one source to browse its catalog or search just that site.
class ExplorePage extends StatefulWidget {
  final String? sourceId;
  const ExplorePage({super.key, this.sourceId});

  @override
  State<ExplorePage> createState() => _ExplorePageState();
}

class _ExplorePageState extends State<ExplorePage> {
  final _text = TextEditingController();
  bool _busy = false;
  String _query = '';
  List<String> _recent = [];

  /// One group per enabled source, in priority order; null while that source
  /// hasn't answered. Each source shows up as soon as it does: a slow one
  /// doesn't hold the others back.
  Map<Source, SourceResults?>? _results;
  int _searchRun = 0; // answers of an older search are dropped

  bool get _directory => widget.sourceId == null;
  Iterable<Source> get _sources => sourceRegistry.enabled.where(
    (s) => _directory || s.id == widget.sourceId,
  );

  String _kind = 'popular';
  final _lists = <String, _Catalog>{};

  /// Source chosen in the chips above the results; null = all of them.
  String? _only;

  /// Groups opened with "See all" in the current search.
  final _expanded = <String>{};

  /// How many results a source shows while it shares the screen with others.
  static const _preview = 5;

  @override
  void initState() {
    super.initState();
    _loadRecent();
    sourcesChanged.addListener(_onSources);
  }

  void _onSources() {
    _lists.clear();
    _clear();
  }

  Future<void> _next(Source source, String kind, _Catalog list) async {
    if (!mounted || _lists[kind] != list || list.loading || !list.more) return;
    list.loading = true;
    try {
      final page = await (source as ListingSource).list(kind, page: list.page);
      final before = list.rows.length;
      if (page != null) {
        list.rows.addAll(page.results.where((r) => list.seen.add(r.slug)));
      }
      // A repeated page must not keep the footer requesting the same titles.
      list.more = page?.hasMore == true && list.rows.length > before;
      list.page++;
    } on Object catch (e) {
      list.failure = SourceResults(
        source,
        error: e is FetchException ? e.message : '$e',
        blocked: e is FetchException && e.blocked,
      );
    } finally {
      list.loading = false;
      if (mounted && _lists[kind] == list && _kind == kind) setState(() {});
    }
  }

  Widget _catalog(Source source) {
    final kind = _kind;
    final list = _lists.putIfAbsent(kind, _Catalog.new);
    return RefreshIndicator(
      onRefresh: () async {
        final fresh = _Catalog();
        setState(() => _lists[kind] = fresh);
        await _next(source, kind, fresh);
      },
      child: ListView.builder(
        key: PageStorageKey(kind),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 44),
        itemCount:
            1 + list.rows.length + (list.more || list.rows.isEmpty ? 1 : 0),
        itemBuilder: (_, index) {
          if (index == 0) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(22, 20, 22, 8),
              child: SegBar(
                [for (final label in sourceLists.values) t(label)],
                sourceLists.keys.toList().indexOf(kind),
                (i) => setState(() => _kind = sourceLists.keys.elementAt(i)),
              ),
            );
          }
          if (index <= list.rows.length) return _result(list.rows[index - 1]);
          if (!list.more) return _searchHint();
          final failure = list.failure;
          if (failure != null) {
            return _failure(failure, () {
              if (mounted) setState(() => list.failure = null);
            });
          }
          // The lazy list builds this footer just before it scrolls into view.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (_kind == kind && _results == null && list.failure == null) {
              unawaited(_next(source, kind, list));
            }
          });
          return list.rows.isEmpty
              ? Column(
                  children: [for (var i = 0; i < 4; i++) const SkeletonRow()],
                )
              : const SkeletonRow();
        },
      ),
    );
  }

  Future<void> _openSite(String origin) async {
    FocusScope.of(context).unfocus();
    await openInBrowser(context, origin);
    if (!mounted) return;
    // The visible WebView shares its cookies with the source.
    setState(_lists.clear);
    if (_results != null) _search(_query);
  }

  void _openSources() => Navigator.push(
    context,
    MaterialPageRoute<void>(builder: (_) => const SourcesPage()),
  );

  Future<void> _browse(Source source) async {
    FocusScope.of(context).unfocus();
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(body: ExplorePage(sourceId: source.id)),
      ),
    );
    if (mounted) _loadRecent();
  }

  @override
  void dispose() {
    sourcesChanged.removeListener(_onSources);
    _text.dispose();
    super.dispose();
  }

  Future<void> _loadRecent() async {
    try {
      final list = (jsonDecode(await db.getSetting(_recentKey) ?? '[]') as List)
          .cast<String>();
      if (mounted) setState(() => _recent = list);
    } on Object {
      // corrupted setting: starts empty
    }
  }

  Future<void> _remember(String query) async {
    final list = [query, ..._recent.where((r) => r != query)].take(6).toList();
    await db.setSetting(_recentKey, jsonEncode(list));
    if (mounted) setState(() => _recent = list);
  }

  /// Runs [action] with a progress indicator; on failure, offers a retry.
  Future<void> _run(
    Future<void> Function() action, {
    bool retried = false,
    String? source,
  }) async {
    setState(() => _busy = true);
    try {
      await action();
    } on Exception catch (e) {
      if (e is! FetchException && e is! ParseException && e is! SourceMissing) {
        rethrow;
      }
      if (!mounted) return;
      if (e is FetchException &&
          e.blocked &&
          !retried &&
          await verifySite(context, origin: sourceOrigin(source))) {
        return _run(action, retried: true, source: source);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          // With the reason, so a failure isn't a dead end.
          content: Text(
            '${t('Could not load.')} ${switch (e) {
                  FetchException(:final message) => message,
                  ParseException(:final message) => message,
                  _ => '',
                }}'
                .trim(),
          ),
          action: SnackBarAction(
            label: t('Try again'),
            onPressed: () => _run(action, source: source),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submit([String? text]) async {
    final input = (text ?? _text.text).trim();
    if (input.isEmpty || _busy) return;
    _text.text = input;
    FocusScope.of(context).unfocus();
    final linked = await _fromLink(input);
    if (!mounted) return;
    if (linked != null) {
      _add(linked.$1, source: linked.$2);
    } else {
      _search(input);
    }
  }

  /// A pasted address: the source that answers for that site says which novel
  /// it is. Null when [input] isn't an address, or isn't one a source knows.
  Future<(String key, String source)?> _fromLink(String input) async {
    if (input.contains(' ')) return null;
    final uri = Uri.tryParse(input.contains('://') ? input : 'https://$input');
    if (uri == null || !uri.host.contains('.')) return null;
    for (final source in _sources) {
      if (source is! LinkSource) continue;
      final link = source as LinkSource;
      if (!link.origins.contains(uri.origin)) continue;
      try {
        final key = await link.keyFromUrl(uri.toString());
        if (key != null) return (key, source.id);
      } on Exception {
        // This source can't tell: the text goes on to the search.
      }
    }
    return null;
  }

  /// Searches the current selection. Each group fills in when its
  /// source answers. A failing source becomes an error row in its group.
  void _search(String input) {
    final run = ++_searchRun;
    final groups = <Source, SourceResults?>{
      for (final source in _sources) source: null,
    };
    setState(() {
      _query = input;
      _results = groups;
      _only = null;
      _expanded.clear();
    });
    _remember(input);
    for (final source in groups.keys.toList()) {
      searchOne(source, input).then((got) {
        if (got.error != null) {
          db.addLog(
            logError,
            source.name,
            t('search: {error}', {'error': got.error}),
          );
        }
        if (!mounted || run != _searchRun) return;
        setState(() => groups[source] = got);
      });
    }
  }

  void _clear() {
    _text.clear();
    _searchRun++;
    setState(() {
      _results = null;
      _only = null;
    });
  }

  /// Chips to look at one source at a time, when there is more than one.
  Widget _sourceChips(Iterable<Source> sources) {
    Widget chip(String label, String? id) {
      final on = _only == id;
      return Padding(
        padding: EdgeInsets.only(right: 8),
        // Same chip as the other filters (screen 05): selected = filled.
        child: ChoiceChip(
          label: Text(
            label,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
              color: on ? palette.bg : palette.fg,
            ),
          ),
          selected: on,
          showCheckmark: false,
          shape: StadiumBorder(
            side: BorderSide(color: on ? palette.fg : palette.ink(.2)),
          ),
          backgroundColor: Colors.transparent,
          selectedColor: palette.fg,
          onSelected: (_) => setState(() => _only = id),
        ),
      );
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: EdgeInsets.fromLTRB(22, 10, 14, 0),
      child: Row(
        children: [
          chip(t('All sources'), null),
          for (final source in sources) chip(source.name, source.id),
        ],
      ),
    );
  }

  /// Global searches preview each site. A selected source shows all hits.
  List<Widget> _groups(Map<Source, SourceResults?> groups) {
    final many = groups.length > 1;
    // A source picked in another view (or since removed) doesn't filter here.
    final only = groups.keys.any((s) => s.id == _only) ? _only : null;
    final shared = many && only == null;
    return [
      if (many) _sourceChips(groups.keys),
      for (final MapEntry(key: source, value: got) in groups.entries)
        if (only == null || source.id == only) ...[
          // With a single source, each result's badge already says the origin.
          if (many)
            GroupTitle(
              source.name.toUpperCase(),
              trailing: got == null || got.error != null
                  ? null
                  : '${got.results.length}',
            ),
          if (got == null)
            // Skeleton shaped like the results while this source answers.
            for (var i = 0; i < (shared ? 2 : 4); i++) const SkeletonRow()
          else if (got.error != null)
            _failure(got, () => _submit(_query))
          else
            ...() {
              final key = source.id;
              final all = got.results;
              final open = _expanded.contains(key);
              final count = shared && !open ? _preview : all.length;
              return [
                for (final r in all.take(count)) _result(r),
                if (shared && !open && all.length > count)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: EdgeInsets.only(left: 10),
                      child: TextButton(
                        onPressed: () => setState(() => _expanded.add(key)),
                        child: Text(t('See all {n}', {'n': all.length})),
                      ),
                    ),
                  ),
              ];
            }(),
        ],
    ];
  }

  /// Fetches the novel from the source and stores it; as a preview if
  /// [inLibrary] is false. An existing novel (library or preview) is reused.
  Future<int> _fetch(
    String slug,
    String source, {
    required bool inLibrary,
  }) async {
    final src = sourceRegistry.byId(source);
    if (src == null) throw SourceMissing(source);
    final info = await src.novel(slug);
    // The chapter list comes afterwards, piece by piece: a novel with
    // thousands of chapters takes the site a good while to list, and the page
    // opens meanwhile. A source that doesn't say which chapter is the newest
    // can't have its list marked as incomplete: that one comes whole first.
    final later = info.latestChapterUrl.isNotEmpty;
    final id = await db.addNovel(
      info,
      later ? const [] : await src.chapters(slug),
      DateTime.now(),
      source: source,
      inLibrary: inLibrary,
    );
    final novel = await db.novel(id);
    if (later && novel != null && novel.total == 0) {
      await db.setLatestUrl(id, '');
      // The first piece usually comes at once (this source works the whole
      // list out from the page just fetched): wait for it, briefly, so the
      // novel opens with its chapters and their exact count.
      final firstPiece = Completer<void>();
      void arrived() {
        if (chaptersArrived.value.$1 == id && !firstPiece.isCompleted) {
          firstPiece.complete();
        }
      }

      chaptersArrived.addListener(arrived);
      firstPiece.future
          .timeout(const Duration(milliseconds: 1500), onTimeout: () {})
          .whenComplete(() => chaptersArrived.removeListener(arrived));
      loadChapterList(
        db,
        novel,
        latestUrl: info.latestChapterUrl,
        source: src,
      ).catchError(
        (Object e) => db.addLog(
          logError,
          src.name,
          t('chapter list: {error}', {'error': e}),
        ),
      );
      await firstPiece.future.timeout(
        const Duration(milliseconds: 1500),
        onTimeout: () {},
      );
    }
    // The cover is stored on its own time: the page doesn't wait for an image
    // (it already shows the one the list fetched).
    src.cover(info.coverUrl).then((image) async {
      if (image != null) await db.saveCover(id, image);
    }).ignore();
    return id;
  }

  /// Tapping a result only opens the novel: it can be viewed and read without
  /// entering the library. The bookmark adds it, here or on the novel's page.
  ///
  /// The novel's page opens at once, as a skeleton with the result's cover and
  /// title, and fills in when the source answers.
  Future<void> _open(SearchResult r) async {
    int? id;
    var closed = false;
    // Closed without adding: the preview goes away, with what was read in it.
    Future<void> drop() async {
      final novel = id == null ? null : await db.novel(id!);
      if (novel != null && !novel.inLibrary) await db.deleteNovel(novel.id);
    }

    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => NovelOpening(
          title: r.title,
          coverUrl: r.coverUrl,
          source: r.sourceId,
          load: () async {
            final got = await _fetch(r.slug, r.sourceId, inLibrary: false);
            id = got;
            // Closed before the source answered: nothing was left to drop then.
            if (closed) await drop();
            return got;
          },
        ),
      ),
    );
    closed = true;
    await drop();
    libraryChanged.value++;
  }

  void _add(String slug, {required String source}) => _run(() async {
    // Comes in as a preview and only becomes a library novel if the user
    // confirms (there may be an identical one from another source).
    final id = await _fetch(slug, source, inLibrary: false);
    if (!mounted) return;
    if (!await addToLibrary(context, id)) {
      final novel = await db.novel(id);
      if (novel != null && !novel.inLibrary) await db.deleteNovel(id);
      return;
    }
    if (!mounted) return;
    _clear();
    shellTab.value = 1;
    await maybeAskNotifications(context);
    if (mounted && !_directory) Navigator.pop(context);
  }, source: source);

  /// Row shown in place of the results (or the list) of a source that failed:
  /// what it said, and the way out. A source the site wants verified in a
  /// browser offers the verification; any other, trying again. [again] repeats
  /// what failed.
  Widget _failure(SourceResults g, VoidCallback again) => Padding(
    padding: EdgeInsets.fromLTRB(22, 10, 10, 2),
    child: Row(
      children: [
        Icon(Symbols.error_rounded, size: 20, color: accentText),
        SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                g.blocked
                    ? t('{source} asked for browser verification', {
                        'source': g.source.name,
                      })
                    : t('{source} did not respond', {'source': g.source.name}),
                style: TextStyle(fontSize: 13.5, color: shokoSoft),
              ),
              // The reason, as the source gave it.
              if (!g.blocked && (g.error ?? '').isNotEmpty)
                Text(
                  g.error!,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: shokoDim),
                ),
            ],
          ),
        ),
        TextButton(
          onPressed: !g.blocked
              ? again
              : () async {
                  if (await verifySite(
                    context,
                    origin: sourceOrigin(g.source.id),
                  )) {
                    again();
                  }
                },
          child: Text(g.blocked ? t('Verify') : t('Try again')),
        ),
      ],
    ),
  );

  /// A result, under its source's heading (which already names the source).
  Widget _result(SearchResult r) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: _busy ? null : () => _open(r),
      child: Container(
        margin: EdgeInsets.symmetric(horizontal: 22),
        padding: EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: palette.ink(.07))),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: SizedBox(
                width: 56,
                height: 80,
                child: coverImage(r.coverUrl, null, r.sourceId),
              ),
            ),
            SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    r.title,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      height: 1.25,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              constraints: BoxConstraints.tightFor(width: 48, height: 48),
              padding: EdgeInsets.zero,
              tooltip: t('Add to library'),
              icon: Icon(
                Symbols.bookmark_add_rounded,
                color: scheme.onSurfaceVariant,
              ),
              onPressed: _busy ? null : () => _add(r.slug, source: r.sourceId),
            ),
          ],
        ),
      ),
    );
  }

  Widget _searchHint() => Padding(
    padding: EdgeInsets.fromLTRB(22, 24, 22, 0),
    child: Text(
      t(
        'Search by title, or paste the link to a novel or manga page to add it directly.',
      ),
      style: TextStyle(fontSize: 13.5, height: 1.5, color: shokoSoft),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final results = _results;
    final answered = [...?results?.values.nonNulls];
    final total = answered.fold<int>(0, (a, g) => a + g.results.length);
    final failed = answered.any((g) => g.error != null);
    final searching = results != null && answered.length < results.length;
    final sources = _sources.toList();
    final selected = _directory ? null : sources.firstOrNull;
    final origin = selected is LinkSource
        ? (selected as LinkSource).origins.firstOrNull
        : null;
    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_directory)
            ScreenTitle(
              t('Explore'),
              actions: [
                IconButton(
                  tooltip: t('Open Sources'),
                  onPressed: _openSources,
                  icon: Icon(Symbols.tune_rounded),
                ),
              ],
            )
          else
            PageHeader(
              selected?.name ?? t('Sources'),
              actions: [
                if (origin != null)
                  IconButton(
                    tooltip: t('Open in browser'),
                    onPressed: () => _openSite(origin),
                    icon: const Icon(Symbols.public_rounded),
                  ),
              ],
            ),
          Padding(
            padding: EdgeInsets.fromLTRB(18, 14, 18, 0),
            child: TextField(
              controller: _text,
              enabled: !_busy,
              textInputAction: TextInputAction.search,
              onSubmitted: _submit,
              style: TextStyle(fontSize: 15),
              decoration: InputDecoration(
                hintText: selected == null
                    ? t('Title or link…')
                    : t('Search in {source}', {'source': selected.name}),
                hintStyle: TextStyle(color: shokoDim),
                fillColor: scheme.surfaceContainer,
                contentPadding: EdgeInsets.symmetric(vertical: 15),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.all(Radius.circular(26)),
                  borderSide: BorderSide.none,
                ),
                prefixIcon: Icon(
                  Symbols.search_rounded,
                  color: scheme.onSurfaceVariant,
                ),
                suffixIcon: results == null
                    ? null
                    : IconButton(
                        icon: Icon(
                          Symbols.close_rounded,
                          size: 20,
                          color: scheme.onSurfaceVariant,
                        ),
                        tooltip: t('Clear search'),
                        onPressed: _clear,
                      ),
              ),
            ),
          ),
          if (!_busy &&
              results == null &&
              selected != null &&
              selected is ListingSource)
            Expanded(child: BackToTop(child: _catalog(selected)))
          else
            Expanded(
              child: BackToTop(
                bottom: _directory ? aboveIsland : null,
                child: ListView(
                  key: ValueKey(results == null ? _kind : 'search'),
                  padding: EdgeInsets.only(bottom: _directory ? 130 : 44),
                  children: [
                    // Skeleton shaped like the results while the search runs.
                    if (_busy)
                      for (var i = 0; i < 4; i++) const SkeletonRow()
                    else if (results == null) ...[
                      if (sources.isEmpty)
                        Padding(
                          padding: EdgeInsets.fromLTRB(22, 24, 22, 0),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                sourceRegistry.all.isEmpty
                                    ? t(
                                        'No source installed yet. Shoko reads novels through sources you add: each one teaches it a site.',
                                      )
                                    : t('No enabled source to search.'),
                                style: TextStyle(
                                  fontSize: 14,
                                  height: 1.5,
                                  color: shokoSoft,
                                ),
                              ),
                              TextButton(
                                onPressed: _openSources,
                                child: Text(t('Open Sources')),
                              ),
                            ],
                          ),
                        )
                      else if (selected != null) ...[
                        _searchHint(),
                      ] else ...[
                        Padding(
                          padding: EdgeInsets.fromLTRB(22, 24, 22, 12),
                          child: Kicker(t('YOUR SOURCES')),
                        ),
                        for (final source in sources)
                          SourceTile(
                            key: ValueKey(source),
                            source: source,
                            onTap: () => _browse(source),
                          ),
                        if (_recent.isNotEmpty) ...[
                          Padding(
                            padding: EdgeInsets.fromLTRB(22, 22, 22, 10),
                            child: Kicker(t('RECENT SEARCHES')),
                          ),
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            padding: EdgeInsets.symmetric(horizontal: 22),
                            child: Row(
                              children: [
                                for (final r in _recent)
                                  Padding(
                                    padding: EdgeInsets.only(right: 8),
                                    child: ActionChip(
                                      avatar: Icon(
                                        Symbols.history_rounded,
                                        size: 17,
                                        color: scheme.onSurfaceVariant,
                                      ),
                                      label: Text(
                                        r,
                                        style: TextStyle(fontSize: 13.5),
                                      ),
                                      shape: StadiumBorder(
                                        side: BorderSide(
                                          color: palette.ink(.18),
                                        ),
                                      ),
                                      backgroundColor: Colors.transparent,
                                      onPressed: () => _submit(r),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ] else ...[
                      Padding(
                        padding: EdgeInsets.fromLTRB(22, 16, 22, 4),
                        child: Text(
                          searching
                              ? t('Searching…')
                              : results.length > 1
                              ? (total == 1
                                    ? t('1 result in {n} sources', {
                                        'n': results.length,
                                      })
                                    : t('{total} results in {n} sources', {
                                        'total': total,
                                        'n': results.length,
                                      }))
                              : (total == 1
                                    ? t('1 result')
                                    : t('{total} results', {'total': total})),
                          style: TextStyle(
                            fontSize: 12.5,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      if (results.isEmpty)
                        Padding(
                          padding: EdgeInsets.fromLTRB(40, 50, 40, 0),
                          child: Column(
                            children: [
                              Text(
                                t('No enabled source to search.'),
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 14,
                                  height: 1.5,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                              TextButton(
                                onPressed: () => Navigator.push(
                                  context,
                                  MaterialPageRoute<void>(
                                    builder: (_) => const SourcesPage(),
                                  ),
                                ),
                                child: Text(t('Open Sources')),
                              ),
                            ],
                          ),
                        )
                      else if (total == 0 && !failed && !searching)
                        Padding(
                          padding: EdgeInsets.fromLTRB(40, 50, 40, 0),
                          child: Column(
                            children: [
                              Text(
                                t('No results for “{query}”.', {
                                  'query': _query,
                                }),
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 14,
                                  height: 1.5,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                              TextButton(
                                onPressed: _clear,
                                child: Text(t('Clear search')),
                              ),
                            ],
                          ),
                        ),
                      ..._groups(results),
                    ],
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
