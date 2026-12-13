import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as im;
import 'package:material_ui/material_ui.dart';
import 'package:shoko/db.dart';
import 'package:shoko/main.dart' as app;
import 'package:shoko/manga_image.dart';
import 'package:shoko/manga_ocr.dart';
import 'package:shoko/manga_reader_page.dart';
import 'package:shoko/manga_settings.dart';
import 'package:shoko/models.dart';
import 'package:shoko/page_images.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

class _Wakelock extends WakelockPlusWindowsPlugin {
  @override
  Future<void> toggle({required bool enable}) async {}
}

im.Image _page() {
  final page = im.Image(width: 80, height: 120, numChannels: 4);
  im.fill(page, color: im.ColorRgba8(255, 255, 255, 255));
  im.fillRect(
    page,
    x1: 8,
    y1: 10,
    x2: 69,
    y2: 111,
    color: im.ColorRgba8(90, 80, 70, 255),
  );
  return page;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('sideTurn: the outer thirds turn the page, the middle does not', () {
    // Right to left (manga): the left side moves the story on.
    expect(sideTurn(10, 300, rtl: true), 1);
    expect(sideTurn(290, 300, rtl: true), -1);
    // Left to right: the other way round.
    expect(sideTurn(10, 300, rtl: false), -1);
    expect(sideTurn(290, 300, rtl: false), 1);
    expect(sideTurn(150, 300, rtl: true), 0);
    expect(sideTurn(150, 0, rtl: true), 0); // no size yet
  });

  test('spreads use reading order and keep the last unpaired page', () {
    expect(mangaUsesSpread(const Size(390, 780)), isFalse);
    expect(mangaUsesSpread(const Size(780, 390)), isTrue);
    expect(mangaUsesSpread(const Size(600, 900)), isTrue);
    expect(mangaSpread(0, 5, 2), [0, 1]);
    expect(mangaSpread(1, 5, 2, rtl: true), [3, 2]);
    expect(mangaSpread(2, 5, 2, rtl: true), [4]);
    expect(mangaSpread(3, 5, 2, rtl: true), isEmpty);
  });

  test('margin crop preserves the image boundary and blank pages', () {
    final original = _page();
    final trimmed = trimMangaMargins(original);
    expect((trimmed.width, trimmed.height), (62, 102));
    expect(trimmed.getPixel(0, 0).r, 90);
    expect(trimmed.getPixel(61, 101).b, 70);
    expect((original.width, original.height), (80, 120));
    im.fill(original, color: im.ColorRgba8(255, 255, 255, 255));
    expect(trimMangaMargins(original), same(original));
  });

  test('image preferences clamp restored values and adjust luminance', () {
    final fromPrefs = MangaImageSettings.fromPrefs({
      mangaCropKey: '1',
      mangaContrastKey: '7',
      mangaSharpnessKey: 'NaN',
      mangaSaturationKey: '0',
    });
    expect(fromPrefs.crop, isTrue);
    expect(fromPrefs.contrast, 1.5);
    expect(fromPrefs.sharpness, 0);
    final gray = fromPrefs.colorMatrix;
    expect(gray.sublist(0, 5), gray.sublist(5, 10));
    expect(gray.sublist(5, 10), gray.sublist(10, 15));
    expect(const MangaImageSettings().hasColorAdjustment, isFalse);
  });

  test('switching preload budgets drops stale speculative pages', () async {
    final started = <int>[];
    final pending = <int, Completer<void>>{};
    final queue = PageQueue(
      count: 30,
      parallel: 1,
      ahead: 4,
      load: (index) {
        started.add(index);
        return (pending[index] = Completer<void>()).future;
      },
    )..focusOn(0);
    queue
      ..configure(parallel: 1, ahead: 0)
      ..focusOn(10, visiblePages: 2);
    expect(started, [0]);
    pending[0]!.complete();
    await pumpEventQueue();
    pending[10]!.complete();
    await pumpEventQueue();
    pending[11]!.complete();
    await pumpEventQueue();
    expect(started, [0, 10, 11]);
    queue.close();
  });

  test('OCR gets a decoded PNG and removes its temporary copy', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('google_mlkit_text_recognizer');
    late File file;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'vision#closeTextRecognizer') return null;
      expect(call.arguments['script'], 0); // Latin
      file = File(call.arguments['imageData']['path'] as String);
      expect(im.decodePng(await file.readAsBytes())!.width, 80);
      return {'text': 'Recognized dialogue', 'blocks': []};
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    expect(
      await recognizeMangaPage(im.encodeJpg(_page())),
      'Recognized dialogue',
    );
    expect(file.existsSync(), isFalse);
    expect(calls, ['vision#startTextRecognizer', 'vision#closeTextRecognizer']);
  });

  testWidgets('downloaded manga keeps the current page when rotating', (
    tester,
  ) async {
    sqfliteFfiInit();
    final lock = wakelockPlusPlatformInstance;
    wakelockPlusPlatformInstance = _Wakelock();
    addTearDown(() => wakelockPlusPlatformInstance = lock);
    final novel = (await tester.runAsync(() async {
      final directory = await Directory.systemTemp.createTemp(
        'shoko-manga-test-',
      );
      app.db = await Db.open(
        path: inMemoryDatabasePath,
        factory: databaseFactoryFfiNoIsolate,
        files: directory,
      );
      addTearDown(() async {
        await app.db.close();
        await directory.delete(recursive: true);
      });
      final novel = await app.db.addNovel(
        const NovelInfo('cbz', 'Local manga', '', 'local-cbz:chapter'),
        [const ChapterRef('Chapter 1', 'local-cbz:chapter')],
        DateTime(2026),
        source: 'local-cbz',
      );
      final chapter = (await app.db.chapter(novel, 1))!;
      final bytes = im.encodePng(_page());
      await app.db.savePages(chapter.id, 5, (_) async => bytes);
      await app.db.setPointer(novel, 1);
      await app.db.saveScroll(novel, 1, .25);
      await app.db.setSetting(mangaModeKey, '1');
      await app.db.setSetting(mangaSpreadsKey, '1');
      return novel;
    }))!;

    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    tester.view.physicalSize = const Size(400, 800);
    await tester.pumpWidget(
      MaterialApp(home: MangaReaderPage(novelId: novel, ord: 1)),
    );
    Finder picture(int number) => find.byWidgetPredicate(
      (widget) => widget is Image && widget.semanticLabel == 'Page $number',
    );
    for (var i = 0; i < 100 && picture(2).evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(picture(2), findsOneWidget);
    expect(find.text('Page 2 of 5'), findsOneWidget);

    tester.view.physicalSize = const Size(800, 400);
    await tester.pump();
    expect(find.text('Pages 1–2 of 5'), findsOneWidget);
    for (var i = 0; i < 100 && picture(1).evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(
      tester.getCenter(picture(1)).dx,
      greaterThan(tester.getCenter(picture(2)).dx),
    );

    tester.view.physicalSize = const Size(400, 800);
    await tester.pump();
    expect(find.text('Page 2 of 5'), findsOneWidget);
    tester.view.physicalSize = const Size(800, 400);
    await tester.pump();
    await tester.tapAt(const Offset(25, 200));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 280));
    expect(find.text('Pages 3–4 of 5'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
