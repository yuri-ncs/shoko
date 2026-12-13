import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shoko/db.dart';
import 'package:shoko/l10n.dart';
import 'package:shoko/models.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The schema as it was in version 9, before sources.
const _v9 = [
  '''CREATE TABLE novels(id INTEGER PRIMARY KEY, slug TEXT NOT NULL UNIQUE, title TEXT NOT NULL,
  cover_url TEXT NOT NULL, latest_url TEXT NOT NULL, pointer_ord INTEGER NOT NULL DEFAULT 0,
  pointer_offset REAL NOT NULL DEFAULT 0, checked_at INTEGER, cover BLOB,
  notify INTEGER NOT NULL DEFAULT 1, shelf TEXT NOT NULL DEFAULT 'Lendo',
  pointer_done INTEGER NOT NULL DEFAULT 1, author TEXT NOT NULL DEFAULT '',
  status TEXT NOT NULL DEFAULT '', synopsis TEXT NOT NULL DEFAULT '')''',
  '''CREATE TABLE chapters(id INTEGER PRIMARY KEY, novel_id INTEGER NOT NULL, ord INTEGER NOT NULL,
  title TEXT NOT NULL, url TEXT NOT NULL, content TEXT, translated TEXT, added_at INTEGER,
  UNIQUE(novel_id, ord), UNIQUE(novel_id, url))''',
  'CREATE TABLE settings(key TEXT PRIMARY KEY, value TEXT NOT NULL)',
  '''CREATE TABLE events(id INTEGER PRIMARY KEY, novel_id INTEGER, kind TEXT NOT NULL,
  title TEXT NOT NULL, body TEXT NOT NULL, created_at INTEGER NOT NULL,
  read INTEGER NOT NULL DEFAULT 0)''',
  '''CREATE TABLE history(id INTEGER PRIMARY KEY, novel_id INTEGER NOT NULL, ord INTEGER NOT NULL,
  title TEXT NOT NULL, read_at INTEGER NOT NULL, UNIQUE(novel_id, ord))''',
  '''CREATE TABLE logs(id INTEGER PRIMARY KEY, at INTEGER NOT NULL, level TEXT NOT NULL,
  source TEXT NOT NULL, message TEXT NOT NULL)''',
  'CREATE INDEX logs_at ON logs(at)',
];

