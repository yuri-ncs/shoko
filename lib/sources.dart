import 'dart:convert';

import 'db.dart';
import 'l10n.dart';
import 'models.dart';
import 'script_source.dart';
import 'session.dart' show customUserAgent;
import 'source.dart';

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

/// Builds the registry from the database: when the app opens, in the
/// background task and whenever the sources change.
Future<void> loadSources(Db db) async {
  final rows = await db.sources();
  final all = <Source>[];
  for (final row in rows) {
    try {
      final source = await _build(db, row);
      if (source != null) all.add(source);
    } on Object catch (e) {
      await db.addLog(
        logError,
        row.name,
        t('the source could not be loaded: {e}', {'e': e}),
      );
    }
  }
  final langs = await contentLangs(db);
  sourceRegistry.set(all, {
    for (final row in rows)
      if (row.enabled && (langs == null || langs.contains(langOf(row.lang))))
        row.id,
  });
}

Future<Source?> _build(Db db, SourceRow row) async {
  if ((await stuckSources(db)).contains(row.id)) return null;
  final script = await db.sourceScript(row.id);
  if (script == null || row.origins.isEmpty) return null;
  return ScriptSource(
    row,
    WebScriptRunner(row.origins, script, await customUserAgent(db)),
    onStuck: () => markStuck(db, row),
  );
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

/// "Novel languages" (screen 48): the languages whose sources are included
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
