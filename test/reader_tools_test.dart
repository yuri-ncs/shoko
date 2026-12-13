import 'package:flutter_test/flutter_test.dart';
import 'package:shoko/db.dart';
import 'package:shoko/models.dart';
import 'package:shoko/reader_tools.dart';
import 'package:shoko/reading_timer.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  test('search is literal, ignores case and returns paragraph indices', () {
    expect(
      matchingParagraphs(['First', 'Alice?', 'alice', 'ALICE?'], ' Alice? '),
      [1, 3],
    );
    expect(matchingParagraphs(['First'], '  '), isEmpty);
    expect(minutesLeft(880, .25), 3);
    expect(minutesLeft(880, 1), 0);
  });

  testWidgets('timer transfers to the next chapter and can be cancelled', (
    tester,
  ) async {
    final timer = ReadingTimer();
    var stopped = 0;
    timer.onElapsed = () => fail('old chapter');
    timer.select(ReadingLimit.minutes15);
    await tester.pump(Duration(minutes: 12));
    expect(timer.stopAtEnd(), isFalse);
    timer.onElapsed = () => stopped++;
    await tester.pump(Duration(minutes: 3));
    expect(stopped, 1);
    timer.select(ReadingLimit.minutes30);
    timer.select(ReadingLimit.chapter);
    expect(timer.stopAtEnd(), isTrue);
    expect(timer.stopAtEnd(), isFalse);
    await tester.pump(Duration(hours: 1));
    expect(stopped, 1);
    timer.dispose();
  });

  group('local library', () {
    late Db db;
    late int id;
    setUp(() async {
      db = await Db.open(
        path: inMemoryDatabasePath,
        factory: databaseFactoryFfiNoIsolate,
      );
      id = await db.addNovel(
        const NovelInfo('slug', 'Book', '', ''),
        [for (var i = 1; i <= 6; i++) ChapterRef('Chapter $i', 'book/$i')],
        DateTime.now(),
        source: 'local-book',
      );
    });
    tearDown(() => db.close());

    test(
      'a period ranks chapters by last opening and retains global totals',
      () async {
        final start = DateTime(2026, 1, 1);
        final end = DateTime(2026, 2, 1);
        final other = await db.addNovel(
          const NovelInfo('other', 'Second', '', ''),
          [const ChapterRef('Opening', 'other/1')],
          start,
        );
        await db.addHistory(id, 1, 'Before', DateTime(2025, 12, 31, 23, 59));
        await db.addHistory(id, 2, 'First', start);
        await db.addHistory(id, 3, 'Second', start);
        await db.addHistory(id, 4, 'After', end);
        await db.addHistory(other, 1, 'Opening', DateTime(2026, 1, 31, 23, 59));
        final january = await db.readingStats(from: start, until: end);
        expect(january.days, {'2026-01-01': 2, '2026-01-31': 1});
        expect(january.top.map((b) => b.chapters), [2, 1]);
        expect(january.top.first.id, id);
        expect(january.books, 2);
        expect(january.chapters, 5);
        await db.addHistory(id, 2, 'First', end);
        final updated = await db.readingStats(from: start, until: end);
        expect(updated.days['2026-01-01'], 1);
        expect(updated.top.first.id, other);
        expect(updated.chapters, 5);
        await db.clearHistory();
        expect((await db.readingStats()).top, isEmpty);
      },
    );

    test(
      'book overrides survive reopening and do not change the global value',
      () async {
        await db.setSetting(readerGesturesKey, '1');
        final novel = await db.novel(id);
        final prefs = await BookPreferences.load(db, novel);
        await prefs.enable(true);
        await prefs.set(readerGesturesKey, '2');
        final opened = await BookPreferences.load(db, novel);
        expect(await opened.get(readerGesturesKey), '2');
        expect(await db.getSetting(readerGesturesKey), '1');
        await opened.enable(false);
        expect(await opened.get(readerGesturesKey), '1');
      },
    );

    test(
      'cleanup preserves imported originals and stats count rereads once',
      () async {
        final first = (await db.chapter(id, 1))!;
        await db.saveContent(first.id, 'Book text');
        await db.setPointer(id, 6);
        for (var i = 0; i < 2; i++) {
          await db.addHistory(id, 1, 'Chapter 1', DateTime.now());
        }
        final stats = await db.readingStats();
        expect([stats.books, stats.chapters, stats.finished], [1, 1, 1]);
        expect(stats.days.values.single, 1);
        expect(await db.clearReadContent(id), 0);
        expect(await db.clearAllReadContent(), 0);
        expect((await db.chapter(id, 1))!.content, 'Book text');
      },
    );
  });
}
