import 'dart:convert';

import 'package:flutter/foundation.dart' show ValueNotifier;

import 'db.dart';
import 'l10n.dart';
import 'models.dart';
import 'package:crypto/crypto.dart' show sha256;

import 'browser_client.dart' show deviceUserAgent;
import 'direct_runner.dart';
import 'script_source.dart';
import 'session.dart' show customUserAgent;
import 'source.dart';
import 'source_repo.dart' show scriptHeader, scriptKind;

/// The installed sources. Loaded from the database when the app opens and in
/// the background task.
class SourceRegistry {
  var _all = <Source>[];
  var _enabled = <String>{};

  /// [all] in priority order; [enabledIds] are the ones included in search.
  void set(List<Source> all, Set<String> enabledIds) {
    _all = all;
    _enabled = enabledIds;
  }

  /// A novel's source, enabled or not: disabling only removes it from search.
  Source? byId(String id) {
    if (isLocalBook(id)) return null;
    for (final s in _all) {
      if (s.id == id) return s;
    }
    return null;
  }

  List<Source> get all => List.unmodifiable(_all);
  List<Source> get enabled =>
      _all.where((s) => _enabled.contains(s.id)).toList();
}

final sourceRegistry = SourceRegistry();

/// Changes every time the registry is rebuilt (a source added, removed,
/// turned on or off, a language chosen): screens that list what the sources
/// offer ask them again.
final sourcesChanged = ValueNotifier<int>(0);

/// The runners of the sources, by what makes them different: a source whose
/// script didn't change keeps its engine (and its page, if it has one) across
/// rebuilds instead of starting a new one each time.
final _runners = <String, SourceRunner>{};
final _retired = <(DateTime, SourceRunner)>[];

/// Builds the registry from the database: when the app opens, in the
/// background task and whenever the sources change.
Future<void> loadSources(Db db) async {
  final rows = await db.sources();
  final all = <Source>[];
  final kept = <String>{};
  for (final row in rows) {
    try {
      all.addAll(await _build(db, row, kept));
    } on Object catch (e) {
      await db.addLog(
        logError,
        row.name,
        t('the source could not be loaded: {e}', {'e': e}),
      );
    }
  }
  // A source is in search when its row is on and its language is one of the
  // "novel languages" (no choice made = all of them). For a site in several
  // languages that is what picks which of them show up.
  final langs = await contentLangs(db);
  final on = {
    for (final row in rows)
      if (row.enabled)
        for (final l in row.langs)
          if (langs == null || langs.contains(langOf(l))) row.sourceIdFor(l),
  };
  sourceRegistry.set(all, on);
  // The runners no source uses any more (removed, updated). A call may still
  // be on its way through one, so each goes at a later rebuild, once every
  // call would have timed out.
  // shortcut: without a later rebuild, the last ones stay until the app
  // closes; a timer would free them on time.
  final now = DateTime.now();
  _retired.removeWhere((r) {
    if (now.difference(r.$1) < const Duration(minutes: 3)) return false;
    r.$2.dispose();
    return true;
  });
  for (final key in _runners.keys.toList()) {
    if (!kept.contains(key)) _retired.add((now, _runners.remove(key)!));
  }
  sourcesChanged.value++;
}

/// The sources a row gives: one, or one per language when its script offers
/// several. Each has its own page to run on; a page only opens when its
/// source is first used.
/// The one way every source reaches its site when it runs directly: one HTTP
/// client and one cookie jar, the device's (shared with the internal browser).
SiteTransport? _transport;
String _browserUa = '';

