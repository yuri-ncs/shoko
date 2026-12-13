import 'package:flutter_test/flutter_test.dart';
import 'package:shoko/db.dart';
import 'package:shoko/models.dart';
import 'package:sqflite_common/sqflite_logger.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// A library at the size the app is built for (300 novels, one with 5,000
/// chapters), with every SQL statement counted. What a screen asks on each
/// return to it must not grow with the library: a query per novel or per
/// chapter shows up here as a count in the hundreds.
void main() {
  sqfliteFfiInit();
  late Db db;
  late int big;
  final sql = <String>[];
  final t0 = DateTime(2026);

  ChapterRef ref(String slug, int i) =>
      ChapterRef('Chapter $i', 'https://example.com/$slug/$i');

  setUpAll(() async {
    db = await Db.open(
      path: inMemoryDatabasePath,
      // Experimental in sqflite: if it changes, only this test needs fixing.
      // ignore: experimental_member_use
      factory: SqfliteDatabaseFactoryLogger(
        databaseFactoryFfi,
        options: SqfliteLoggerOptions(
          log: (e) {
            if (e is SqfliteLoggerSqlEvent) sql.add(e.sql);
          },
        ),
      ),
    );
    for (var n = 0; n < 300; n++) {
      await db.addNovel(
        NovelInfo('n$n', 'Novel $n', '', 'https://example.com/n$n/20'),
        [for (var i = 1; i <= 20; i++) ref('n$n', i)],
        t0,
      );
    }
    big = await db.addNovel(
      const NovelInfo('big', 'Big', '', 'https://example.com/big/5000'),
      [for (var i = 1; i <= 5000; i++) ref('big', i)],
      t0,
    );
  });
  tearDownAll(() => db.close());

  /// How many SQL statements [run] sends.
  Future<int> statements(Future<Object?> Function() run) async {
    sql.clear();
    await run();
    return sql.length;
  }

  test(
    'what screens read on every return is a fixed number of queries',
    () async {
      expect(await statements(db.novels), 1);
      expect(await statements(() => db.recentlyRead(301)), 1);
      expect(await statements(db.shelfCounts), 1);
      expect(await statements(() => db.novel(big)), 1);
      expect(
        await statements(
          () =>
              db.chapterPage(big, filter: 1, desc: true, offset: 0, limit: 200),
        ),
        1,
      );
      expect(await statements(() => db.chapterCount(big, filter: 1)), 1);
    },
  );

  test(
    '"Last read" keeps every novel in its place after a long binge',
    () async {
      final first = (await db.novels()).firstWhere((n) => n.slug == 'n1').id;
      final second = (await db.novels()).firstWhere((n) => n.slug == 'n2').id;
      await db.addHistory(first, 1, 'Chapter 1', t0);
      await db.addHistory(
        second,
        1,
        'Chapter 1',
        t0.add(const Duration(hours: 1)),
      );
      // 400 chapters of one novel: more than the history screen's 300 rows.
      for (var i = 1; i <= 400; i++) {
        await db.addHistory(
          big,
          i,
          'Chapter $i',
          t0.add(Duration(days: 1, minutes: i)),
        );
      }
      final order = [for (final r in await db.recentlyRead(301)) r.id];
      expect(order, [big, second, first]);
    },
  );
}
