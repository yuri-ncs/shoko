/// Source repository and validation of what a script returns. Everything here
/// is outside data: nothing is accepted without checking format, size and
/// origin.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'models.dart';
import 'sources.dart' show builtinSourceId;

class RepoException implements Exception {
  final String message;
  const RepoException(this.message);
  @override
  String toString() => 'RepoException: $message';
}

/// A source announced by a repository (not installed yet).
class RepoSource {
  final String id, name, lang, sha256;
  final int version;
  final List<String> origins;
  final Uri scriptUrl;
  const RepoSource({
    required this.id,
    required this.name,
    required this.lang,
    required this.version,
    required this.origins,
    required this.scriptUrl,
    required this.sha256,
  });
}

class Repo {
  final String name;
  final List<RepoSource> sources;
  const Repo(this.name, this.sources);
}

bool _https(Uri? u) => u != null && u.scheme == 'https' && u.host.isNotEmpty;

/// Reads the `.json` of a repository downloaded from [from]. Rejects, stating
/// the reason, anything that isn't exactly the expected format.
Repo parseRepo(String json, Uri from) {
  if (!_https(from)) {
    throw const RepoException('o endereço do repositório precisa ser HTTPS');
  }
  final Object? root;
  try {
    root = jsonDecode(json);
  } on FormatException {
    throw const RepoException('o endereço não devolveu um JSON de repositório');
  }
  try {
    final map = root as Map;
    final list = (map['sources'] as List).cast<Map>();
    if (list.isEmpty) {
      throw const RepoException('o repositório não tem nenhuma fonte');
    }
    final seen = <String>{};
    final sources = <RepoSource>[];
    for (final s in list) {
      final id = (s['id'] as String).trim();
      if (id.isEmpty) throw const RepoException('fonte sem id');
      if (id == builtinSourceId) {
        throw RepoException('o id "$id" é reservado ao app');
      }
      if (!seen.add(id)) throw RepoException('id repetido no repositório: $id');
      final origins = (s['origins'] as List).cast<String>();
      if (origins.isEmpty) {
        throw RepoException('fonte $id sem origins (os sites que ela usa)');
      }
      for (final o in origins) {
        if (!_https(Uri.tryParse(o))) {
          throw RepoException('fonte $id: a origem $o precisa ser HTTPS');
        }
      }
      // May be relative to the repository's address (the script next to the
      // .json).
      final Uri script;
      try {
        script = from.resolve(s['script'] as String);
      } on FormatException {
        throw RepoException('fonte $id: endereço do script inválido');
      }
      if (!_https(script)) {
        throw RepoException('fonte $id: o script precisa vir por HTTPS');
      }
      final sha = (s['sha256'] as String).toLowerCase();
      if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(sha)) {
        throw RepoException('fonte $id: sha256 fora do formato');
      }
      sources.add(
        RepoSource(
          id: id,
          name: (s['name'] as String).trim(),
          lang: (s['lang'] as String).trim(),
          version: s['version'] as int,
          // Only the origin (scheme and domain), no path or trailing slash.
          origins: [for (final o in origins) Uri.parse(o).origin],
          scriptUrl: script,
          sha256: sha,
        ),
      );
    }
    return Repo((map['name'] as String?)?.trim() ?? from.host, sources);
  } on TypeError {
    throw const RepoException('repositório com formato inesperado');
  }
}

/// Is the downloaded script the same one the repository announced?
bool scriptMatches(String script, String sha256Hex) =>
    sha256.convert(utf8.encode(script)).toString() == sha256Hex.toLowerCase();

// ------------------------------------------------------------ script result

/// The script returned something the app doesn't accept; [message] names the
/// field.
class SourceResultException implements Exception {
  final String message;
  const SourceResultException(this.message);
  @override
  String toString() => 'SourceResultException: $message';
}

const maxSearchResults = 200, maxChapters = 20000;
const maxChapterBytes = 2 * 1024 * 1024;

bool _inOrigins(String url, List<String> origins) {
  final u = Uri.tryParse(url);
  return _https(u) && origins.contains(u!.origin);
}

