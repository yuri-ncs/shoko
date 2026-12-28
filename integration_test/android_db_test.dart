import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:shoko/db.dart';
import 'package:shoko/models.dart';
import 'package:sqflite/sqflite.dart';

/// What only Android's SQLite does, which test/ (desktop SQLite through ffi)
/// can't see. Runs on a phone or emulator, before every APK:
/// `flutter test integration_test -d <device>`.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  late String path;
  late Db db;
  late int id;

  setUp(() async {
    path = p.join(await getDatabasesPath(), 'android_db_test.db');
    await deleteDatabase(path);
    db = await Db.open(path: path);
    id = await db.addNovel(
      const NovelInfo('n', 'Novel', '', 'https://example.com/n/2000'),
      [
        for (var i = 1; i <= 2000; i++)
          ChapterRef('Chapter $i', 'https://example.com/n/$i'),
      ],
      DateTime(2026),
    );
  });
  tearDown(() => db.close());

  test(
    'UI and worker can compete for the update interval without blocking SQLite',
    () async {
      final worker = await Db.open(path: path);
      try {
        const key = 'app_update_checked';
        const day = Duration(days: 1);
        for (var i = 0; i < 5; i++) {
          final now = DateTime(2026, 12, 1 + i);
          final results = await Future.wait([
            db.claimInterval(key, now, day),
            worker.claimInterval(key, now, day),
          ]).timeout(const Duration(seconds: 4));
          expect(results, unorderedEquals([true, false]));
        }
      } finally {
        await worker.close();
      }
    },
  );

  // Seen on the emulator (2026-12): a 3 MB cover in the novel's row failed
  // every library listing with "Row too big to fit into CursorWindow".
  // Covers moved to files; one stored before that must not keep the library
  // down, and a small one must survive the move.
  test('covers left in the database by older versions move out on open, and '
      'a big one no longer breaks the library', () async {
    final second = await db.addNovel(
      const NovelInfo('m', 'Small cover', '', 'https://example.com/m/1'),
      const [],
      DateTime(2026),
    );
    await db.close();
    final raw = await openDatabase(path, singleInstance: false);
    await raw.update(
      'novels',
      {'cover': Uint8List(3 * 1024 * 1024)},
      where: 'id = ?',
      whereArgs: [id],
    );
    await raw.update(
      'novels',
      {'cover': Uint8List.fromList(List.filled(50000, 7))},
      where: 'id = ?',
      whereArgs: [second],
    );
    await raw.close();

    db = await Db.open(path: path);
    final covers = {
      for (final n in await db.novels()) n.id: n.cover?.lengthSync(),
    };
    expect(covers, {id: null, second: 50000});
  });

  test('a big cover is kept, and the library still lists', () async {
    await db.saveCover(id, Uint8List(3 * 1024 * 1024));
    expect((await db.novels()).single.cover!.lengthSync(), 3 * 1024 * 1024);
  });

  test('a selection past 999 values goes through', () async {
    // SQLite on Android 11 and older takes at most 999 values per statement.
    final all = [for (var i = 1; i <= 2000; i++) i];
    await db.markChapters(id, all, read: true);
    await db.setBookmarked(id, all, true);
    expect(await db.chapterCount(id, filter: 1), 0);
    expect(await db.chapterCount(id, filter: 3), 2000);
  });
}
