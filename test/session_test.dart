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
    fail('era para lançar');
  }

  test('403 e 503 contam como verificação; 500 não', () async {
    expect(await blockedWith(403), isTrue);
    expect(await blockedWith(503), isTrue);
    expect(await blockedWith(500), isFalse);
  });

  test('sem cliente explícito, usa o httpClient global', () async {
    final before = httpClient;
    addTearDown(() => httpClient = before);
    httpClient = MockClient((_) async => http.Response('pelo global', 200));
    expect(await fetchHtml(Uri.parse(baseUrl)), 'pelo global');
  });

  test('navegador anunciado: vazio por padrão e persistente', () async {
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
