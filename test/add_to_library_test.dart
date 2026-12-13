import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shoko/db.dart';
import 'package:shoko/l10n.dart';
import 'package:shoko/main.dart' as app;
import 'package:shoko/models.dart';
import 'package:shoko/novel_page.dart' show addToLibrary;
import 'package:shoko/settings_pages.dart' show addShelfKey;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  GoogleFonts.config.allowRuntimeFetching = false;
  var slug = 0;

  setUpAll(() async {
    app.db = await Db.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfiNoIsolate,
    );
  });

  /// Opens a search result (a preview) and taps "add" for it, with the
  /// "When adding a novel" setting at [addTo].
  Future<(int, bool? Function())> add(WidgetTester tester, String addTo) async {
    late int id;
    await tester.runAsync(() async {
      id = await app.db.addNovel(
        NovelInfo('s${slug++}', 'Novel $slug', '', 'https://example.com/1'),
        const [],
        DateTime(2026),
        inLibrary: false,
      );
      await app.db.setSetting(addShelfKey, addTo);
    });
    bool? added;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => added = await addToLibrary(context, id),
            child: const Text('add'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('add'));
    return (id, () => added);
  }

  /// Lets the database answer, then draws what changed.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<NovelRow> stored(WidgetTester tester, int id) async =>
      (await tester.runAsync<NovelRow?>(() => app.db.novel(id)))!;

  testWidgets('dismissing "Add to" adds nothing', (tester) async {
    final (id, added) = await add(tester, 'ask');
    await settle(tester);
    expect(find.text(t('Add to')), findsOneWidget);
    await tester.tapAt(const Offset(10, 10)); // outside the sheet
    await settle(tester);
    expect(added(), isFalse);
    expect((await stored(tester, id)).inLibrary, isFalse);
  });

  testWidgets('a category that no longer exists sends the novel to Reading', (
    tester,
  ) async {
    final (id, added) = await add(tester, 'Deleted long ago');
    await settle(tester);
    expect(added(), isTrue);
    final novel = await stored(tester, id);
    expect((novel.inLibrary, novel.shelf), (true, readingShelf));
  });
}
