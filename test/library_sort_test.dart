import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shoko/db.dart';
import 'package:shoko/library_page.dart';
import 'package:shoko/main.dart' as app;
import 'package:shoko/models.dart';
import 'package:shoko/settings_pages.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  testWidgets('"Recently updated" puts the newest chapters first', (
    tester,
  ) async {
    sqfliteFfiInit();
    await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('shoko-sort-test-');
      final db = app.db = await Db.open(
        path: inMemoryDatabasePath,
        factory: databaseFactoryFfiNoIsolate,
        files: dir,
      );
      addTearDown(() async {
        await db.close();
        await dir.delete(recursive: true);
      });
      // Delta already had its latest release when added to the library.
      await db.addNovel(NovelInfo('Delta', 'Delta', '', 'delta/1'), [
        ChapterRef('Chapter 1', 'delta/1', date: DateTime(2026, 1, 10)),
      ], DateTime(2026, 1, 10));
      // Gamma was detected after Delta, but published a day earlier.
      for (final (title, day) in [
        ('Beta', 5),
        ('Alpha', null),
        ('Gamma', 10),
      ]) {
        String url(int n) => 'https://example.org/$title/$n';
        final id = await db.addNovel(NovelInfo(title, title, '', url(1)), [
          ChapterRef('Chapter 1', url(1)),
        ], DateTime(2026));
        if (day == null) continue;
        await db.appendChapters(
          id,
          [
            ChapterRef(
              'Chapter 2',
              url(2),
              date: title == 'Gamma' ? DateTime(2026, 1, 9) : null,
            ),
          ],
          url(2),
          DateTime(2026, 1, day, 18),
        );
      }
      await db.setSetting(
        libSortKey,
        '${librarySorts.indexOf('Recently updated')}',
      );
      await db.setSetting(libLayoutKey, '2'); // a list: one below the other
    });
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: LibraryPage())),
    );
    for (var i = 0; i < 100 && find.text('Gamma').evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump();
    }
    double top(String title) => tester.getTopLeft(find.text(title)).dy;
    expect(top('Delta'), lessThan(top('Gamma')));
    expect(top('Gamma'), lessThan(top('Beta')));
    expect(top('Beta'), lessThan(top('Alpha')));
    await tester.pumpWidget(const SizedBox());
  });
}
