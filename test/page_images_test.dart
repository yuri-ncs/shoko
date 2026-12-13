import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shoko/models.dart';
import 'package:shoko/page_images.dart';
import 'package:shoko/source_repo.dart';

void main() {
  group('PageImages', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('shoko-pages-test'));
    tearDown(() => dir.deleteSync(recursive: true));

    test(
      'fetches a picture once, under the app\'s name, and keeps it',
      () async {
        final seen = <http.Request>[];
        final images = PageImages(
          dir: dir,
          client: MockClient((r) async {
            seen.add(r);
            return http.Response.bytes([1, 2, 3], 200);
          }),
        );
        const url = 'https://cdn.example/a/1.png';
        expect(await images.get(url, referer: 'https://site.example/'), [
          1,
          2,
          3,
        ]);
        expect(await images.get(url), [1, 2, 3]);
        expect(seen.length, 1); // the second time came from disk
        expect(seen.single.headers['User-Agent'], pageImageUserAgent);
        expect(seen.single.headers['Referer'], 'https://site.example/');
      },
    );

    test('a refusal is an error and leaves nothing behind; 429 asks again; '
        'only HTTPS', () async {
      final refused = PageImages(
        dir: dir,
        client: MockClient((_) async => http.Response('no', 403)),
      );
      await expectLater(
        refused.get('https://cdn.example/x.png'),
        throwsA(isA<FetchException>()),
      );
      expect(dir.listSync(), isEmpty);

      // A wrong address that answers with something huge isn't held whole.
      final huge = PageImages(
        dir: dir,
        client: MockClient(
          (_) async => http.Response.bytes(Uint8List(maxPictureBytes + 1), 200),
        ),
      );
      await expectLater(
        huge.get('https://cdn.example/huge.png'),
        throwsA(isA<FetchException>()),
      );
      expect(dir.listSync(), isEmpty);

      var calls = 0;
      final busy = PageImages(
        dir: dir,
        client: MockClient(
          (_) async => ++calls == 1
              ? http.Response('slow down', 429)
              : http.Response.bytes([9], 200),
        ),
      );
      expect(await busy.get('https://cdn.example/y.png'), [9]);
      expect(calls, 2);

      await expectLater(
        busy.get('http://cdn.example/z.png'),
        throwsA(isA<ParseException>()),
      );
    });

    test(
      'sweep deletes what was kept for longer than the cache allows',
      () async {
        final images = PageImages(
          dir: dir,
          keep: const Duration(hours: 1),
          client: MockClient((_) async => http.Response.bytes([1], 200)),
        );
        await images.get('https://cdn.example/old.png');
        expect(await images.sweep(), 0);
        final later = DateTime.now().add(const Duration(hours: 2));
        expect(await images.sweep(now: later), 1);
        expect(dir.listSync(), isEmpty);
      },
    );

    test(
      'sweep keeps the cache under its size, the least used going first',
      () async {
        final images = PageImages(
          dir: dir,
          maxBytes: 2,
          client: MockClient((_) async => http.Response.bytes([1], 200)),
        );
        for (final n in ['a', 'b', 'c']) {
          await images.get('https://cdn.example/$n.png');
        }
        final old = DateTime.now().subtract(const Duration(minutes: 5));
        for (final f in dir.listSync().whereType<File>()) {
          f.setLastModifiedSync(old);
        }
        await images.get('https://cdn.example/a.png'); // used again: kept
        await pumpEventQueue();
        expect(await images.sweep(), 1);
        expect(dir.listSync().length, 2);
        // "a" is still on disk: asking again doesn't hit the network.
        var calls = 0;
        final again = PageImages(
          dir: dir,
          client: MockClient((_) async {
            calls++;
            return http.Response.bytes([1], 200);
          }),
        );
        await again.get('https://cdn.example/a.png');
        expect(calls, 0);
      },
    );
  });

  group('PageQueue', () {
    test('a strip resumed far in loads near where it resumed, not every page '
        'before it', () async {
      final started = <int>[];
      final queue = PageQueue(count: 200, load: (i) async => started.add(i))
        ..focusOn(150);
      for (var i = 0; i < 150; i++) {
        queue.want(i);
      }
      await pumpEventQueue();
      expect(started.every((i) => i >= 140), isTrue, reason: '$started');
      expect(started.take(3), [150, 151, 152]);
    });

    test('loads from the page being looked at onwards, a few at a time, and a '
        'jump moves the order with it', () async {
      final started = <int>[];
      final gates = <int, Completer<void>>{};
      final queue = PageQueue(
        count: 12,
        parallel: 2,
        ahead: 2,
        load: (i) {
          started.add(i);
          return (gates[i] = Completer<void>()).future;
        },
      );
      Future<void> finish(int i) async {
        gates[i]!.complete();
        await pumpEventQueue();
      }

      // Opening the chapter: the first page and the next, two at a time.
      queue.focusOn(0);
      expect(started, [0, 1]);
      await finish(0);
      expect(started, [0, 1, 2]);

      // Pages 3 and 4 came on screen, then the reader jumped to page 8.
      queue
        ..want(3)
        ..want(4)
        ..focusOn(8);
      await finish(1);
      await finish(2);
      // Where the reader is now comes before what was left behind.
      expect(started, [0, 1, 2, 8, 9]);
      await finish(8);
      await finish(9);
      // The page after those, and with nothing else close ahead, the nearest
      // of the ones left behind.
      expect(started.sublist(5), [10, 4]);
      await finish(10);
      await finish(4);
      expect(started.sublist(7), [3]);

      // What is loading or loaded doesn't start twice.
      queue
        ..want(0)
        ..focusOn(8);
      expect(started.where((i) => i == 0 || i == 8).length, 2);

      // A page that failed loads again when asked for; a closed queue is done.
      queue
        ..forget(0)
        ..want(0);
      expect(started.where((i) => i == 0).length, 2);
      queue
        ..forget(1)
        ..close()
        ..want(1);
      expect(started.where((i) => i == 1).length, 1);
    });
  });

  group('pages from a script', () {
    const origins = ['https://site.example'];
    test('a picture can live anywhere over HTTPS; a page address and a referer '
        'are the source\'s own', () {
      final pages = checkPages([
        {'image': 'https://cdn.other.example/1.jpg'},
        {'url': 'https://site.example/ch/1/2'},
        {
          'image': 'https://cdn.other.example/3.jpg',
          'referer': 'https://site.example/',
        },
      ], origins);
      expect(
        [for (final p in pages) (p.image, p.url, p.referer)],
        [
          ('https://cdn.other.example/1.jpg', '', null),
          (null, 'https://site.example/ch/1/2', null),
          ('https://cdn.other.example/3.jpg', '', 'https://site.example/'),
        ],
      );
      for (final bad in <Object?>[
        <Object?>[], // a chapter has pages
        [<String, Object?>{}], // neither a picture nor an address
        [
          {'image': 'http://cdn.other.example/1.jpg'},
        ],
        [
          {'url': 'https://elsewhere.example/2'},
        ],
        [
          {
            'image': 'https://cdn.other.example/1.jpg',
            'referer': 'https://elsewhere.example/',
          },
        ],
        'not a list',
      ]) {
        expect(
          () => checkPages(bad, origins),
          throwsA(isA<SourceResultException>()),
          reason: '$bad',
        );
      }
      expect(
        checkPageImage(' https://cdn.example/9.png '),
        'https://cdn.example/9.png',
      );
      expect(
        () => checkPageImage('ftp://cdn.example/9.png'),
        throwsA(isA<SourceResultException>()),
      );
    });

    test('the script header says whether a source reads pictures', () {
      String script(String extra) =>
          '// ==ShokoSource==\n// @id a/b\n$extra// ==/ShokoSource==\n'
          'registerSource({});';
      expect(scriptKind(script('// @type manga\n')), 'manga');
      expect(scriptKind(script('// @type  Manga \n')), 'manga');
      expect(scriptKind(script('// @type novel\n')), 'novel');
      expect(scriptKind(script('')), 'novel');
      expect(scriptHeader(script('// @engine browser\n'), 'engine'), 'browser');
      expect(scriptHeader(script(''), 'engine'), isNull);
      // Only the header counts: the word in the code doesn't.
      expect(scriptKind('// @type manga\nregisterSource({});'), 'novel');
    });
  });
}
