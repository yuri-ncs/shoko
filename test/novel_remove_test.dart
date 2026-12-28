import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shoko/db.dart';
import 'package:shoko/main.dart' as app;
import 'package:shoko/models.dart';
import 'package:shoko/novel_page.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  GoogleFonts.config.allowRuntimeFetching = false;

  late Directory dir;
  var slug = 0;

  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('shoko-remove-test-');
    app.db = await Db.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfiNoIsolate,
      files: dir,
    );
  });
  tearDownAll(() async {
    await app.db.close();
    await dir.delete(recursive: true);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Opens the page of a novel in the library and removes it there.
  Future<int> remove(WidgetTester tester, String source) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    late int id;
    await tester.runAsync(() async {
      id = await app.db.addNovel(
        NovelInfo('x${slug++}', 'Alpha', '', 'https://example.org/1'),
        const [ChapterRef('Chapter 1', 'https://example.org/1')],
        DateTime(2026),
        source: source,
      );
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(builder: (_) => NovelPage(novelId: id)),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await settle(tester);
    await tester.tap(find.byTooltip('Remove from the library'));
    await settle(tester);
    await tester.tap(find.text('Remove'));
    await settle(tester);
    return id;
  }

  Future<NovelRow?> stored(WidgetTester tester, int id) =>
      tester.runAsync<NovelRow?>(() => app.db.novel(id));

  testWidgets('removing keeps the page open; closing it deletes the novel', (
    tester,
  ) async {
    final id = await remove(tester, 'site');
    expect(find.byType(NovelPage), findsOneWidget);
    expect(find.byTooltip('Add to the library'), findsOneWidget);
    expect((await stored(tester, id))!.inLibrary, isFalse);

    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await settle(tester);
    expect(await stored(tester, id), isNull);
  });

  testWidgets('added back on the same page, it stays when the page closes', (
    tester,
  ) async {
    final id = await remove(tester, 'site');
    await tester.runAsync(() => app.db.addToLibrary(id));
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await settle(tester);
    expect((await stored(tester, id))!.inLibrary, isTrue);
  });

  testWidgets('an imported book is deleted and its page closes', (
    tester,
  ) async {
    final id = await remove(tester, 'local-cbz');
    expect(find.byType(NovelPage), findsNothing);
    expect(await stored(tester, id), isNull);
  });
}
