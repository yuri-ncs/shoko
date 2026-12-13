import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shoko/db.dart';
import 'package:shoko/models.dart';
import 'package:shoko/webdav_backup.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _endpoint = 'https://example.test/dav/reading%20data';
const _passphrase = 'one long independent passphrase';
final _config = WebDavConfig(_endpoint, 'user', 'server secret', _passphrase);
final _now = DateTime(2026);

String _url(int chapter) => 'https://novel.test/book/$chapter';

class _WebDavServer {
  final files = <String, ({Uint8List bytes, String etag})>{};
  final writes = <Map<String, String>>[];
  bool rejectNextWrite = false;
  String? responseValidator;

  http.Client client() => MockClient((request) async {
    expect(request.followRedirects, isFalse);
    expect(request.url.toString(), startsWith('$_endpoint/shoko-'));
    expect(
      request.headers['authorization'],
      'Basic ${base64Encode(utf8.encode('user:server secret'))}',
    );
    final filename = request.url.pathSegments.last;
    final current = files[filename];
    if (request.method == 'GET') {
      return current == null
          ? http.Response('', 404)
          : http.Response.bytes(
              current.bytes,
              200,
              headers: {'etag': responseValidator ?? current.etag},
            );
    }
    expect(request.method, 'PUT');
    writes.add(request.headers);
    if (current == null) {
      expect(request.headers['if-none-match'], '*');
    } else {
      expect(request.headers['if-match'], current.etag);
    }
    if (rejectNextWrite) {
      rejectNextWrite = false;
      return http.Response('', 412);
    }
    files[filename] = (bytes: request.bodyBytes, etag: '"${writes.length}"');
    return http.Response('', current == null ? 201 : 204);
  });
}

void main() {
  sqfliteFfiInit();

  Future<(Db, int)> library(List<int> chapterOrder) async {
    final db = await Db.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
    addTearDown(db.close);
    final id = await db.addNovel(
      NovelInfo('book', 'Title of a private book', '', _url(4)),
      [for (final n in chapterOrder) ChapterRef('Chapter $n', _url(n))],
      _now,
    );
    return (db, id);
  }

  WebDavBackup connection(_WebDavServer server, {WebDavConfig? config}) {
    final client = WebDavBackup(config ?? _config, client: server.client());
    addTearDown(client.close);
    return client;
  }

  test(
    'validates a plain HTTPS folder and preserves escaped path segments',
    () {
      expect(_config.folder.toString(), '$_endpoint/');
      for (final endpoint in [
        'http://example.test/dav',
        'https://user:secret@example.test/dav',
        'https://example.test/dav?secret=token',
        'https://example.test/dav#folder',
      ]) {
        expect(
          () => WebDavConfig(endpoint, '', '', _passphrase),
          throwsFormatException,
        );
      }
    },
  );

  test(
    'uploads authenticated ciphertext and rejects a wrong passphrase or overwrite conflict',
    () async {
      final (db, id) = await library([1, 2, 3, 4]);
      await db.openChapter(id, 2);
      await db.saveScroll(id, 2, .4);
      final server = _WebDavServer();
      final client = connection(server);
      expect(await client.downloadBackup(), isNull);
      await client.uploadBackup(db);
      final original = server.files.values.single;
      expect(
        utf8.decode(original.bytes, allowMalformed: true),
        isNot(contains('private book')),
      );
      final backup = await client.downloadBackup();
      expect(backup?['app'], 'shoko');
      final restored = await Db.open(
        path: inMemoryDatabasePath,
        factory: databaseFactoryFfi,
      );
      addTearDown(restored.close);
      expect(await restored.importData(backup, _now), 1);
      expect((await restored.novels()).single.pointerOffset, .4);

      final wrong = connection(
        server,
        config: WebDavConfig(
          _endpoint,
          'user',
          'server secret',
          'different passphrase',
        ),
      );
      final invalid = isA<WebDavException>().having(
        (e) => e.failure,
        'failure',
        WebDavFailure.invalid,
      );
      await expectLater(wrong.uploadBackup(db), throwsA(invalid));
      expect(server.writes, hasLength(1));

      server.responseValidator = 'W/"1"';
      await expectLater(
        client.uploadBackup(db),
        throwsA(
          isA<WebDavException>().having(
            (e) => e.failure,
            'failure',
            WebDavFailure.noValidator,
          ),
        ),
      );
      server.responseValidator = null;
      server.rejectNextWrite = true;
      await expectLater(
        client.uploadBackup(db),
        throwsA(
          isA<WebDavException>().having(
            (e) => e.failure,
            'failure',
            WebDavFailure.conflict,
          ),
        ),
      );
      expect(server.files.values.single, original);

      original.bytes[original.bytes.length - 1] ^= 1;
      await expectLater(client.downloadBackup(), throwsA(invalid));
    },
  );

  test(
    'merges progress by chapter URL and keeps skipped and locally further chapters',
    () async {
      final (first, firstId) = await library([1, 2, 3, 4]);
      final (second, secondId) = await library([1, 4, 2, 3]);
      await first.openChapter(firstId, 1);
      await first.saveScroll(firstId, 1, .3);
      await first.openChapter(firstId, 3);
      await first.saveScroll(firstId, 3, .6);
      await second.openChapter(secondId, 1);
      await second.saveScroll(secondId, 1, .7);

      final server = _WebDavServer();
      final client = connection(server);
      await client.syncProgress(first);
      await client.syncProgress(second);
      expect((await second.novel(secondId))?.pointerOrd, 4);
      expect((await second.novel(secondId))?.pointerOffset, .6);
      expect(
        [
          for (final ord in [1, 2, 3, 4])
            (await second.chapter(secondId, ord))?.progress,
        ],
        [.7, 0, 0, .6],
      );

      await second.saveScroll(secondId, 4, .8);
      await client.syncProgress(second);
      await client.syncProgress(first);
      expect((await first.novel(firstId))?.pointerOrd, 3);
      expect((await first.novel(firstId))?.pointerOffset, .8);
      expect((await first.chapter(firstId, 1))?.progress, .7);
      expect(server.writes, hasLength(3));
    },
  );
}
