import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shoko/db.dart';
import 'package:shoko/main.dart' as app;
import 'package:shoko/manga_reader_page.dart';
import 'package:shoko/models.dart';
import 'package:shoko/source.dart';
import 'package:shoko/sources.dart';
import 'package:sqflite/sqflite.dart';

const _count = 12;
String _image(int page) => 'https://example.org/shoko-android-strip/$page.png';

/// A webtoon whose pages take a while to arrive, as on a slow connection.
class _SlowManga extends Source implements PagesSource {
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
    for (var i = 0; i < _count; i++) MangaPage(url: '$i'),
  ];
  @override
  Future<String> pageImage(String pageUrl) async {
    await Future<void>.delayed(const Duration(milliseconds: 500));
    return _image(int.parse(pageUrl));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<List<int>> _webtoonPage(int page) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder)
    ..drawColor(
      HSVColor.fromAHSV(1, page * 360 / _count, .6, .5).toColor(),
      ui.BlendMode.src,
    );
  for (var y = 0; y < 5000; y += 500) {
    TextPainter(
        text: TextSpan(
          text: '${page + 1} / ${y ~/ 500}',
          style: const TextStyle(fontSize: 90, color: Color(0xffffffff)),
        ),
        textDirection: TextDirection.ltr,
      )
      ..layout()
      ..paint(canvas, Offset(80, y + 40));
  }
  final image = await recorder.endRecording().toImage(1080, 5000);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return png!.buffer.asUint8List();
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // Frames run on their own, as in the app.
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('flinging through a webtoon that is still loading never skips '
      'pages, down or back up', (tester) async {
    final files = await Directory.systemTemp.createTemp('shoko-strip-');
    final db = app.db = await Db.open(path: inMemoryDatabasePath, files: files);
    final source = _SlowManga();
    sourceRegistry.set([source], {source.id});
    final cache = Directory('${Directory.systemTemp.path}/shoko-page-images');
    await cache.create(recursive: true);
    final pictures = <File>[];
    for (var i = 0; i < _count; i++) {
      pictures.add(
        await File(
          '${cache.path}/${sha1.convert(utf8.encode(_image(i)))}',
        ).writeAsBytes(await _webtoonPage(i)),
      );
    }
    addTearDown(() async {
      sourceRegistry.set([], {});
      await db.close();
      await files.delete(recursive: true);
      for (final f in pictures) {
        await f.delete();
      }
    });
    final novel = await db.addNovel(
      const NovelInfo('m', 'Manga', '', 'https://example.org/1'),
      const [ChapterRef('Chapter 1', 'https://example.org/1')],
      DateTime(2026),
      source: source.id,
    );
    await tester.pumpWidget(
      MaterialApp(home: MangaReaderPage(novelId: novel, ord: 1)),
    );
    final list = find.byType(ListView);
    for (var i = 0; i < 100 && list.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    /// The page (from 1) at the middle of the screen: its picture, or the
    /// number its placeholder shows. Null at the end of the chapter.
    int? current() {
      // Not through [tester]: it refuses calls in the middle of a gesture.
      Rect rect(Finder f) {
        final box = f.evaluate().first.renderObject! as RenderBox;
        return box.localToGlobal(Offset.zero) & box.size;
      }

      final middle = rect(find.byType(MaterialApp)).center.dy;
      for (var page = 1; page <= _count; page++) {
        final at = find.byWidgetPredicate(
          (w) => w is Image && w.semanticLabel == 'Page $page',
        );
        final waiting = find.ancestor(
          of: find.text('$page'),
          matching: find.byType(AspectRatio),
        );
        for (final f in [at, waiting]) {
          if (f.evaluate().isEmpty) continue;
          final box = rect(f);
          if (box.top <= middle && box.bottom > middle) return page;
        }
      }
      return null;
    }

    final skips = <String>[];
    var last = current() ?? 1;
    var watching = true;
    void watch(Duration _) {
      if (!watching) return;
      final now = current();
      if (now != null) {
        if ((now - last).abs() > 1) skips.add('$last -> $now');
        last = now;
      }
      binding.addPostFrameCallback(watch);
    }

    binding.addPostFrameCallback(watch);
    final position = tester
        .state<ScrollableState>(
          find.descendant(of: list, matching: find.byType(Scrollable)),
        )
        .position;

    // As someone impatient does: one fling on top of the other.
    Future<bool> flingUntil(double dy, bool Function() done) async {
      for (var i = 0; i < 90 && !done(); i++) {
        await tester.fling(list, Offset(0, dy), 6000);
        await tester.pump(const Duration(milliseconds: 150));
      }
      await tester.pump(const Duration(seconds: 1));
      return done();
    }

    expect(
      await flingUntil(-350, () => find.text('END OF').evaluate().isNotEmpty),
      isTrue,
      reason: 'stuck at page $last',
    );
    expect(last, _count);
    expect(
      await flingUntil(350, () => position.pixels <= 0),
      isTrue,
      reason: 'stuck at page $last',
    );
    expect(last, 1);
    watching = false;
    expect(skips, isEmpty);

    // Reopened in the middle: the pages behind weren't loaded yet.
    await db.setPointer(novel, 1);
    await db.saveScroll(novel, 1, .6);
    await tester.pumpWidget(const SizedBox());
    await db.setPointer(novel, 1);
    await db.saveScroll(novel, 1, .6);
    await tester.pumpWidget(
      MaterialApp(home: MangaReaderPage(novelId: novel, ord: 1)),
    );
    for (var i = 0; i < 100 && list.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pump(const Duration(milliseconds: 100));
    last = current()!;
    expect(last, inInclusiveRange(6, 9));
    watching = true;
    binding.addPostFrameCallback(watch);
    for (var i = 0; i < 4; i++) {
      await tester.fling(list, const Offset(0, 350), 6000);
      await tester.pump(const Duration(milliseconds: 700));
    }
    watching = false;
    expect(skips, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 500));
  });
}
