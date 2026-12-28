// Renders the app screens to images (test/screens/*.png), with no device or
// emulator, for visual review. The data is made up for the test.
//
//   flutter test test/screens_test.dart --update-goldens
//
// It is an image-generating tool, not a regression test: the screens show
// the time and "today", so a pixel-by-pixel comparison would break on its own.
// So it only runs with --update-goldens; a plain `flutter test` skips it.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shoko/about_page.dart';
import 'package:shoko/appearance_page.dart';
import 'package:shoko/backup_page.dart';
import 'package:shoko/content_page.dart';
import 'package:shoko/db.dart';
import 'package:shoko/explore_page.dart';
import 'package:shoko/history_page.dart';
import 'package:shoko/inbox_page.dart';
import 'package:shoko/l10n.dart';
import 'package:shoko/language_page.dart';
import 'package:shoko/main.dart' as app;
import 'package:shoko/migrate_page.dart';
import 'package:shoko/models.dart';
import 'package:shoko/notifications_page.dart';
import 'package:shoko/novel_page.dart';
import 'package:shoko/onboarding_page.dart';
import 'package:shoko/privacy_page.dart';
import 'package:shoko/reader_page.dart';
import 'package:shoko/reading_stats.dart';
import 'package:shoko/settings_page.dart';
import 'package:shoko/settings_pages.dart';
import 'package:shoko/shell.dart';
import 'package:shoko/source.dart';
import 'package:shoko/sources.dart';
import 'package:shoko/sources_page.dart';
import 'package:shoko/storage_page.dart';
import 'package:shoko/theme.dart';
import 'package:shoko/translation_settings.dart';
import 'package:shoko/updates_page.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _size = Size(412, 892); // close to the S25 Ultra in logical points

String _url(String slug, int n) =>
    'https://freewebnovel.com/novel/$slug/chapter-$n';

const _paragraph =
    'The tide had gone out before dawn, and the rope bridge creaked '
    'under the weight of the fog. Mira counted the steps again, as she did every '
    'morning, and again one was missing.';

/// Plugin channels that do not exist in the test: minimal replies.
void _mockChannels() {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  void mock(String name, Object? Function(MethodCall call) reply) =>
      messenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => reply(call),
      );
  mock(
    'shoko/window',
    (c) => switch (c.method) {
      'free' => 54 * 1024 * 1024 * 1024,
      'total' => 256 * 1024 * 1024 * 1024,
      'tour' => false,
      _ => null,
    },
  );
  mock(
    'dev.fluttercommunity.plus/package_info',
    (_) => {
      'appName': 'Shoko',
      'packageName': 'app.shoko.shoko',
      'version': '1.0.0',
      'buildNumber': '1',
    },
  );
  mock('plugins.it_nomads.com/flutter_secure_storage', (_) => null);
  mock('dev.fluttercommunity.plus/connectivity', (_) => ['wifi']);
  mock('dexterous.com/flutter/local_notifications', (_) => true);
  mock('plugins.flutter.io/local_auth', (_) => false);
  messenger.setMockMessageHandler(
    'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
    (_) async => const StandardMessageCodec().encodeMessage(<Object?>[]),
  );
}

/// Loads the app fonts (icons and the three design families); without this
/// the test draws all text as little boxes.
Future<void> _loadFonts() async {
  final manifest =
      jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
  for (final entry in manifest) {
    final loader = FontLoader(entry['family'] as String);
    for (final font in entry['fonts'] as List) {
      loader.addFont(rootBundle.load(font['asset'] as String));
    }
    await loader.load();
  }
  // On Android "monospace" is the system's; here, the computer's (if any).
  final mono = File('/usr/share/fonts/google-noto/NotoSansMono-Regular.ttf');
  if (mono.existsSync()) {
    final loader = FontLoader('monospace')
      ..addFont(Future.value(ByteData.sublistView(mono.readAsBytesSync())));
    await loader.load();
  }
  GoogleFonts.config.allowRuntimeFetching = false;
}

