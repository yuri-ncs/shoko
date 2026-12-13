import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shoko/db.dart';
import 'package:shoko/main.dart' as app;
import 'package:shoko/models.dart';
import 'package:shoko/l10n.dart';
import 'package:shoko/reader_page.dart';
import 'package:shoko/reading_timer.dart';
import 'package:shoko/settings_pages.dart'
    show
        NovelReaderSettingsPage,
        readerIndentKey,
        readerParagraphKey,
        readerBrightnessKey;
import 'package:shoko/translator.dart';
import 'package:shoko/theme.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// Keeps the wakelock's state instead of asking the system.
class _Wakelock extends WakelockPlusWindowsPlugin {
  bool on = false;

  @override
  Future<void> toggle({required bool enable}) async => on = enable;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  final lock = _Wakelock();
  final voice = <String>[]; // methods called on the text-to-speech plugin
  late int novelId;

  setUpAll(() async {
    wakelockPlusPlatformInstance = lock;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('flutter_tts'), (
          call,
        ) async {
          voice.add(call.method);
          return 1;
        });
    app.db = await Db.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfiNoIsolate,
    );
    novelId = await app.db.addNovel(
      const NovelInfo('n', 'Novel', '', 'https://example.com/n/2'),
      [
        const ChapterRef('Chapter 1', 'https://example.com/n/1'),
        const ChapterRef('Chapter 2', 'https://example.com/n/2'),
      ],
      DateTime(2026),
    );
    for (final c in await app.db.chapters(novelId)) {
      await app.db.saveContent(c.id, 'The only paragraph of ${c.title}.');
    }
  });

  /// Lets the database answer, without moving the clock: page transitions
  /// stay where they are.
  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 100 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(done(), isTrue);
  }

  /// Lets the fonts still loading finish before the tree goes: a font that
  /// arrives later schedules a frame the test would leave behind.
  Future<void> settleFonts(WidgetTester tester) async {
    await tester.runAsync(GoogleFonts.pendingFonts);
    await tester.pump();
  }

  test(
    'opening a chapter in either reader deletes what was read, when asked',
    () async {
      // The manga reader skipped this when each reader kept its own copy.
      final manga = await app.db.addNovel(
        const NovelInfo('m', 'Manga', '', 'https://example.com/m/6'),
        [
          for (var i = 1; i <= 6; i++)
            ChapterRef('Chapter $i', 'https://example.com/m/$i'),
        ],
        DateTime(2026),
      );
      for (final c in await app.db.chapters(manga)) {
        await app.db.saveContent(c.id, 'text');
      }
      await app.db.setPointer(manga, 5); // "Read to here": 1 to 5 read
      await app.db.setSetting(autoDeleteReadKey, '1');
      await chapterOpened(manga, 6, 'Chapter 6');
      await app.db.setSetting(autoDeleteReadKey, '0');
      final kept = [
        for (final c in await app.db.chapters(manga))
          if (c.downloaded) c.ord,
      ];
      expect(kept..sort(), [3, 4, 5, 6]); // the last 3 before it stay
      expect(lock.on, isTrue);
      lock.on = false;
    },
  );

  testWidgets('reading aloud into the next chapter keeps the voice and the '
      'screen on', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: ReaderPage(novelId: novelId, ord: 1, speak: true)),
    );
    await until(tester, () => voice.contains('speak'));
    expect(lock.on, isTrue);

    // The voice finishes the chapter's only paragraph: the next chapter
    // opens and goes on reading, before the old reader is gone (on a phone
    // its database calls end well within the page transition).
    voice.clear();
    tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'flutter_tts',
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('speak.onComplete'),
      ),
      (_) {},
    );
    await until(tester, () => voice.contains('speak'));
    await tester.pump(const Duration(seconds: 1)); // the transition ends
    await tester.pump(const Duration(seconds: 1));
    expect(tester.widget<ReaderPage>(find.byType(ReaderPage)).ord, 2);
    expect(voice.last, 'speak');
    expect(lock.on, isTrue);

    // Closing the reader lets the screen sleep.
    await settleFonts(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    expect(lock.on, isFalse);
  });

  testWidgets('chapter timer stops narration without opening another chapter', (
    tester,
  ) async {
    voice.clear();
    final timer = ReadingTimer()..select(ReadingLimit.chapter);
    await tester.pumpWidget(
      MaterialApp(
        home: ReaderPage(
          novelId: novelId,
          ord: 1,
          speak: true,
          readingTimer: timer,
        ),
      ),
    );
    await until(tester, () => voice.contains('speak'));
    tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'flutter_tts',
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('speak.onComplete'),
      ),
      (_) {},
    );
    await until(tester, () => voice.contains('stop'));
    expect(timer.limit, ReadingLimit.off);
    expect(tester.widget<ReaderPage>(find.byType(ReaderPage)).ord, 1);
    await settleFonts(tester);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'background speech loads the next chapter without a route animation',
    (tester) async {
      voice.clear();
      await tester.pumpWidget(
        MaterialApp(home: ReaderPage(novelId: novelId, ord: 1, speak: true)),
      );
      await until(tester, () => voice.contains('speak'));
      voice.clear();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      try {
        tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'flutter_tts',
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('speak.onComplete'),
          ),
          (_) {},
        );
        await until(tester, () => voice.contains('speak'));
        expect(voice, isNot(contains('stop')));
      } finally {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      }
      await tester.pump();
      expect(find.text(t("You're caught up")), findsOneWidget);
      await settleFonts(tester);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('the settings sheet opens chapter search and jumps to a result', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(home: ReaderPage(novelId: novelId, ord: 1)),
    );
    await until(tester, () => find.text(t('NEXT')).evaluate().isNotEmpty);
    await settleFonts(tester);
    await tester.tap(find.text('Aa').first);
    await tester.pumpAndSettle();
    expect(find.text(t('Sleep timer')), findsOneWidget);
    await tester.tap(find.text(t('Find in chapter')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'paragraph');
    await tester.pump();
    await tester.tap(find.byType(ListTile).first);
    await tester.pumpAndSettle();
    expect(find.byType(ReaderPage), findsOneWidget);
    await settleFonts(tester);
    await tester.pumpWidget(const SizedBox());
  });

  test('the next chapter comes in along the gesture that brings it', () {
    // Scroll mode: pulled up past the end, it rises from below.
    expect(chapterEntry(from: 4, to: 5, pages: false), const Offset(0, 1));
    expect(chapterEntry(from: 5, to: 4, pages: false), const Offset(0, -1));
    // Pages turn sideways.
    expect(chapterEntry(from: 4, to: 5, pages: true), const Offset(1, 0));
    expect(chapterEntry(from: 5, to: 4, pages: true), const Offset(-1, 0));
    // A jump through the chapter list has no direction: it fades in.
    expect(chapterEntry(from: 4, to: 40, pages: false), Offset.zero);
  });

  test('reader themes: "Mine" from two colors, warm light, contrast', () {
    expect(contrastRatio(Colors.black, Colors.white), closeTo(21, .01));
    final mine = ReaderPalette.mine(Colors.black, Colors.white);
    expect(
      [mine.label, mine.bg, mine.fg],
      [mineTheme, Colors.black, Colors.white],
    );
    // Warm light takes blue out and leaves black black.
    final warm = mine.warmed(1);
    expect(warm.bg, Colors.black);
    expect(warm.fg.b, lessThan(warm.fg.g));
    expect(warm.fg.g, lessThan(warm.fg.r));
    expect(mine.warmed(0), same(mine));
    // Stored colors come back; nothing stored gives the defaults.
    final stored = readerThemes('${0xFF102030}', '${0xFFFAFAFA}').last;
    expect(
      [stored.bg, stored.fg],
      [const Color(0xFF102030), const Color(0xFFFAFAFA)],
    );
    expect(readerThemes(null, null).map((p) => p.label), [
      'Light',
      'Sepia',
      'Dark',
      'Black',
      mineTheme,
    ]);
  });

  testWidgets('the end of a chapter shows only the next one; the last '
      'chapter shows the way back', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: ReaderPage(novelId: novelId, ord: 1)),
    );
    await until(tester, () => find.text(t('NEXT')).evaluate().isNotEmpty);
    expect(find.text(t('Back to the novel')), findsNothing);
    expect(find.text(t('Previous chapter')), findsNothing);

    await tester.pumpWidget(
      // A new reader, not the first one updated in place.
      MaterialApp(
        home: ReaderPage(key: const ValueKey(2), novelId: novelId, ord: 2),
      ),
    );
    await until(
      tester,
      () => find.text(t("You're caught up")).evaluate().isNotEmpty,
    );
    expect(find.text(t('NEXT')), findsNothing);
    expect(find.text(t('Back to the novel')), findsOneWidget);
    expect(find.text(t('Previous chapter')), findsOneWidget);
    await settleFonts(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('the reader settings screen draws with every paragraph and '
      'indent choice', (tester) async {
    // Its preview once asked for a negative padding and showed the red
    // error screen instead.
    for (final (gap, indent) in [(0, 0), (1, 1), (2, 2)]) {
      await tester.runAsync(() async {
        await app.db.setSetting(readerParagraphKey, '$gap');
        await app.db.setSetting(readerIndentKey, '$indent');
      });
      await tester.pumpWidget(
        MaterialApp(home: NovelReaderSettingsPage(key: ValueKey(gap))),
      );
      await until(
        tester,
        () => find.text(t('First-line indent')).evaluate().isNotEmpty,
      );
      expect(tester.takeException(), isNull, reason: 'gap $gap');
    }
    await tester.runAsync(() async {
      await app.db.deleteSetting(readerParagraphKey);
      await app.db.deleteSetting(readerIndentKey);
    });
    await settleFonts(tester);
    await tester.pumpWidget(const SizedBox());
  });

  Future<void> startScrolling(WidgetTester tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(
      MaterialApp(home: ReaderPage(novelId: novelId, ord: 1, autoScroll: true)),
    );
    await until(tester, () => find.text(t('NEXT')).evaluate().isNotEmpty);
    await tester.pump();
  }

  testWidgets('time in the background does not move the reader', (
    tester,
  ) async {
    final first = (await tester.runAsync(() => app.db.chapter(novelId, 1)))!;
    await tester.runAsync(() => app.db.saveContent(first.id, 'Line\n\n' * 80));
    addTearDown(() => app.db.saveContent(first.id, first.content!));
    await startScrolling(tester);
    await settleFonts(tester);
    final scroll = tester
        .widget<SingleChildScrollView>(find.byType(SingleChildScrollView))
        .controller!;
    await tester.pump(const Duration(seconds: 1));
    final before = scroll.offset;
    expect(before, greaterThan(0));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(minutes: 10));
    expect(scroll.offset, before);
    await tester.pump(const Duration(seconds: 1));
    expect(scroll.offset, greaterThan(before));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a partial translation cannot finish or skip the chapter', (
    tester,
  ) async {
    final pending = Completer<void>();
    final first = (await tester.runAsync(() async {
      await app.db.setPointer(novelId, 1);
      await app.db.setSetting(translatorKey, 'device');
      await app.db.setSetting(autoTranslateKey, '1');
      return app.db.chapter(novelId, 1);
    }))!;
    inFlightTranslations[first.id] = pending.future;
    addTearDown(() async {
      inFlightTranslations.remove(first.id);
      translationPartial.value = null;
      await app.db.deleteSetting(translatorKey);
      await app.db.deleteSetting(autoTranslateKey);
    });
    await startScrolling(tester);
    translationPartial.value = (first.content!.hashCode, 'Excerpt\n\n' * 20);
    await tester.pump();
    await tester.pump(const Duration(minutes: 5));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.widget<ReaderPage>(find.byType(ReaderPage)).ord, 1);
    expect(
      (await tester.runAsync(() => app.db.chapter(novelId, 1)))!.progress,
      isNot(1),
    );
    pending.complete();
    await settleFonts(tester);
    await tester.pumpWidget(const SizedBox());
  });

  Future<List<double>> trackBrightness(WidgetTester tester) async {
    final values = <double>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('shoko/window'),
      (call) async {
        if (call.method == 'brightness') values.add(call.arguments as double);
        return null;
      },
    );
    await tester.runAsync(() => app.db.setSetting(readerBrightnessKey, '0.4'));
    addTearDown(() => app.db.deleteSetting(readerBrightnessKey));
    return values;
  }

  testWidgets('closing during load never applies the saved brightness', (
    tester,
  ) async {
    final values = await trackBrightness(tester);
    await tester.pumpWidget(
      MaterialApp(home: ReaderPage(novelId: novelId, ord: 1)),
    );
    await tester.pumpWidget(const SizedBox());
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(values, isNot(contains(0.4)));
  });

  testWidgets('leaving a failed next chapter restores system brightness', (
    tester,
  ) async {
    final values = await trackBrightness(tester);
    final second = (await tester.runAsync(() => app.db.chapter(novelId, 2)))!;
    await tester.runAsync(() => app.db.clearContentOf(novelId, [2]));
    addTearDown(() => app.db.saveContent(second.id, second.content!));
    await startScrolling(tester);
    await tester.pump(const Duration(minutes: 1));
    await tester.pump(const Duration(seconds: 1));
    await until(tester, () => find.text(t('Try again')).evaluate().isNotEmpty);
    expect(values, [0.4]);
    await settleFonts(tester);
    await tester.pumpWidget(const SizedBox());
    expect(values, [0.4, -1.0]);
  });

  testWidgets('auto-scroll goes on into the next chapter by itself, and stops '
      'at the last one', (tester) async {
    await tester.runAsync(() => app.db.setPointer(novelId, 1));
    await startScrolling(tester);
    ReaderPage shown() =>
        tester.widget<ReaderPage>(find.byType(ReaderPage).last);
    await tester.pump(const Duration(seconds: 1));
    expect(shown().ord, 1);
    await tester.pump(const Duration(seconds: 30));
    for (var i = 0; i < 100 && shown().ord != 2; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(shown().ord, 2);
    expect(shown().autoScroll, isTrue);
    expect(
      (await tester.runAsync(() => app.db.chapter(novelId, 1)))!.progress,
      1,
    );
    // The last chapter: the end reached, auto-scroll is over.
    await until(
      tester,
      () => find.text(t("You're caught up")).evaluate().isNotEmpty,
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 30));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byTooltip(t('Pause auto-scroll')), findsNothing);
    expect(find.byTooltip(t('Resume auto-scroll')), findsNothing);
    await settleFonts(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