String _text(Map m, String field, {bool required = true}) {
  final v = m[field];
  if (v is String && v.trim().isNotEmpty) return v.trim();
  if (!required && (v == null || v is String)) return '';
  throw SourceResultException('campo "$field" ausente ou não é texto');
}

Map _object(Object? raw) => raw is Map
    ? raw
    : (throw const SourceResultException('esperava um objeto'));

List<Map> _list(Object? raw, int max) {
  if (raw is! List) throw const SourceResultException('esperava uma lista');
  if (raw.length > max) {
    throw SourceResultException('lista com mais de $max itens');
  }
  return [for (final item in raw) _object(item)];
}

/// A cover only counts if it comes from a declared origin; otherwise the
/// novel gets no cover.
String _cover(Map m, List<String> origins) {
  final url = _text(m, 'coverUrl', required: false);
  return _inOrigins(url, origins) ? url : '';
}

List<SearchResult> checkSearch(
  Object? raw,
  String sourceId,
  List<String> origins,
) => [
  for (final m in _list(raw, maxSearchResults))
    SearchResult(
      _text(m, 'key'),
      _text(m, 'title'),
      _cover(m, origins),
      sourceId: sourceId,
    ),
];

NovelInfo checkNovelInfo(Object? raw, String key, List<String> origins) {
  final m = _object(raw);
  final title = _text(m, 'title');
  final latest = _text(m, 'latestChapterUrl');
  if (!_inOrigins(latest, origins)) {
    throw const SourceResultException(
      'latestChapterUrl fora das origens da fonte',
    );
  }
  final url = _text(m, 'url', required: false);
  return NovelInfo(
    key,
    title,
    _cover(m, origins),
    latest,
    author: _text(m, 'author', required: false),
    status: _text(m, 'status', required: false),
    synopsis: _text(m, 'synopsis', required: false),
    url: _inOrigins(url, origins) ? url : '',
  );
}

/// Chapters in ascending order, with an absolute, stable URL from the source
/// itself.
List<ChapterRef> checkChapters(Object? raw, List<String> origins) {
  final seen = <String>{};
  return [
    for (final m in _list(raw, maxChapters))
      () {
        final url = _text(m, 'url');
        if (!_inOrigins(url, origins)) {
          throw SourceResultException('url de capítulo fora das origens: $url');
        }
        if (!seen.add(url)) {
          throw SourceResultException('url de capítulo repetida: $url');
        }
        return ChapterRef(_text(m, 'title'), url, date: _date(m['date']));
      }(),
  ];
}

/// Optional date: ISO 8601 text or milliseconds since 1970. Anything else
/// becomes "no date" instead of an error: the date is a nicety, not the
/// content.
DateTime? _date(Object? raw) => switch (raw) {
  final String s => DateTime.tryParse(s.trim()),
  final int ms when ms > 0 && ms < 8640000000000000 =>
    DateTime.fromMillisecondsSinceEpoch(ms),
  _ => null,
};

ChapterContent checkChapter(Object? raw) {
  final m = _object(raw);
  final text = m['text'];
  if (text is! String) {
    throw const SourceResultException('campo "text" ausente ou não é texto');
  }
  if (text.trim().isEmpty) {
    throw const SourceResultException('capítulo veio vazio');
  }
  if (utf8.encode(text).length > maxChapterBytes) {
    throw const SourceResultException('capítulo grande demais (mais de 2 MB)');
  }
  return ChapterContent(
    _text(m, 'title', required: false),
    text.trim(),
    date: _date(m['date']),
  );
}

/// Is a stored source (coming from a backup) acceptable? The same checks as
/// installation: its own id, HTTPS origins and a script matching the sha256.
bool installedSourceOk({
  required String id,
  required String originsJson,
  required String script,
  required String? sha256Hex,
}) {
  if (id.trim().isEmpty || id == builtinSourceId || sha256Hex == null) {
    return false;
  }
  try {
    final origins = jsonDecode(originsJson);
    return origins is List &&
        origins.isNotEmpty &&
        origins.every((o) => o is String && _https(Uri.tryParse(o))) &&
        scriptMatches(script, sha256Hex);
  } on FormatException {
    return false;
  }
}