Future<int> _seed(Db db) async {
  final now = DateTime.now();
  List<ChapterRef> refs(String slug, int to) => [
    for (var n = 1; n <= to; n++)
      ChapterRef('Chapter $n: The missing step', _url(slug, n)),
  ];
  final first = await db.addNovel(
    NovelInfo(
      'the-glass-lighthouse',
      'The Glass Lighthouse',
      '',
      _url('the-glass-lighthouse', 40),
      author: 'Test Author',
      status: 'OnGoing',
      synopsis:
          'On an island where the fog never lifts, the keeper of a lighthouse with no '
          'light finds out that each step of the tower holds a day she '
          'forgot.\n\nTo climb is to remember; to descend is to lose again.',
    ),
    refs('the-glass-lighthouse', 40),
    now.subtract(const Duration(hours: 5)),
  );
  // Two chapters that "arrived" in a check: NEW badge and date.
  await db.appendChapters(
    first,
    [
      ChapterRef(
        'Chapter 41: The borrowed lantern',
        _url('the-glass-lighthouse', 41),
      ),
      ChapterRef('Chapter 42: Glass tide', _url('the-glass-lighthouse', 42)),
    ],
    _url('the-glass-lighthouse', 42),
    now,
  );
  final chapters = await db.chapters(first);
  for (final c in chapters.where((c) => c.ord >= 36 && c.ord <= 40)) {
    await db.saveContent(
      c.id,
      List.filled(14, _paragraph).join('\n\n'),
      // Downloaded = the page said when it came out.
      published: DateTime(2026, 11, c.ord - 30),
    );
  }
  await db.setBookmarked(first, [39], true);
  await db.setPointer(first, 38); // read up to 37
  await db.openChapter(first, 38);
  await db.saveScroll(first, 38, .38);
  await db.addHistory(first, 38, 'Chapter 38: The missing step', now);
  await db.addEvent(
    first,
    'chapters',
    'The Glass Lighthouse',
    '2 new chapters',
    now,
  );
  await db.addEvent(
    first,
    'download',
    'The Glass Lighthouse',
    '2 chapters downloaded',
    now.subtract(const Duration(hours: 2)),
  );
  await db.addLog(
    logError,
    'Download',
    'The Glass Lighthouse, ch. 41: timed out',
  );
  await db.addLog(logWarning, 'Translation', 'AI server answered HTTP 503');

  final second = await db.addNovel(
    NovelInfo(
      'chronicles-of-the-grey-valley',
      'Chronicles of the Grey Valley',
      '',
      _url('chronicles-of-the-grey-valley', 12),
      author: 'Test Author',
      status: 'Completed',
    ),
    refs('chronicles-of-the-grey-valley', 12),
    now.subtract(const Duration(days: 2)),
  );
  await db.setShelf([second], plannedShelf);
  return first;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Without --update-goldens, nothing here runs (see the comment at the top).
  if (!autoUpdateGoldenFiles) {
    test(
      'screens as images',
      () {},
      skip: 'image tool: run with --update-goldens',
    );
    return;
  }
  sqfliteFfiInit();
  late int novelId;

  setUpAll(() async {
    _mockChannels();
    // In the app Android registers it; in the test, by hand.
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    await _loadFonts();
    app.db = await Db.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfiNoIsolate,
    );
    novelId = await _seed(app.db);
    sourceRegistry.set([_home], {_home.id});
  });

  /// Mounts [page], waits for the data to arrive and writes/compares the image.
  Future<void> shot(
    WidgetTester tester,
    String name,
    Widget page, {
    String theme = 'dark',
    VoidCallback? before,
    Future<void> Function(WidgetTester tester)? act,
    Size size = _size,
  }) async {
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    applyAppearance(
      theme: theme,
      accentLabel: 'Coral',
      platform: Brightness.dark,
    );
    before?.call();
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: const Locale('en'),
        supportedLocales: const [Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildShokoTheme(),
        home: page,
      ),
    );
    // Database and sources respond in real time: alternate real waits, frames.
    Future<void> settle() async {
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 60)),
        );
        await tester.pump(const Duration(milliseconds: 250));
      }
    }

    await settle();
    if (act != null) {
      await act(tester);
      await settle();
    }
    await tester.runAsync(() => GoogleFonts.pendingFonts());
    await tester.pump(const Duration(milliseconds: 400));
    // Missing plugins may leave stray errors; they are not this test's subject.
    while (tester.takeException() != null) {}
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('screens/$name.png'),
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6)); // lets timers finish
    while (tester.takeException() != null) {}
  }

  testWidgets('reading-stats', (t) async {
    await t.runAsync(() async {
      final now = DateTime.now();
      var ord = 1;
      for (final (i, n) in [3, 7, 0, 5, 2, 10, 4].indexed) {
        for (var j = 0; j < n; j++) {
          await app.db.addHistory(
            novelId,
            ord,
            'Chapter $ord',
            DateTime(now.year, now.month, now.day - 6 + i, 12),
          );
          ord++;
        }
      }
      final other = (await app.db.novels()).firstWhere((n) => n.id != novelId);
      for (var i = 1; i <= 8; i++) {
        await app.db.addHistory(
          other.id,
          i,
          'Chapter $i',
          now.subtract(Duration(days: i % 4)),
        );
      }
    });
    applyLanguage('pt');
    addTearDown(() => applyLanguage('en'));
    await shot(t, 'reading-stats', const ReadingStatsPage());
    await shot(
      t,
      'reading-stats-month',
      const ReadingStatsPage(),
      theme: 'light',
      size: const Size(360, 940),
      act: (t) async {
        await t.tap(find.text('Mês'));
      },
    );
    await shot(
      t,
      'reading-stats-empty',
      const ReadingStatsPage(),
      size: const Size(320, 780),
      act: (t) async {
        await t.tap(find.byTooltip('Período anterior'));
      },
    );
    await t.runAsync(() async {
      await app.db.clearHistory();
      await app.db.addHistory(
        novelId,
        38,
        'Chapter 38: The missing step',
        DateTime.now(),
      );
    });
  });

  const tabs = [
    '02-home',
    '03-library',
    '04-explore',
    '09-downloads',
    '10-profile',
  ];
  for (final (i, name) in tabs.indexed) {
    testWidgets(
      name,
      (t) => shot(t, name, const Shell(), before: () => shellTab.value = i),
    );
  }

  final pages = <String, Widget Function()>{
    '01-onboarding': () => const OnboardingPage(),
    '01-onboarding-2': () => const OnboardingPage(initialStep: 1),
    '06-novel': () => NovelPage(novelId: novelId),
    '08-reader': () => ReaderPage(novelId: novelId, ord: 38),
    '11-appearance': () => const AppearancePage(),
    '12-notifications': () => const NotificationsPage(),
    '15-backup': () => const BackupPage(),
    '17-inbox': () => const InboxPage(),
    '25-history': () => const HistoryPage(),
    '33-updates': () => const UpdatesPage(),
    '34-storage': () => const StoragePage(),
    '35-about': () => const AboutPage(),
    '37-privacy': () => const PrivacyPage(),
    '39-language': () => const LanguagePage(),
    '42-settings': () => const SettingsPage(),
    '44-novel-reader': () => const NovelReaderSettingsPage(),
    '45-library': () => const LibrarySettingsPage(),
    '46-categories': () => const CategoriesPage(),
    '47-downloads': () => const DownloadSettingsPage(),
    '48-content': () => const ContentPage(),
    '49-advanced': () => const AdvancedPage(),
    '50-logs': () => const LogsPage(),
    '51-change-pin': () => const ChangePinPage(),
    '52-terms': () => const LegalPage('Terms of use', LegalPage.terms),
    '53-whats-new': () => const WhatsNewPage(),
    '54-translation': () => const TranslationPage(),
  };
  for (final e in pages.entries) {
    testWidgets(
      e.key,
      (t) => shot(t, e.key, e.value()),
      skip: !autoUpdateGoldenFiles,
    );
  }

  // Screen 28: the end of a chapter with a next one, scrolled to the bottom.
  testWidgets(
    '28-chapter-end',
    (t) => shot(
      t,
      '28-chapter-end',
      ReaderPage(novelId: novelId, ord: 38),
      act: (t) async {
        final text = find.byType(SingleChildScrollView).first;
        // A finger first: the reader holds the stored position until then.
        await t.drag(text, const Offset(0, -40));
        final scroll = t.widget<SingleChildScrollView>(text).controller!;
        scroll.jumpTo(scroll.position.maxScrollExtent);
      },
    ),
    skip: !autoUpdateGoldenFiles,
  );
  // The colors of the "Mine" reader theme: chosen, then tapped again.
  testWidgets(
    '44-novel-reader-colors',
    (t) => shot(
      t,
      '44-novel-reader-colors',
      const NovelReaderSettingsPage(),
      act: (t) async {
        await t.tap(find.text('Mine'));
        await t.runAsync(() => Future<void>.delayed(Duration.zero));
        await t.pump();
        await t.tap(find.text('Mine'));
      },
    ),
    skip: !autoUpdateGoldenFiles,
  );
  // The reader's "Aa" sheet, open over the text.
  testWidgets(
    '08-reader-settings',
    (t) => shot(
      t,
      '08-reader-settings',
      ReaderPage(novelId: novelId, ord: 38),
      act: (t) => t.tap(find.text('Aa').first),
    ),
    skip: !autoUpdateGoldenFiles,
  );

  // Explore as the app ships: no source, and the way to add one.
  testWidgets('04-explore-no-source', (t) async {
    sourceRegistry.set(const [], const {});
    await shot(
      t,
      '04-explore-no-source',
      const Scaffold(body: ExplorePage()),
      before: () => shellTab.value = 2,
    );
    sourceRegistry.set([_home], {_home.id});
  });

  // Screen 18: with no source added, with two, and the add sheet.
  testWidgets(
    '18-sources-empty',
    (t) => shot(t, '18-sources-empty', const SourcesPage()),
  );
  testWidgets('18-sources', (t) async {
    const rows = [
      SourceRow(
        id: 'test/valley',
        name: 'Novel Valley',
        lang: 'pt-BR',
        origins: ['https://valley.example'],
        version: 3,
        repoUrl: 'https://repo.example/shoko.json',
      ),
      SourceRow(
        id: 'test/harbor',
        name: 'Harbor Reads',
        lang: 'en',
        origins: ['https://harbor.example'],
        version: 1,
        repoUrl: 'https://repo.example/shoko.json',
      ),
    ];
    await t.runAsync(() async {
      for (final r in rows) {
        await app.db.saveSource(r, 'registerSource({})');
      }
      await app.db.setSourceEnabled('test/harbor', false);
    });
    await shot(t, '18-sources', const SourcesPage());
    await t.runAsync(() => markStuck(app.db, rows[1]));
    await shot(t, '18-sources-stuck', const SourcesPage());
    await t.runAsync(() => markStuck(app.db, rows[1], stuck: false));
    await shot(
      t,
      '18-sources-details',
      const SourcesPage(),
      act: (t) => t.tap(find.text('Novel Valley')),
    );
    await shot(
      t,
      '18-sources-remove',
      const SourcesPage(),
      act: (t) async {
        await t.tap(find.text('Novel Valley'));
        await t.pumpAndSettle(const Duration(milliseconds: 100));
        await t.tap(find.text('Remove source'));
      },
    );
    await shot(
      t,
      '18-sources-add',
      Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: Material(
            color: palette.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            child: AddSourceSheet(
              initialUrl: 'https://repo.example.dev/shoko.json',
              client: MockClient(
                (_) async => http.Response.bytes(
                  utf8.encode(
                    jsonEncode({
                      'name': 'Test repository',
                      'sources': [
                        for (final r in rows)
                          {
                            'id': r.id,
                            'name': r.name,
                            'lang': r.lang,
                            'version': r.version,
                            'origins': r.origins,
                            'script': 'https://repo.example.dev/x.js',
                            'sha256': 'a' * 64,
                          },
                      ],
                    }),
                  ),
                  200,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    const js = 'registerSource({})';
    await shot(
      t,
      '18-sources-files',
      Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: Material(
            color: palette.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            child: AddSourceSheet(
              initialFiles: {
                'valley.js':
                    '''
// ==ShokoSource==
// @id test/file
// @name Novel Valley
// @lang pt-BR
// @version 1
// @origin https://valley.example
// ==/ShokoSource==
$js
''',
              },
            ),
          ),
        ),
      ),
    );
    await t.runAsync(() async {
      for (final r in rows) {
        await app.db.deleteSource(r.id);
      }
    });
  });

  testWidgets(
    '06-novel-selection',
    (t) => shot(
      t,
      '06-novel-selection',
      NovelPage(novelId: novelId),
      act: (t) async {
        await t.drag(find.byType(CustomScrollView), const Offset(0, -520));
        await t.pump(const Duration(milliseconds: 300));
        await t.longPress(find.text('Chapter 41: The borrowed lantern'));
        await t.pump(const Duration(milliseconds: 300));
        await t.longPress(find.text('Chapter 39: The missing step'));
      },
    ),
  );

  // Screen 32: switch source, with a target found in another source.
  testWidgets('32-migrate', (t) async {
    sourceRegistry.set(
      [
        _home,
        _FakeSource('test/valley', 'Novel Valley', [
          'The Glass Lighthouse',
          'The Glass Lighthouse (revised edition)',
        ]),
      ],
      {'test/valley'},
    );
    await shot(
      t,
      '32-migrate',
      MigratePage(novelId: novelId),
      act: (t) => t.tap(find.text('The Glass Lighthouse').last),
    );
    sourceRegistry.set([_home], {_home.id});
  });
  // Explore directory and the catalog opened from a tile.
  testWidgets('04-explore-lists', (t) async {
    sourceRegistry.set(
      [
        _ListFake('test/valley', 'Novel Valley', [
          'The Glass Lighthouse',
          'Chronicles of the Grey Valley',
          'The Rope Bridge',
        ]),
        _home,
      ],
      {'test/valley', _home.id},
    );
    await shot(
      t,
      '04-explore-sources',
      const Shell(),
      before: () => shellTab.value = 2,
    );
    await shot(
      t,
      '04-explore-lists',
      act: (t) async {
        await t.tap(find.text('Novel Valley'));
        await t.pumpAndSettle();
      },
      const Shell(),
      before: () => shellTab.value = 2,
    );
    sourceRegistry.set([_home], {_home.id});
  });
  testWidgets(
    '03-library-search',
    (t) => shot(
      t,
      '03-library-search',
      const Shell(),
      before: () => shellTab.value = 1,
      act: (t) async {
        await t.tap(find.byTooltip('Search'));
        await t.pump(const Duration(milliseconds: 300));
        await t.enterText(find.byType(TextField), 'valley');
      },
    ),
  );

  testWidgets(
    '10-profile-full',
    (t) => shot(
      t,
      '10-profile-full',
      const Shell(),
      before: () => shellTab.value = 4,
      size: const Size(412, 1500),
    ),
  );
  // The whole Settings screen, not cut off at phone height.
  testWidgets(
    '42-settings-full',
    (t) => shot(
      t,
      '42-settings-full',
      const SettingsPage(),
      size: const Size(412, 1660),
    ),
  );

  // Screen 24: library selection, with the action bar in place of the island.
  testWidgets(
    '24-selection',
    (t) => shot(
      t,
      '24-selection',
      const Shell(),
      before: () => shellTab.value = 1,
      act: (t) => t.longPress(find.text('The Glass Lighthouse').first),
    ),
  );

  // Explore with two sources (one failing) and the novel whose source is gone.
  testWidgets('05-search-sources', (t) async {
    sourceRegistry.set(
      [
        _home,
        _FakeSource('test/valley', 'Novel Valley', [
          'The Glass Lighthouse',
          'The Lighthouse and the Tide',
        ]),
        _FakeSource('test/harbor', 'Harbor Reads', null),
      ],
      {'test/valley', 'test/harbor'},
    );
    await shot(
      t,
      '05-search-sources',
      const Scaffold(body: ExplorePage()),
      act: (t) async {
        await t.enterText(find.byType(TextField), 'lighthouse');
        await t.testTextInput.receiveAction(TextInputAction.search);
      },
    );
    sourceRegistry.set([_home], {_home.id});
  });
  testWidgets('06-novel-no-source', (t) async {
    late int id;
    await t.runAsync(() async {
      id = await app.db.addNovel(
        NovelInfo(
          'the-rope-bridge',
          'The Rope Bridge',
          '',
          'https://valley.example/bridge/3',
          author: 'Test Author',
          status: 'OnGoing',
          synopsis: 'A bridge nobody remembers building.',
        ),
        [
          for (var n = 1; n <= 3; n++)
            ChapterRef('Chapter $n', 'https://valley.example/bridge/$n'),
        ],
        DateTime.now(),
        source: 'test/removed',
      );
    });
    await shot(t, '06-novel-no-source', NovelPage(novelId: id));
  });
  // A novel being opened from a result: the page's skeleton, then its error.
  testWidgets('06-novel-opening', (t) async {
    await shot(
      t,
      '06-novel-opening',
      NovelOpening(
        title: 'The Lighthouse and the Tide',
        coverUrl: '',
        source: 'freewebnovel',
        load: () => Completer<int>().future, // the source never answers
      ),
    );
  });
  testWidgets('06-novel-opening-failed', (t) async {
    await shot(
      t,
      '06-novel-opening-failed',
      NovelOpening(
        title: 'The Lighthouse and the Tide',
        coverUrl: '',
        source: 'freewebnovel',
        load: () async => throw const FetchException('HTTP 429'),
      ),
    );
  });
  testWidgets('06-novel-preview', (t) async {
    late int id;
    await t.runAsync(() async {
      id = await app.db.addNovel(
        NovelInfo(
          'the-lighthouse-and-the-tide',
          'The Lighthouse and the Tide',
          '',
          _url('the-lighthouse-and-the-tide', 400),
          author: 'Test Author',
          status: 'OnGoing',
          synopsis: 'Opened from search: not in the library yet.',
        ),
        [
          for (var n = 1; n <= 400; n++)
            ChapterRef(
              'Chapter $n: The missing step',
              _url('the-lighthouse-and-the-tide', n),
            ),
        ],
        DateTime.now(),
        inLibrary: false,
      );
    });
    await shot(t, '06-novel-preview', NovelPage(novelId: id));
    await t.runAsync(() => app.db.deleteNovel(id));
  });
  testWidgets('08-reader-no-source', (t) async {
    late int id;
    await t.runAsync(() async {
      id = await app.db.addNovel(
        NovelInfo(
          'no-source-2',
          'The Rope Bridge',
          '',
          'https://valley.example/p2/1',
        ),
        [ChapterRef('Chapter 1', 'https://valley.example/p2/1')],
        DateTime.now(),
        source: 'test/removed',
      );
    });
    await shot(t, '08-reader-no-source', ReaderPage(novelId: id, ord: 1));
    await t.runAsync(() => app.db.deleteNovel(id));
  });

  // Light theme (screens 40 and 41).
  testWidgets(
    '40-home-light',
    (t) => shot(
      t,
      '40-home-light',
      const Shell(),
      theme: 'light',
      before: () => shellTab.value = 0,
    ),
  );
  testWidgets(
    '41-novel-light',
    (t) =>
        shot(t, '41-novel-light', NovelPage(novelId: novelId), theme: 'light'),
  );
}

/// Fake source for the images: returns [titles], or fails if it is null.
class _FakeSource implements Source {
  @override
  final String id, name;
  final List<String>? titles;
  _FakeSource(this.id, this.name, this.titles);
  @override
  String get lang => 'pt-BR';
  @override
  Future<List<SearchResult>> search(String query) async => titles == null
      ? throw const FetchException('HTTP 403', blocked: true)
      : [
          for (final (i, t) in titles!.indexed)
            SearchResult('k$i', t, '', sourceId: id),
        ];
  // A site that is not answering: these screens don't read from it.
  @override
  Future<NovelInfo> novel(String key) async =>
      throw const FetchException('no network in the screen tests');
  @override
  Future<List<ChapterRef>> chapters(String key, {String? afterUrl}) async =>
      throw const FetchException('no network in the screen tests');
  @override
  Future<ChapterContent> chapter(String url) async =>
      throw const FetchException('no network in the screen tests');
  @override
  Future<Uint8List?> cover(String url) async => null;
}

/// The source of the novels in these screens: they are stored with the id
/// novels had before the app had sources.
final _home = _FakeSource(legacySourceId, 'Glass Library', const []);

/// Fake source that also lists (popular and latest).
class _ListFake extends _FakeSource implements ListingSource {
  _ListFake(super.id, super.name, super.titles);
  @override
  Future<CatalogPage> list(String kind, {int page = 1}) async =>
      (results: await search(kind), hasMore: false);
}
