import 'package:flutter_test/flutter_test.dart';
import 'package:shoko/db.dart';
import 'package:shoko/models.dart';
import 'package:shoko/shelves.dart' show setShelfHidden;
import 'package:shoko/shortcuts.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  late Db db;
  final t0 = DateTime(2026, 11, 1);

  Future<int> add(String slug) => db.addNovel(
    NovelInfo(slug, slug, '', 'https://x.example/$slug/1'),
    [ChapterRef('1', 'https://x.example/$slug/1')],
    t0,
  );

  setUp(
    () async => db = await Db.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    ),
  );
  tearDown(() => db.close());

  test('recent novels: newest first, once each, not hidden', () async {
    final a = await add('a'), b = await add('b'), c = await add('c');
    final d = await add('d'), e = await add('e');
    for (final (i, id) in [a, b, a, c, d, e].indexed) {
      await db.addHistory(id, 1 + i, 'ch', t0.add(Duration(minutes: i)));
    }
    await db.setShelf([d], 'Secret');
    await setShelfHidden(db, 'Secret', true);
    final recent = await recentNovels(db);
    expect(recent.map((n) => n.title), ['e', 'c', 'a']);
  });

  test('a shortcut handed over twice at once opens once', () {
    final once = ShortcutOnce();
    final t0 = DateTime(2026, 11, 29, 4);
    expect(once.first('continue:2', t0), isTrue);
    expect(
      once.first('continue:2', t0.add(const Duration(milliseconds: 300))),
      isFalse,
    );
    expect(
      once.first('continue:7', t0.add(const Duration(milliseconds: 400))),
      isTrue,
    );
    expect(
      once.first('continue:7', t0.add(const Duration(seconds: 5))),
      isTrue,
    );
  });
}
