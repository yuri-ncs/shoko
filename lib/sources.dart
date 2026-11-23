import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'db.dart';
import 'freewebnovel.dart' as fwn;
import 'models.dart';
import 'script_source.dart';
import 'session.dart' show customUserAgent;
import 'source.dart';

/// Id da fonte de fábrica; reservado (nenhum repositório pode usá-lo).
const builtinSourceId = 'freewebnovel';

/// A fonte de fábrica: o código que o app sempre teve, atrás do contrato.
class FreewebnovelSource implements Source, ListingSource {
  /// Só os testes passam um cliente; no app vale o `httpClient` global.
  final http.Client? client;
  const FreewebnovelSource({this.client});

  @override
  String get id => builtinSourceId;
  @override
  String get name => 'freewebnovel.com';
  @override
  String get lang => 'en';

  @override
  Future<List<SearchResult>> search(String query) =>
      fwn.search(query, client: client);

  @override
  Future<List<SearchResult>?> list(String kind) =>
      fwn.fetchList(kind, client: client);

  @override
  Future<NovelInfo> novel(String key) => fwn.fetchNovel(key, client: client);

  @override
  Future<List<ChapterRef>> chapters(String key, {String? afterUrl}) =>
      afterUrl == null
      ? fwn.fetchAllChapters(key, client: client)
      : fwn.fetchNewChapters(key, afterUrl, client: client);

  @override
  Future<ChapterContent> chapter(String url) =>
      fwn.fetchChapter(url, client: client);

  @override
  Future<Uint8List?> cover(String url) async {
    if (url.isEmpty) return null;
    try {
      final r = await (client ?? fwn.httpClient).get(Uri.parse(url));
      return r.statusCode == 200 ? r.bodyBytes : null;
    } on Exception {
      return null;
    }
  }
}

/// As fontes instaladas. Carregado do banco ao abrir o app e na tarefa de
/// segundo plano.
class SourceRegistry {
  var _all = <Source>[const FreewebnovelSource()];
  var _enabled = <String>{builtinSourceId};

  /// [all] na ordem de prioridade; [enabledIds] são as que entram na busca.
  void set(List<Source> all, Set<String> enabledIds) {
    _all = all;
    _enabled = enabledIds;
  }

  /// A fonte de uma obra, ligada ou não: desligar só tira da busca.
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

/// Monta o registro a partir do banco: na abertura do app, na tarefa de
/// segundo plano e sempre que as fontes mudam.
Future<void> loadSources(Db db) async {
  final rows = await db.sources();
  final all = <Source>[];
  for (final row in rows) {
    try {
      final source = await _build(db, row);
      if (source != null) all.add(source);
    } on Object catch (e) {
      await db.addLog('ERRO', row.name, 'a fonte não pôde ser carregada: $e');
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
  if (row.builtin) return const FreewebnovelSource();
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

/// Fontes que travaram o navegador interno. Ficam desligadas e não são
/// carregadas até o dono ligá-las de novo na tela Fontes.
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
    'ERRO',
    row.name,
    'o script travou o navegador interno; a fonte foi desligada. '
        'Feche e abra o app para as outras voltarem a responder.',
  );
}

/// Onde resolver a verificação de navegador de uma fonte.
String sourceOrigin(String? sourceId, {SourceRegistry? registry}) {
  final source = sourceId == null
      ? null
      : (registry ?? sourceRegistry).byId(sourceId);
  return source is ScriptSource ? source.origin : fwn.baseUrl;
}

/// O que uma fonte respondeu à busca: resultados, ou o motivo da falha.
class SourceResults {
  final Source source;
  final List<SearchResult> results;
  final String? error;

  /// A fonte pediu verificação de navegador.
  final bool blocked;
  const SourceResults(
    this.source, {
    this.results = const [],
    this.error,
    this.blocked = false,
  });
}

/// Busca [query] em todas as fontes ligadas, ao mesmo tempo, e devolve um
/// grupo por fonte, na ordem de prioridade. Fonte que falha vira um grupo com
/// [SourceResults.error]; as outras seguem.
Future<List<SourceResults>> searchAll(
  String query, {
  SourceRegistry? registry,
}) => Future.wait([
  for (final source in (registry ?? sourceRegistry).enabled)
    () async {
      try {
        return SourceResults(source, results: await source.search(query));
      } on Object catch (e) {
        return SourceResults(
          source,
          error: e is FetchException ? e.message : '$e',
          blocked: e is FetchException && e.blocked,
        );
      }
    }(),
]);

/// "Idiomas das obras" (tela 48): os idiomas cujas fontes entram na busca e
/// no Explorar. Sem ajuste = todos.
const contentLangsKey = 'content_langs';

/// "pt-BR" e "pt" são o mesmo idioma para este filtro.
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
