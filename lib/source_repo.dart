/// Source repository and validation of what a script returns. Everything here
/// is outside data: nothing is accepted without checking format, size and
/// origin.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'l10n.dart';
import 'models.dart';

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

/// The languages of a source as the app stores them: separated by commas,
/// without repeats. At least one is required.
String _langs(Object? raw) {
  final seen = <String>{};
  final all = [
    for (final l
        in raw is List
            ? raw.whereType<String>()
            : raw is String
            ? raw.split(',')
            : const <String>[])
      if (l.trim().isNotEmpty && seen.add(l.trim().toLowerCase())) l.trim(),
  ];
  if (all.isEmpty) throw RepoException(t('source without a language'));
  return all.join(',');
}

bool _https(Uri? u) => u != null && u.scheme == 'https' && u.host.isNotEmpty;

/// Reads the `.json` of a repository downloaded from [from]. Rejects, stating
/// the reason, anything that isn't exactly the expected format.
Repo parseRepo(String json, Uri from, {Set<String> localNames = const {}}) {
  if (!_https(from)) {
    throw RepoException(t('the repository address must be HTTPS'));
  }
  final Object? root;
  try {
    root = jsonDecode(json);
  } on FormatException {
    throw RepoException(t('the address did not return a repository JSON'));
  }
  try {
    final map = root as Map;
    final list = (map['sources'] as List).cast<Map>();
    if (list.isEmpty) {
      throw RepoException(t('the repository has no sources'));
    }
    final seen = <String>{};
    final sources = <RepoSource>[];
    for (final s in list) {
      final id = (s['id'] as String).trim();
      if (id.isEmpty) throw RepoException(t('source without an id'));
      if (!seen.add(id)) {
        throw RepoException(
          t('repeated id in the repository: {id}', {'id': id}),
        );
      }
      final origins = (s['origins'] as List).cast<String>();
      if (origins.isEmpty) {
        throw RepoException(
          t('source {id} has no origins (the sites it uses)', {'id': id}),
        );
      }
      for (final o in origins) {
        if (!_https(Uri.tryParse(o))) {
          throw RepoException(
            t('source {id}: the origin {origin} must be HTTPS', {
              'id': id,
              'origin': o,
            }),
          );
        }
      }
      // May be relative to the repository's address (the script next to the
      // .json).
      final Uri script;
      try {
        final ref = s['script'] as String;
        // A picked file name is one literal segment, even with #, ? or %.
        script = from.resolve(
          localNames.contains(ref) ? Uri.encodeComponent(ref) : ref,
        );
      } on FormatException {
        throw RepoException(
          t('source {id}: invalid script address', {'id': id}),
        );
      }
      if (!_https(script)) {
        throw RepoException(
          t('source {id}: the script must come over HTTPS', {'id': id}),
        );
      }
      final sha = (s['sha256'] as String).toLowerCase();
      if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(sha)) {
        throw RepoException(t('source {id}: malformed sha256', {'id': id}));
      }
      sources.add(
        RepoSource(
          id: id,
          name: (s['name'] as String).trim(),
          // One language, or several: a list, or text separated by commas.
          lang: _langs(s['lang']),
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
    throw RepoException(t('repository has an unexpected format'));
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

const maxSearchResults = 200, maxChapters = 20000, maxPages = 2000;

/// What kind of work a source's script says it reads, in its header
/// (`// @type manga`): 'manga' (chapters are pictures) or 'novel' (text, and
/// what a script that says nothing is).
String scriptKind(String script) =>
    scriptHeader(script, 'type')?.toLowerCase() == 'manga' ? 'manga' : 'novel';

/// The first value of `// @[field]` in a script's `==ShokoSource==` header, or
/// null. Only the header counts: the same words in the code don't.
String? scriptHeader(String script, String field) {
  final header = RegExp(
    r'==ShokoSource==(.*?)==/ShokoSource==',
    dotAll: true,
  ).firstMatch(script)?.group(1);
  return RegExp(
    '^\\s*//\\s*@${RegExp.escape(field)}\\s+(\\S+)\\s*\$',
    multiLine: true,
  ).firstMatch(header ?? '')?.group(1);
}

bool _httpsUrl(String url) => _https(Uri.tryParse(url));

/// The pages of a chapter, from the `pages` operation: each one with its
/// picture (`image`, any HTTPS address) or with the page's own address (`url`,
/// on the source's sites) for the picture to be looked up later.
List<MangaPage> checkPages(Object? raw, List<String> origins) {
  final pages = [
    for (final m in _list(raw, maxPages))
      () {
        final image = _text(m, 'image', required: false);
        final url = _text(m, 'url', required: false);
        final referer = _text(m, 'referer', required: false);
        if (image.isEmpty && url.isEmpty) {
          throw SourceResultException(t('page without a picture or address'));
        }
        if (image.isNotEmpty && !_httpsUrl(image)) {
          throw SourceResultException(
            t('page picture outside HTTPS: {url}', {'url': image}),
          );
        }
        // The page address and the referer are the source's own: the app
        // asks the script about one and shows the other to the site.
        for (final own in [url, referer]) {
          if (own.isNotEmpty && !inOrigins(own, origins)) {
            throw SourceResultException(
              t('page address outside the origins: {url}', {'url': own}),
            );
          }
        }
        return MangaPage(
          url: url,
          image: image.isEmpty ? null : image,
          referer: referer.isEmpty ? null : referer,
        );
      }(),
  ];
  if (pages.isEmpty) throw SourceResultException(t('chapter without pages'));
  return pages;
}

/// A page's picture, from the `image` operation: an HTTPS address.
String checkPageImage(Object? raw) {
  if (raw is String && _httpsUrl(raw.trim())) return raw.trim();
  throw SourceResultException(t('page picture with an invalid address'));
}

const maxChapterBytes = 2 * 1024 * 1024;

/// Is [url] HTTPS and on one of [origins]?
bool inOrigins(String url, List<String> origins) {
  final u = Uri.tryParse(url);
  return _https(u) && origins.contains(u!.origin);
}

/// The whole of [body], or null once it passes [max] bytes (the rest is not
/// read): what comes from a site is never buffered without a limit.
Future<Uint8List?> readUpTo(Stream<List<int>> body, int max) async {
  final out = BytesBuilder(copy: false);
  await for (final chunk in body) {
    out.add(chunk);
    if (out.length > max) return null;
  }
  return out.takeBytes();
}

String _text(Map m, String field, {bool required = true}) {
  final v = m[field];
  if (v is String && v.trim().isNotEmpty) return v.trim();
  if (!required && (v == null || v is String)) return '';
  throw SourceResultException(
    t('field "{field}" is missing or is not text', {'field': field}),
  );
}

Map _object(Object? raw) =>
    raw is Map ? raw : (throw SourceResultException(t('expected an object')));

List<Map> _list(Object? raw, int max) {
  if (raw is! List) throw SourceResultException(t('expected a list'));
  if (raw.length > max) {
    throw SourceResultException(
      t('list with more than {max} items', {'max': max}),
    );
  }
  return [for (final item in raw) _object(item)];
}

/// A cover only counts if it comes from a declared origin; otherwise the
/// novel gets no cover.
String _cover(Map m, List<String> origins) {
  final url = _text(m, 'coverUrl', required: false);
  return inOrigins(url, origins) ? url : '';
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
  if (!inOrigins(latest, origins)) {
    throw SourceResultException(
      t('latestChapterUrl outside the origins of the source'),
    );
  }
  final url = _text(m, 'url', required: false);
  return NovelInfo(
    key,
    title,
    _cover(m, origins),
    latest,
    lockedChapters: {
      for (final c in checkChapters(
        _list(m['lockedChapters'] ?? const [], 100),
        origins,
      ))
        c.url: c.title,
    },
    author: _text(m, 'author', required: false),
    status: _text(m, 'status', required: false),
    synopsis: _text(m, 'synopsis', required: false),
    url: inOrigins(url, origins) ? url : '',
  );
}

/// Chapters in ascending order, with an absolute, stable URL from the source
/// itself.
/// How many chapters a list can have and still be checked right here; a
/// longer one goes to another isolate (20,000 addresses take a while on a
/// phone, and the screen would wait).
const _checkHere = 2000;

/// Runs [check] on another isolate, in the app's language (an isolate starts
/// with none of the app's state, the language included).
Future<T> _apart<T>(T Function() check) {
  final lang = appLang;
  return Isolate.run(() {
    applyLanguage(lang);
    return check();
  });
}

/// [checkChapters], on another isolate for a long list.
FutureOr<List<ChapterRef>> checkChaptersApart(
  Object? raw,
  List<String> origins,
) => raw is List && raw.length > _checkHere
    ? _apart(() => checkChapters(raw, origins))
    : checkChapters(raw, origins);

/// [checkChapterPage], on another isolate for a long piece (a list worked out
/// whole from the novel's page comes as one).
FutureOr<
  ({int steps, int first, int? total, bool guessed, List<ChapterRef> chapters})
>
checkChapterPageApart(Object? raw, List<String> origins) =>
    raw is Map &&
        raw['chapters'] is List &&
        (raw['chapters'] as List).length > _checkHere
    ? _apart(() => checkChapterPage(raw, origins))
    : checkChapterPage(raw, origins);

List<ChapterRef> checkChapters(Object? raw, List<String> origins) {
  final seen = <String>{};
  return [
    for (final m in _list(raw, maxChapters))
      () {
        final url = _text(m, 'url');
        if (!inOrigins(url, origins)) {
          throw SourceResultException(
            t('chapter url outside the origins: {url}', {'url': url}),
          );
        }
        if (!seen.add(url)) {
          throw SourceResultException(
            t('repeated chapter url: {url}', {'url': url}),
          );
        }
        return ChapterRef(_text(m, 'title'), url, date: _date(m['date']));
      }(),
  ];
}

/// One piece of a chapter list, from the optional `chapterPage` operation:
/// `{ steps, first, chapters, total, guessed }`. [steps] is how many pieces
/// there are, `first` the number (1 = the oldest) of the piece's first chapter.
({int steps, int first, int? total, bool guessed, List<ChapterRef> chapters})
checkChapterPage(Object? raw, List<String> origins) {
  final m = _object(raw);
  int number(String field, {bool optional = false}) {
    final v = m[field];
    if (v == null && optional) return 0;
    if (v is! int || v < 1 || v > maxChapters) {
      throw SourceResultException(
        t('field "{field}" is missing or is not a number', {'field': field}),
      );
    }
    return v;
  }

  final total = number('total', optional: true);
  return (
    steps: number('steps'),
    first: number('first'),
    total: total == 0 ? null : total,
    guessed: m['guessed'] == true,
    chapters: checkChapters(m['chapters'], origins),
  );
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
    throw SourceResultException(
      t('field "{field}" is missing or is not text', {'field': 'text'}),
    );
  }
  if (text.trim().isEmpty) {
    throw SourceResultException(t('chapter came empty'));
  }
  if (utf8.encode(text).length > maxChapterBytes) {
    throw SourceResultException(t('chapter is too large (over 2 MB)'));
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
  if (id.trim().isEmpty || sha256Hex == null) {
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
