import 'package:flutter_test/flutter_test.dart';
import 'package:shoko/db.dart';
import 'package:shoko/session.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  test('announced browser: empty by default and persisted', () async {
    final db = await Db.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
    addTearDown(db.close);
    expect(await customUserAgent(db), '');
    await setCustomUserAgent(db, 'MyBrowser/1.0');
    expect(await customUserAgent(db), 'MyBrowser/1.0');
  });
}
