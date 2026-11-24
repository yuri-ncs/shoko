import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shoko/db.dart';
import 'package:shoko/freewebnovel.dart';
import 'package:shoko/models.dart';
import 'package:shoko/session.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  Future<bool> blockedWith(int status) async {
    try {
      await fetchHtml(
        Uri.parse(baseUrl),
        client: MockClient((_) async => http.Response('x', status)),
      );
    } on FetchException catch (e) {
      return e.blocked;
    }
    fail('should have thrown');
  }

  test('403 and 503 count as verification; 500 does not', () async {
    expect(await blockedWith(403), isTrue);
    expect(await blockedWith(503), isTrue);
    expect(await blockedWith(500), isFalse);
  });

  test('without an explicit client, uses the global httpClient', () async {
    final before = httpClient;
    addTearDown(() => httpClient = before);
    httpClient = MockClient((_) async => http.Response('pelo global', 200));
    expect(await fetchHtml(Uri.parse(baseUrl)), 'pelo global');
  });

  test('announced browser: empty by default and persisted', () async {
    final db = await Db.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
    addTearDown(db.close);
    expect(await customUserAgent(db), '');
    await setCustomUserAgent(db, 'MeuNavegador/1.0');
    expect(await customUserAgent(db), 'MeuNavegador/1.0');
  });
}
