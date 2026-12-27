import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'db.dart';
import 'l10n.dart';
import 'source_repo.dart';

const _maxBytes = 1024 * 1024; // repository and script are small text

/// Downloads a text over HTTPS, with a timeout and a maximum size. Redirects
/// are followed here, a few and only to HTTPS: the repository's `.json`
/// carries the scripts' sha256, so none of it may come in the clear.
Future<String> _get(Uri url, http.Client? client, String what) async {
  final own = client == null ? http.Client() : null;
  Future<String> get() async {
    for (var hop = 0; hop < 4; hop++) {
      if (url.scheme != 'https') {
        throw RepoException(t('{what} must come over HTTPS', {'what': what}));
      }
      final r = await (client ?? own!).send(
        http.Request('GET', url)..followRedirects = false,
      );
      final to = r.headers['location'];
      if (to != null &&
          const {301, 302, 303, 307, 308}.contains(r.statusCode)) {
        await r.stream.listen(null).cancel(); // the redirect's body: unread
        url = url.resolve(to);
        continue;
      }
      if (r.statusCode != 200) {
        throw RepoException(
          t('{what} answered HTTP {code}', {
            'what': what,
            'code': r.statusCode,
          }),
        );
      }
      final bytes =
          await readUpTo(r.stream, _maxBytes) ??
          (throw RepoException(t('{what} is too large', {'what': what})));
      return utf8.decode(bytes, allowMalformed: true);
    }
    throw RepoException(t('could not download {what}', {'what': what}));
  }

  try {
    return await get().timeout(const Duration(seconds: 20));
  } on RepoException {
    rethrow;
  } on Exception {
    throw RepoException(t('could not download {what}', {'what': what}));
  } finally {
    own?.close();
  }
}

/// "Address" of the sources installed from files on the device.
final fileRepo = Uri.parse('file');

/// Reads a repository `.json` picked on the device. The scripts are looked
/// up by name among the files picked along with it.
Repo parseRepoFile(String json, {Set<String> localNames = const {}}) =>
    parseRepo(
      json,
      Uri.parse('https://file.invalid/shoko.json'),
      localNames: localNames,
    );

/// Downloads and checks a repository's `.json`. Installs nothing.
Future<Repo> fetchRepo(Uri url, {http.Client? client}) async =>
    parseRepo(await _get(url, client, t('the repository')), url);

/// Installs (or updates) the sources of [repo], downloaded from [url]:
/// downloads each script, checks the sha256 and only then saves. Either all
/// go in, or none. Calling this is the owner's confirmation; nothing here
/// runs on its own.
///
/// With [files] (file name -> content), the scripts come from files picked
/// on the device instead of the network; [url] is then [fileRepo].
Future<int> installRepo(
  Db db,
  Repo repo,
  Uri url, {
  http.Client? client,
  Map<String, String>? files,
}) async {
  final current = {for (final s in await db.sources()) s.id: s};
  for (final s in repo.sources) {
    final from = current[s.id]?.repoUrl;
    if (current.containsKey(s.id) && from != url.toString()) {
      throw RepoException(
        t('source {id} is already installed, from {from}', {
          'id': s.id,
          'from': from ?? t('the app itself'),
        }),
      );
    }
  }
  final scripts = <String>[];
  for (final s in repo.sources) {
    final file = s.scriptUrl.pathSegments.last;
    final script = files == null
        ? await _get(
            s.scriptUrl,
            client,
            t('the script of {name}', {'name': s.name}),
          )
        : files[file] ??
              (throw RepoException(
                t('missing file {file} (the script of {name})', {
                  'file': file,
                  'name': s.name,
                }),
              ));
    if (!scriptMatches(script, s.sha256)) {
      throw RepoException(
        t('the script of {name} does not match the sha256 in the repository', {
          'name': s.name,
        }),
      );
    }
    scripts.add(script);
  }
  for (final (i, s) in repo.sources.indexed) {
    await db.saveSource(
      SourceRow(
        id: s.id,
        name: s.name,
        lang: s.lang,
        origins: s.origins,
        version: s.version,
        sha256: s.sha256,
        repoUrl: url.toString(),
      ),
      scripts[i],
    );
  }
  return repo.sources.length;
}

/// New versions of the installed sources, in the repositories they came
/// from. It only lists: [installRepo] is what installs, when the owner
/// confirms. A repository that is down is ignored.
Future<List<RepoSource>> sourceUpdates(Db db, {http.Client? client}) async {
  final installed = [
    for (final s in await db.sources())
      if (s.repoUrl != null) s,
  ];
  final updates = <RepoSource>[];
  for (final url in {for (final s in installed) s.repoUrl!}) {
    if (url == '$fileRepo') continue; // came from a file: nowhere to look
    final Repo repo;
    try {
      repo = await fetchRepo(Uri.parse(url), client: client);
    } on RepoException {
      continue;
    }
    for (final s in repo.sources) {
      final mine = installed.where((i) => i.id == s.id && i.repoUrl == url);
      if (mine.isNotEmpty && s.version > mine.first.version) updates.add(s);
    }
  }
  return updates;
}

/// A source in a single file: the `.js` starts with a header carrying what a
/// repository's `.json` would say.
///
///     // ==ShokoSource==
///     // @id      someone/site-x
///     // @name    Site X
///     // @lang    pt-BR
///     // @version 1
///     // @origin  https://site-x.example
///     // ==/ShokoSource==
///
/// Goes through the same checks as [parseRepo]; the sha256 is the file's.
Repo parseSourceFile(String script, String fileName) {
  final block = RegExp(
    r'==ShokoSource==(.*?)==/ShokoSource==',
    dotAll: true,
  ).firstMatch(script);
  if (block == null) {
    throw RepoException(
      t(
        '{file} has no ==ShokoSource== header (id, name, language, version and sites)',
        {'file': fileName},
      ),
    );
  }
  final fields = <String, List<String>>{};
  for (final m in RegExp(
    r'^\s*//\s*@(\w+)\s+(.+?)\s*$',
    multiLine: true,
  ).allMatches(block.group(1)!)) {
    fields.putIfAbsent(m.group(1)!, () => []).add(m.group(2)!);
  }
  String one(String name) =>
      fields[name]?.first ??
      (throw RepoException(
        t('{file}: @{name} is missing from the header', {
          'file': fileName,
          'name': name,
        }),
      ));
  final version =
      int.tryParse(one('version')) ??
      (throw RepoException(
        t('{file}: @version must be a whole number', {'file': fileName}),
      ));
  return parseRepoFile(
    jsonEncode({
      'name': fileName,
      'sources': [
        {
          'id': one('id'),
          'name': one('name'),
          // One `@lang` line per language the site offers; at least one.
          'lang': one('lang').isEmpty ? null : fields['lang'],
          'version': version,
          'origins': fields['origin'] ?? const <String>[],
          'script': fileName,
          'sha256': sha256.convert(utf8.encode(script)).toString(),
        },
      ],
    }),
    localNames: {fileName},
  );
}
