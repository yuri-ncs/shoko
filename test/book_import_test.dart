import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shoko/book_import.dart';
import 'package:shoko/db.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  late Db db;
  late Directory files;

  setUp(() async {
    files = await Directory.systemTemp.createTemp('shoko-import-test');
    db = await Db.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfi,
      files: Directory('${files.path}/downloads'),
    );
  });

  tearDown(() async {
    await db.close();
    await files.delete(recursive: true);
  });

  File zip(String name, Map<String, List<int>> entries) {
    final archive = Archive();
    for (final entry in entries.entries) {
      archive.add(ArchiveFile(entry.key, entry.value.length, entry.value));
    }
    return File('${files.path}/$name')
      ..writeAsBytesSync(ZipEncoder().encode(archive));
  }

  test(
    'TXT import normalizes line breaks and reuses the same library item',
    () async {
      final file = File('${files.path}/Example.txt')
        ..writeAsStringSync('Um\r\n\r\nDois');
      final id = await importLocalBook(db, file, 'Example.txt');
      expect((await db.novel(id))?.source, localBookSource);
      expect((await db.novel(id))?.title, 'Example');
      expect((await db.novel(id))?.inLibrary, isTrue);
      expect((await db.chapter(id, 1))?.content, 'Um\n\nDois');
      await db.setPointer(id, 1);
      await db.saveScroll(id, 1, .45);
      expect(await importLocalBook(db, file, 'Renamed.txt'), id);
      expect((await db.novel(id))?.pointerOffset, .45);
    },
  );

  test(
    'EPUB import follows the spine and preserves paragraphs and metadata',
    () async {
      final entries = {
        'META-INF/container.xml': '''
<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles><rootfile full-path="OEBPS/Book.opf"/></rootfiles>
</container>''',
        'OEBPS/Book.opf': '''
<package xmlns="http://www.idpf.org/2007/opf" xmlns:dc="http://purl.org/dc/elements/1.1/">
  <metadata><dc:title>A Book</dc:title><dc:creator>An Author</dc:creator></metadata>
  <manifest>
    <item id="a" href="A.xhtml" media-type="application/xhtml+xml"/>
    <item id="b" href="Text/B%20File.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine><itemref idref="b"/><itemref idref="a"/></spine>
</package>''',
        'OEBPS/A.xhtml':
            '<html><body><h1>After</h1><p>Last page</p></body></html>',
        'OEBPS/Text/B File.xhtml': '''
<html><body><h1>Before</h1><p>The <em>first</em> paragraph.</p>
<script>ignored()</script><p>Second &amp; last.<br/>Next line.</p></body></html>''',
      };
      final file = zip(
        'example.epub',
        entries.map((k, v) => MapEntry(k, utf8.encode(v))),
      );
      final id = await importLocalBook(db, file, 'example.epub');
      expect((await db.novel(id))?.title, 'A Book');
      expect((await db.novel(id))?.author, 'An Author');
      expect((await db.chapter(id, 1))?.title, 'Before');
      expect(
        (await db.chapter(id, 1))?.content,
        'Before\n\nThe first paragraph.\n\nSecond & last.\nNext line.',
      );
      expect((await db.chapter(id, 2))?.title, 'After');
    },
  );

  test(
    'CBZ restores images in natural order without replacing saved progress',
    () async {
      final comic = zip('Comic.cbz', {
        'page10.JPG': [10],
        '__MACOSX/ignored.jpg': [99],
        'page2.JPG': [2],
        'page1.JPG': [1],
      });
      final id = await importLocalBook(db, comic, 'Comic.cbz');
      final chapter = (await db.chapter(id, 1))!;
      final pages = db.storedPages(chapter)!;
      expect(
        [for (final page in pages) page.readAsBytesSync().single],
        [1, 2, 10],
      );
      await db.setPointer(id, 1);
      await db.saveScroll(id, 1, .25);
      final data = await db.exportData(content: true);

      final restored = await Db.open(
        path: inMemoryDatabasePath,
        factory: databaseFactoryFfi,
        files: Directory('${files.path}/restored'),
      );
      addTearDown(restored.close);
      await restored.importData(data, DateTime(2026));
      final restoredId = (await restored.novels()).single.id;
      expect((await restored.novel(restoredId))!.downloaded, 1);
      expect(await importLocalBook(restored, comic, 'Comic.cbz'), restoredId);
      expect((await restored.novel(restoredId))?.source, localComicSource);
      expect((await restored.novel(restoredId))?.pointerOffset, .25);
      final restoredChapter = (await restored.chapter(restoredId, 1))!;
      final restoredPages = restored.storedPages(restoredChapter)!;
      expect(
        [for (final page in restoredPages) page.readAsBytesSync().single],
        [1, 2, 10],
      );
    },
  );

  test('CBZ refuses oversized declared entries before importing', () async {
    final comic = zip('Large.cbz', {
      'page1.jpg': Uint8List(24 * 1024 * 1024 + 1),
    });
    await expectLater(importLocalBook(db, comic, 'Large.cbz'), throwsException);
    expect((await db.exportData())['novels'], isEmpty);
  });
}