/// Each source runs in the app's own JavaScript engine, and only goes to the
/// internal browser when its site asks for a browser check (or its script
/// says `// @engine browser`). See [SourceRunner].
Future<List<Source>> _build(Db db, SourceRow row, Set<String> kept) async {
  if ((await stuckSources(db)).contains(row.id)) return const [];
  final script = await db.sourceScript(row.id);
  if (script == null || row.origins.isEmpty) return const [];
  final userAgent = await customUserAgent(db);
  _browserUa = userAgent;
  final transport = _transport ??= SiteTransport(
    cookies: DeviceCookies(),
    // The browser's own name, for requests carrying the clearance it earned.
    browserUserAgent: () async =>
        _browserUa.isNotEmpty ? _browserUa : await deviceUserAgent(),
  );
  final kind = scriptKind(script);
  final browserOnly =
      scriptHeader(script, 'engine')?.toLowerCase() == 'browser';
  SourceRunner runner(String lang) {
    final key = [
      row.id,
      lang,
      row.origins.join(' '),
      userAgent,
      sha256.convert(utf8.encode(script)),
    ].join('|');
    kept.add(key);
    return _runners[key] ??= SourceRunner(
      direct: DirectScriptRunner(
        row.origins,
        script,
        transport: transport,
        lang: lang,
      ),
      browser: () =>
          WebScriptRunner(row.origins, script, userAgent, lang: lang),
      browserOnly: browserOnly,
    );
  }

  return [
    for (final lang in row.langs)
      ScriptSource(
        row,
        runner(lang),
        onStuck: () => markStuck(db, row),
        kind: kind,
        language: lang,
      ),
  ];
}

/// Imported works are stored locally and have no script source.
bool isLocalBook(String id) => id == 'local-book' || id == 'local-cbz';

/// A missing script defaults to text. Local comics always use the manga reader.
bool readsPages(String? id, {SourceRegistry? registry}) {
  if (id == 'local-cbz') return true;
  final source = id == null ? null : (registry ?? sourceRegistry).byId(id);
  return source is PagesSource && (source as PagesSource).readsPages;
}

const _stuckKey = 'sources_stuck';

/// Sources that hung the internal browser. They stay disabled and aren't
/// loaded until the owner enables them again on the Sources screen.
Future<Set<String>> stuckSources(Db db) async {
  try {
    return (jsonDecode(await db.getSetting(_stuckKey) ?? '[]') as List)
        .cast<String>()
        .toSet();
  } on Object {
    return {};
  }
}

Future<void> markStuck(Db db, SourceRow row, {bool stuck = true}) async {
  final all = await stuckSources(db);
  if (!(stuck ? all.add(row.id) : all.remove(row.id))) return;
  await db.setSetting(_stuckKey, jsonEncode(all.toList()));
  if (!stuck) return;
  await db.setSourceEnabled(row.id, false);
  await db.addLog(
    logError,
    row.name,
    t(
      'the script hung the internal browser; the source was turned off. '
      'Close and reopen the app so the others answer again.',
    ),
  );
}

/// Where to solve a source's browser check.
String? sourceOrigin(String? sourceId, {SourceRegistry? registry}) {
  final source = sourceId == null
      ? null
      : (registry ?? sourceRegistry).byId(sourceId);
  return source is ScriptSource ? source.origin : null;
}

/// What a source answered to the search: results, or the reason it failed.
class SourceResults {
  final Source source;
  final List<SearchResult> results;
  final String? error;

  /// The source asked for a browser check.
  final bool blocked;
  const SourceResults(
    this.source, {
    this.results = const [],
    this.error,
    this.blocked = false,
  });
}

/// Searches [query] in all enabled sources, at the same time, and returns one
/// group per source, in priority order. A source that fails becomes a group
/// with [SourceResults.error]; the others carry on.
Future<List<SourceResults>> searchAll(
  String query, {
  SourceRegistry? registry,
}) => Future.wait([
  for (final source in (registry ?? sourceRegistry).enabled)
    searchOne(source, query),
]);

/// Searches [query] in one source. A failure becomes a group with
/// [SourceResults.error] instead of an exception. Explore calls this once per
/// source, to show each one's results as soon as it answers.
Future<SourceResults> searchOne(Source source, String query) async {
  try {
    return SourceResults(source, results: await source.search(query));
  } on Object catch (e) {
    return SourceResults(
      source,
      error: e is FetchException ? e.message : '$e',
      blocked: e is FetchException && e.blocked,
    );
  }
}

/// "Reading languages" (screen 48): the languages whose sources are included
/// in search and in Explore. No setting = all.
const contentLangsKey = 'content_langs';

/// "pt-BR" and "pt" are the same language for this filter.
String langOf(String lang) => lang.split(RegExp('[-_]')).first.toLowerCase();

Future<Set<String>?> contentLangs(Db db) async {
  try {
    final raw = await db.getSetting(contentLangsKey);
    return raw == null
        ? null
        : (jsonDecode(raw) as List).cast<String>().toSet();
  } on Object {
    return null;
  }
}