void main() {
  sqfliteFfiInit();

  test('version 9 database opens in the new one losing nothing', () async {
    final dir = await Directory.systemTemp.createTemp('shoko-mig');
    final path = '${dir.path}/shoko.db';
    addTearDown(() => dir.delete(recursive: true));

    final old = await databaseFactoryFfi.openDatabase(path);
    for (final sql in _v9) {
      await old.execute(sql);
    }
    await old.insert('novels', {
      'id': 7,
      'slug': 'old-novel',
      'title': 'Old Novel',
      'cover_url': 'https://freewebnovel.com/c.jpg',
      'latest_url': 'https://freewebnovel.com/novel/old-novel/chapter-3',
      'pointer_ord': 2,
      'pointer_offset': .38,
      'pointer_done': 0,
      'notify': 2,
      'shelf': 'Favorites',
      'author': 'Author',
      'cover': Uint8List.fromList([1, 2, 3]),
    });
    for (var n = 1; n <= 3; n++) {
      await old.insert('chapters', {
        'novel_id': 7,
        'ord': n,
        'title': 'C$n',
        'url': 'https://freewebnovel.com/novel/old-novel/chapter-$n',
        'content': n == 2 ? 'stored text' : null,
        'translated': n == 2 ? 'stored translation' : null,
      });
    }
    await old.insert('settings', {'key': 'app_theme', 'value': 'light'});
    await old.insert('history', {
      'novel_id': 7,
      'ord': 2,
      'title': 'C2',
      'read_at': 1000,
    });
    await old.execute('PRAGMA user_version = 9');
    await old.close();

    final db = await Db.open(path: path, factory: databaseFactoryFfi);
    addTearDown(db.close);

    final n = (await db.novels()).single;
    expect(n.id, 7); // chapters, history and notifications point to this id
    expect(n.source, 'freewebnovel');
    expect(n.url, '');
    expect(
      n.inLibrary,
      isTrue,
    ); // v12: everything that already existed is in the library // v11: old novels do not have the address stored yet
    expect(
      [n.slug, n.title, n.pointerOrd, n.pointerOffset, n.pointerDone],
      ['old-novel', 'Old Novel', 2, .38, false],
    );
    expect([n.notifyLevel, n.shelf, n.author], [2, 'Favorites', 'Author']);
    // v21: the cover left the database for a file next to the chapters.
    expect(n.cover!.readAsBytesSync(), [1, 2, 3]);
    expect(n.cover!.parent.path, '${db.files.path}/7');
    expect((await db.history()).single.cover!.path, n.cover!.path);
    expect([n.total, n.downloaded, n.unread], [3, 1, 2]);
    final c2 = (await db.chapter(7, 2))!;
    expect([c2.content, c2.translated], ['stored text', 'stored translation']);
    // v15: the text left the database for one compressed file per
    // chapter; still readable, and the file is smaller than the raw text.
    final file = File('${db.files.path}/7/${c2.id}.gz');
    final translated = File('${db.files.path}/7/${c2.id}.pt.gz');
    expect([file.existsSync(), translated.existsSync()], [true, true]);
    expect(utf8.decode(gzip.decode(file.readAsBytesSync())), 'stored text');
    expect(await db.textStillInDatabase(), 0);
    expect(await db.getSetting('app_theme'), 'light');
    expect((await db.history()).single.ord, 2);

    // The app carries no source of its own any more: the one old versions
    // created is gone, and the novel keeps the id it came with.
    expect(await db.sources(), isEmpty);

    // Same slug can exist in another source; repeating it in one is a no-op.
    const info = NovelInfo('old-novel', 'Namesake', '', 'https://x.example/c1');
    final other = await db.addNovel(
      info,
      const [ChapterRef('C1', 'https://x.example/c1')],
      DateTime(2026),
      source: 'someone/site-x',
    );
    expect(other, isNot(7));
    expect(
      await db.addNovel(
        info,
        const [],
        DateTime(2026),
        source: 'someone/site-x',
      ),
      other,
    );
    expect(await db.addNovel(info, const [], DateTime(2026)), 7);
    expect((await db.novels()).length, 2);

    // v20: Home's count of new chapters reads only its own index.
    final raw = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    addTearDown(raw.close);
    final plan = await raw.rawQuery(
      'EXPLAIN QUERY PLAN SELECT COUNT(*) FROM chapters c, novels n '
      'WHERE n.id = 7 AND c.novel_id = n.id AND c.ord > n.pointer_ord '
      'AND c.added_at IS NOT NULL AND c.progress IS NULL',
    );
    expect(plan.map((r) => r['detail']).join(' '), contains('chapters_fresh'));
    // v21: nothing is left in the old cover column.
    final leftover = await raw.rawQuery(
      'SELECT COUNT(*) AS n FROM novels WHERE cover IS NOT NULL',
    );
    expect(leftover.single['n'], 0);
  });

  test('version 21 drops a stored cover too big for Android to read back, '
      'instead of moving it', () async {
    final dir = await Directory.systemTemp.createTemp('shoko-mig21');
    final path = '${dir.path}/shoko.db';
    addTearDown(() => dir.delete(recursive: true));
    final old = await databaseFactoryFfi.openDatabase(path);
    for (final sql in _v9) {
      await old.execute(sql);
    }
    for (final (id, size) in [(7, 3), (8, 2 * 1024 * 1024)]) {
      await old.insert('novels', {
        'id': id,
        'slug': 'novel-$id',
        'title': 'Novel $id',
        'cover_url': 'https://example.com/$id.jpg',
        'latest_url': 'https://example.com/$id/1',
        'cover': Uint8List(size),
      });
    }
    await old.setVersion(9);
    await old.close();

    final db = await Db.open(path: path, factory: databaseFactoryFfi);
    addTearDown(db.close);
    // On a phone, reading that row back failed every library listing; the
    // Library downloads it again.
    expect(
      {for (final n in await db.novels()) n.id: n.cover?.lengthSync()},
      {7: 3, 8: null},
    );
  });

  test('version 16 renames the values stored in Portuguese', () async {
    final dir = await Directory.systemTemp.createTemp('shoko-mig16');
    final path = '${dir.path}/shoko.db';
    addTearDown(() => dir.delete(recursive: true));
    await File('$path.capitulos/7/1.gz').create(recursive: true);

    final old = await databaseFactoryFfi.openDatabase(path);
    for (final sql in _v9) {
      await old.execute(sql);
    }
    for (final (id, shelf) in [
      (7, 'Lendo'),
      (8, 'Concluídos'),
      (9, 'Isekai'),
    ]) {
      await old.insert('novels', {
        'id': id,
        'slug': 'novel-$id',
        'title': 'Novel $id',
        'cover_url': '',
        'latest_url': 'https://freewebnovel.com/novel/novel-$id/chapter-1',
        'shelf': shelf,
      });
    }
    await old.insert('logs', {
      'at': 1,
      'level': 'ERRO',
      'source': 'Download',
      'message': 'failed',
    });
    for (final e in {
      'reader_theme': 'Sépia',
      'app_accent': 'Âmbar',
      'app_icon': 'Marcador',
      'add_shelf': 'Planejo',
      'hidden_shelves': '["Concluídos","Isekai"]',
    }.entries) {
      await old.insert('settings', {'key': e.key, 'value': e.value});
    }
    await old.setVersion(9);
    await old.close();

    final db = await Db.open(path: path, factory: databaseFactoryFfi);
    addTearDown(db.close);

    expect(
      {for (final n in await db.novels()) n.id: n.shelf},
      {7: readingShelf, 8: finishedShelf, 9: 'Isekai'},
    );
    expect((await db.logs(level: logError)).single.message, 'failed');
    expect(await db.getSetting('reader_theme'), 'Sepia');
    expect(await db.getSetting('app_accent'), 'Amber');
    expect(await db.getSetting('app_icon'), 'Bookmark');
    expect(await db.getSetting(reapplyIconKey), '1');
    expect(await db.getSetting('add_shelf'), plannedShelf);
    expect(await db.getSetting('hidden_shelves'), '["Finished","Isekai"]');
    // The chapter files folder follows the new name, with what was in it.
    expect(File('$path.chapters/7/1.gz').existsSync(), isTrue);
    expect(Directory('$path.capitulos').existsSync(), isFalse);
  });
}
