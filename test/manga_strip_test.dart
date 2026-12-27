import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as im;
import 'package:material_ui/material_ui.dart';
import 'package:shoko/db.dart';
import 'package:shoko/main.dart' as app;
import 'package:shoko/manga_reader_page.dart';
import 'package:shoko/models.dart';
import 'package:shoko/source.dart';
import 'package:shoko/sources.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

class _Wakelock extends WakelockPlusWindowsPlugin {
  @override
  Future<void> toggle({required bool enable}) async {}
}

/// A manga whose pictures arrive when the test says so.
class _SlowManga extends Source implements PagesSource {
  static const image = 'https://example.org/shoko-strip-test.png';
  final pending = <int, Completer<String>>{};

  @override
  Future<String> pageImage(String pageUrl) =>
      (pending[int.parse(pageUrl)] = Completer()).future;

  @override
  String get id => 'test/slow';
  @override
  String get name => 'Slow';
  @override
  String get lang => 'en';
  @override
  bool get readsPages => true;
  @override
  Future<List<MangaPage>> pages(String chapterUrl) async => [
    for (var i = 0; i < 12; i++) MangaPage(url: '$i'),
  ];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('the strip waits for a loading page and holds its place when '
      'pictures arrive', (tester) async {
    sqfliteFfiInit();
    final lock = wakelockPlusPlatformInstance;
    wakelockPlusPlatformInstance = _Wakelock();
    addTearDown(() => wakelockPlusPlatformInstance = lock);
    final source = _SlowManga();
    addTearDown(() => sourceRegistry.set([], {}));
    sourceRegistry.set([source], {source.id});
    final novel = (await tester.runAsync(() async {
      final directory = await Directory.systemTemp.createTemp(
        'shoko-strip-test-',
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
      return app.db.addNovel(
        const NovelInfo('m', 'Manga', '', 'https://example.org/1'),
        [const ChapterRef('Chapter 1', 'https://example.org/1')],
        DateTime(2026),
        source: source.id,
      );
    }))!;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    // A webtoon page: 400 x 2000 on this screen.
    final tall = im.encodePng(im.Image(width: 80, height: 400));
    // Already in the picture cache, so nothing goes over the network.
    final cached = File(
      '${Directory.systemTemp.path}/shoko-page-images/'
      '${sha1.convert(utf8.encode(_SlowManga.image))}',
    );
    cached.parent.createSync(recursive: true);
    cached.writeAsBytesSync(tall);
    addTearDown(cached.deleteSync);
    await tester.pumpWidget(
      MaterialApp(home: MangaReaderPage(novelId: novel, ord: 1)),
    );
    Future<void> settle(bool Function() done) async {
      for (var i = 0; i < 200 && !done(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump();
      }
      expect(done(), isTrue);
    }

    await settle(() => source.pending.containsKey(0));
    await tester.pump();
    ScrollPosition position() =>
        tester.state<ScrollableState>(find.byType(Scrollable).first).position;
    Finder picture(int n) => find.byWidgetPredicate(
      (w) => w is Image && w.semanticLabel == 'Page $n',
    );

    // Nothing loaded: a fling must not run through the empty chapter.
    await tester.fling(find.byType(ListView), const Offset(0, -600), 9000);
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    expect(position().pixels, 0);

    // The first picture takes its full height at once, even undecoded.
    source.pending.remove(0)!.complete(_SlowManga.image);
    await settle(() => picture(1).evaluate().isNotEmpty);
    expect(tester.getSize(picture(1)).height, moreOrLessEquals(2000));

    // Now it scrolls, up to the end of the page still loading.
    await tester.fling(find.byType(ListView), const Offset(0, -600), 9000);
    await tester.pump();
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    const loading = 400 / .69;
    expect(position().pixels, moreOrLessEquals(2000 + loading - 800));

    // A failed page doesn't hold the reader back.
    await settle(() => source.pending.containsKey(1));
    source.pending.remove(1)!.completeError(const FetchException('HTTP 404'));
    await settle(() => find.text('Try again').evaluate().isNotEmpty);
    final held = position().pixels;
    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pump();
    expect(position().pixels, greaterThan(held + 100));

    // The next one arrives; then the failed one, now above the page being
    // read, loads with a new height: what is on screen stays where it is.
    await settle(() => source.pending.containsKey(2));
    source.pending.remove(2)!.complete(_SlowManga.image);
    await settle(() => picture(3).evaluate().isNotEmpty);
    await tester.pump();
    await tester.drag(find.byType(ListView), const Offset(0, -350));
    await tester.pump();
    await tester.pump();
    expect(find.text('Try again', skipOffstage: false), findsOneWidget);
    tester
        .widget<TextButton>(
          find.widgetWithText(TextButton, 'Try again', skipOffstage: false),
        )
        .onPressed!();
    await tester.pump();
    final top = tester.getTopLeft(picture(3)).dy;
    await settle(() => source.pending.containsKey(1));
    source.pending.remove(1)!.complete(_SlowManga.image);
    await settle(
      () =>
          find.text('Try again', skipOffstage: false).evaluate().isEmpty &&
          tester
              .widgetList(
                find.byWidgetPredicate(
                  (w) => w is Image && w.semanticLabel == 'Page 2',
                  skipOffstage: false,
                ),
              )
              .isNotEmpty,
    );
    expect(tester.getTopLeft(picture(3)).dy, moreOrLessEquals(top, epsilon: 1));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
