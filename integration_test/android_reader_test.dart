import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shoko/db.dart';
import 'package:shoko/book_import.dart';
import 'package:shoko/manga_ocr.dart';
import 'package:shoko/l10n.dart';
import 'package:shoko/main.dart' as app;
import 'package:shoko/models.dart';
import 'package:shoko/reader_page.dart';
import 'package:shoko/settings_pages.dart' show readerBrightnessKey;
import 'package:sqflite/sqflite.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Latin text on a locally rendered page is recognized on Android',
    (tester) async {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder)
        ..drawColor(const Color(0xffffffff), ui.BlendMode.src);
      final text = TextPainter(
        text: const TextSpan(
          text: 'SHOKO READER',
          style: TextStyle(
            color: Color(0xff000000),
            fontFamily: 'sans-serif',
            fontSize: 72,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      text.paint(canvas, const Offset(60, 55));
      final picture = recorder.endRecording();
      final image = await picture.toImage(900, 230);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      text.dispose();
      image.dispose();
      picture.dispose();
      expect(
        (await recognizeMangaPage(bytes!.buffer.asUint8List())).toUpperCase(),
        contains('READER'),
      );
    },
  );

  testWidgets('auto-scroll reads a short chapter before an offline failure', (
    tester,
  ) async {
    final db = app.db = await Db.open(path: inMemoryDatabasePath);
    addTearDown(db.close);
    final id = await db.addNovel(
      const NovelInfo('offline', 'Novel', '', 'https://example.com/n'),
      const [
        ChapterRef('One', 'https://example.com/1'),
        ChapterRef('Two', 'https://example.com/2'),
      ],
      DateTime(2026),
    );
    await db.saveContent((await db.chapter(id, 1))!.id, 'A short chapter.');
    await db.setSetting(readerBrightnessKey, '0.4');
    await tester.pumpWidget(
      MaterialApp(home: ReaderPage(novelId: id, ord: 1, autoScroll: true)),
    );

    Future<void> waitFor(String label) async {
      for (var i = 0; i < 150 && find.text(label).evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text(label), findsOneWidget);
    }

    await waitFor(t('NEXT'));
    await tester.pump(const Duration(milliseconds: 500));
    expect((await db.chapter(id, 1))!.progress, isNot(1));
    expect(tester.widget<ReaderPage>(find.byType(ReaderPage)).ord, 1);
    await waitFor(t('Try again'));
    await tester.pumpAndSettle();
    expect((await db.chapter(id, 1))!.progress, 1);
    expect(tester.widget<ReaderPage>(find.byType(ReaderPage)).ord, 2);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));

    final dir = await Directory.systemTemp.createTemp('shoko_reader_test');
    addTearDown(() => dir.delete(recursive: true));
    final file = await File(
      '${dir.path}/test.txt',
    ).writeAsString('Reading from a local file.');
    final local = await importLocalBook(db, file, 'test.txt');
    await tester.pumpWidget(
      MaterialApp(home: ReaderPage(novelId: local, ord: 1)),
    );
    await waitFor(t("You're caught up"));
    await tester.tap(find.text('Aa').first);
    await tester.pumpAndSettle();
    expect(find.text(t('Sleep timer')), findsOneWidget);
    await tester.tap(find.text(t('Find in chapter')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'local file');
    await tester.pumpAndSettle();
    expect(find.byType(ListTile), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 500));
  });
}
