import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shoko/db.dart';
import 'package:shoko/source_install.dart';
import 'package:shoko/source_repo.dart';
import 'package:shoko/sources.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _script = 'registerSource({})';
String _sha(String s) => sha256.convert(utf8.encode(s)).toString();

/// A fake repository with one source; [script] is what the server
/// actually delivers (may not match the announced sha).
MockClient _server({
  String host = 'repo.example',
  int version = 1,
  String announced = _script,
  String script = _script,
  List<String>? log,
}) => MockClient((r) async {
  log?.add(r.url.toString());
  if (r.url.host != host) return http.Response('', 404);
  if (r.url.path == '/shoko.json') {
    return http.Response(
      jsonEncode({
        'name': 'Fontes de teste',
        'sources': [
          {
            'id': 'teste/site-x',
            'name': 'Site X',
            'lang': 'pt-BR',
            'version': version,
            'origins': ['https://site-x.example'],
            'script': 'https://$host/site-x.js',
            'sha256': _sha(announced),
          },
        ],
      }),
      200,
    );
  }
  if (r.url.path == '/site-x.js') return http.Response(script, 200);
  return http.Response('', 404);
});

void main() {
  sqfliteFfiInit();
  final url = Uri.parse('https://repo.example/shoko.json');
  late Db db;
  setUp(
    () async => db = await Db.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfiNoIsolate,
    ),
  );
  tearDown(() => db.close());

  Future<SourceRow> installed() async =>
      (await db.sources()).singleWhere((s) => s.id == 'teste/site-x');

  test('installs: downloads the script, checks sha256, stores in db', () async {
    final client = _server();
    final repo = await fetchRepo(url, client: client);
    expect(await installRepo(db, repo, url, client: client), 1);
    final row = await installed();
    expect([row.name, row.lang, row.version], ['Site X', 'pt-BR', 1]);
    expect(row.origins, ['https://site-x.example']);
    expect(row.repoUrl, url.toString());
    expect(await db.sourceScript(row.id), _script);
  });

  test('rejects a script that does not match the announced sha256', () async {
    final client = _server(script: 'fetch("https://mau.example")');
    final repo = await fetchRepo(url, client: client);
    await expectLater(
      installRepo(db, repo, url, client: client),
      throwsA(isA<RepoException>()),
    );
    expect((await db.sources()).map((s) => s.id), ['freewebnovel']);
  });

  test('rejects an id that came from another repository, naming it', () async {
    final first = _server();
    await installRepo(
      db,
      await fetchRepo(url, client: first),
      url,
      client: first,
    );

    final other = Uri.parse('https://outro.example/shoko.json');
    final log = <String>[];
    final second = _server(host: 'outro.example', version: 9, log: log);
    final repo = await fetchRepo(other, client: second);
    log.clear();
    await expectLater(
      installRepo(db, repo, other, client: second),
      throwsA(
        isA<RepoException>().having(
          (e) => e.message,
          'message',
          contains('repo.example'),
        ),
      ),
    );
    expect(log, isEmpty, reason: 'does not even download the script');
    expect((await installed()).version, 1);
  });

  test('new version shows up but only lands when the owner confirms', () async {
    final v1 = _server();
    await installRepo(db, await fetchRepo(url, client: v1), url, client: v1);
    await db.setSourceEnabled('teste/site-x', false);
    expect(await sourceUpdates(db, client: v1), isEmpty);

    const newer = 'registerSource({v: 2})';
    final v2 = _server(version: 2, announced: newer, script: newer);
    final updates = await sourceUpdates(db, client: v2);
    expect(updates.single.version, 2);
    // Looking does not install anything.
    expect((await installed()).version, 1);
    expect(await db.sourceScript('teste/site-x'), _script);

    // Confirm = install just that source; it stays disabled as it was.
    await installRepo(db, Repo('', updates), url, client: v2);
    final row = await installed();
    expect([row.version, row.enabled], [2, false]);
    expect(await db.sourceScript('teste/site-x'), newer);
  });

  test('repository down or malformed becomes a clear error', () async {
    final down = MockClient((_) async => http.Response('nada', 500));
    await expectLater(
      fetchRepo(url, client: down),
      throwsA(isA<RepoException>()),
    );
    final html = MockClient((_) async => http.Response('<html>', 200));
    await expectLater(
      fetchRepo(url, client: html),
      throwsA(isA<RepoException>()),
    );
    await expectLater(
      fetchRepo(Uri.parse('http://repo.example/shoko.json'), client: html),
      throwsA(isA<RepoException>()),
    );
    // An unreachable repository does not disturb the update lookup.
    final ok = _server();
    await installRepo(db, await fetchRepo(url, client: ok), url, client: ok);
    expect(await sourceUpdates(db, client: down), isEmpty);
  });

  test(
    'a hung source stays disabled and out of the registry until re-enabled',
    () async {
      final client = _server();
      await installRepo(
        db,
        await fetchRepo(url, client: client),
        url,
        client: client,
      );
      await loadSources(db);
      expect(sourceRegistry.byId('teste/site-x'), isNotNull);

      await markStuck(db, await installed());
      await loadSources(db);
      expect(sourceRegistry.byId('teste/site-x'), isNull);
      expect((await installed()).enabled, isFalse);
      expect((await db.logs()).first.message, contains('travou'));

      await markStuck(db, await installed(), stuck: false);
      await loadSources(db);
      expect(sourceRegistry.byId('teste/site-x'), isNotNull);
    },
  );

  test(
    'installing from files: same checks, no network and no updates',
    () async {
      final json = jsonEncode({
        'name': 'Do arquivo',
        'sources': [
          {
            'id': 'teste/site-x',
            'name': 'Site X',
            'lang': 'pt-BR',
            'version': 4,
            'origins': ['https://site-x.example'],
            'script': 'site-x.js',
            'sha256': _sha(_script),
          },
        ],
      });
      final repo = parseRepoFile(json);
      final none = MockClient((_) async => fail('must not use the network'));

      // The .js is missing, or is not what the .json announces: nothing enters.
      await expectLater(
        installRepo(db, repo, fileRepo, client: none, files: {}),
        throwsA(
          isA<RepoException>().having(
            (e) => e.message,
            'm',
            contains('site-x.js'),
          ),
        ),
      );
      await expectLater(
        installRepo(
          db,
          repo,
          fileRepo,
          client: none,
          files: {'site-x.js': 'outro'},
        ),
        throwsA(isA<RepoException>()),
      );
      expect((await db.sources()).length, 1);

      expect(
        await installRepo(
          db,
          repo,
          fileRepo,
          client: none,
          files: {'site-x.js': _script},
        ),
        1,
      );
      final row = await installed();
      expect([row.version, row.repoUrl], [4, 'arquivo']);
      expect(await db.sourceScript(row.id), _script);
      // A file source has nowhere to look for a new version.
      expect(await sourceUpdates(db, client: none), isEmpty);
      // And a repository cannot silently take its place.
      final web = _server();
      await expectLater(
        installRepo(db, await fetchRepo(url, client: web), url, client: web),
        throwsA(isA<RepoException>()),
      );
    },
  );

  test(
    'novel languages: a source in an unchecked language leaves search, not the library',
    () async {
      final client = _server(); // pt-BR source
      await installRepo(
        db,
        await fetchRepo(url, client: client),
        url,
        client: client,
      );
      await loadSources(db);
      expect(sourceRegistry.enabled.map((s) => s.id), [
        'freewebnovel',
        'teste/site-x',
      ]);

      await db.setSetting(contentLangsKey, jsonEncode(['en']));
      await loadSources(db);
      expect(sourceRegistry.enabled.map((s) => s.id), ['freewebnovel']);
      expect(sourceRegistry.byId('teste/site-x'), isNotNull);
    },
  );
}
