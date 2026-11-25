// Fixtures captured from freewebnovel.com on 2026-11-21.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shoko/browser_client.dart';
import 'package:shoko/freewebnovel.dart';
import 'package:shoko/models.dart';

String fx(String name) => File('test/fixtures/$name').readAsStringSync();

String ch(int n) => 'https://freewebnovel.com/novel/x/chapter-$n';

/// Synthetic site: 6 chapters, 2 per page.
String indexJson(int page) => jsonEncode({
  'code': 200,
  'html': [page * 2 - 1, page * 2]
      .map((n) => '<li><a href="/novel/x/chapter-$n" title="C$n">C$n</a></li>')
      .join(),
  'page': page,
  'totalPage': 3,
});

void main() {
  final throwsParse = throwsA(isA<ParseException>());
  final throwsFetch = throwsA(isA<FetchException>());

  group('extractor', () {
    test('slugFromInput', () {
      expect(
        slugFromInput('https://freewebnovel.com/novel/bollywoods-king'),
        'bollywoods-king',
      );
      expect(
        slugFromInput('freewebnovel.com/novel/bollywoods-king/chapter-3'),
        'bollywoods-king',
      );
      expect(slugFromInput('bollywoods king'), isNull);
    });

    test('parseNovel', () {
      final n = parseNovel(fx('novel.html'), 'bollywoods-king');
      expect(n.title, 'Bollywoods King');
      expect(n.coverUrl, startsWith('https://freewebnovel.com/'));
      expect(
        n.latestChapterUrl,
        startsWith('https://freewebnovel.com/novel/bollywoods-king/chapter-'),
      );
      // Novel page data (screen 06): author, status and synopsis.
      expect(n.author, isNotEmpty);
      expect(n.status, isNotEmpty);
      expect(n.synopsis.length, greaterThan(40));
      expect(n.synopsis, isNot(contains('<')));
    });

    test('sketchChapters builds the whole list from the novel page, with '
        'the same links as the index', () {
      final page = fx('novel.html');
      final sketch = sketchChapters(page, 'bollywoods-king')!;
      final index = parseIndexJson(fx('index_all.json')).chapters;
      expect(sketch.map((c) => c.url), index.map((c) => c.url));
      // The page lists the first 40 and the newest 6: those have their title.
      expect(sketch.first.title, index.first.title);
      expect(sketch[39].title, index[39].title);
      expect(sketch.last.title, index.last.title);
      // The ones in between wait for the index with a placeholder.
      expect(sketch[49].title, 'Chapter 50');
    });

    test('sketchChapters gives up when the page is not what it expects', () {
      final page = fx('novel.html');
      // A link that isn't the chapter's number.
      expect(
        sketchChapters(
          page.replaceFirst(
            '/novel/bollywoods-king/chapter-3"',
            '/novel/bollywoods-king/chapter-3-5"',
          ),
          'bollywoods-king',
        ),
        isNull,
      );
      // A count that doesn't match the newest chapter.
      expect(
        sketchChapters(
          page.replaceFirst('C.41 - C.75', 'C.41 - C.80'),
          'bollywoods-king',
        ),
        isNull,
      );
      expect(sketchChapters('<html></html>', 'x'), isNull);
    });

    test('parseIndexJson: ascending order and last = last of the novel', () {
      final p = parseIndexJson(fx('index_all.json'));
      final n = parseNovel(fx('novel.html'), 'bollywoods-king');
      expect(p.totalPage, 1);
      expect(
        p.chapters.first.url,
        'https://freewebnovel.com/novel/bollywoods-king/chapter-1',
      );
      expect(p.chapters.first.title, startsWith('Chapter 1'));
      expect(p.chapters.last.url, n.latestChapterUrl);
    });

    test('parseChapter', () {
      final c = parseChapter(fx('chapter.html'));
      expect(c.title, startsWith('Chapter 1'));
      expect(c.text.length, greaterThan(500));
      expect(c.text, isNot(contains('<')));
      expect(c.text, contains('\n\n'));
      // The date comes from the page's structured data (dateModified).
      expect(c.date!.toUtc(), DateTime.utc(2026, 11, 20, 8, 1, 49));
      expect(
        parseChapter('<div id="article"><p>Just text.</p></div>').date,
        isNull,
      );
    });

    test('search: the wait notice from the site is not "no results"', () async {
      const wait =
          '<div class="rank-empty">Please wait 3 seconds before searching again.</div>';
      expect(() => parseSearch(wait), throwsA(isA<FetchException>()));

      // On the network: waits and retries once; if it persists, it is an error.
      var calls = 0;
      final once = MockClient((_) async {
        calls++;
        return http.Response.bytes(
          utf8.encode(calls == 1 ? wait : fx('search.html')),
          200,
        );
      });
      expect(
        await search('king', client: once, retryAfter: Duration.zero),
        isNotEmpty,
      );
      expect(calls, 2);
      final always = MockClient((_) async => http.Response(wait, 200));
      await expectLater(
        search('king', client: always, retryAfter: Duration.zero),
        throwsA(isA<FetchException>()),
      );
    });

    test('parseSearch', () {
      final r = parseSearch(fx('search.html'));
      expect(r, isNotEmpty);
      for (final s in r) {
        expect(s.slug, isNot(contains('/')));
        expect(s.title, isNotEmpty);
        expect(s.coverUrl, startsWith('https://freewebnovel.com/'));
      }
      expect(parseSearch('<html><body></body></html>'), isEmpty);
    });

    test('unexpected structure throws ParseException', () {
      expect(() => parseNovel('<html></html>', 'x'), throwsParse);
      expect(() => parseChapter('<html></html>'), throwsParse);
      expect(() => parseChapter('<div id="article"></div>'), throwsParse);
      expect(() => parseIndexJson('<html></html>'), throwsParse);
      expect(() => parseIndexJson('{"code":500}'), throwsParse);
      expect(
        () => parseIndexJson('{"code":200,"html":"","totalPage":1}'),
        throwsParse,
      );
    });
  });

  group('network', () {
    test('challenge page with 200 becomes FetchException', () {
      final c = MockClient(
        (_) async => http.Response(fx('challenge.html'), 200),
      );
      expect(fetchHtml(Uri.parse(baseUrl), client: c), throwsFetch);
    });

    test('non-200 status becomes FetchException', () {
      final c = MockClient((_) async => http.Response('x', 503));
      expect(fetchHtml(Uri.parse(baseUrl), client: c), throwsFetch);
    });

    test('SiteClient connects directly under its own name; the browser only '
        'after the site refuses', () async {
      final seen = <String>[];
      var refuse = false;
      final direct = MockClient((r) async {
        seen.add('direct as ${r.headers['User-Agent']}');
        return refuse ? http.Response('no', 403) : http.Response('ok', 200);
      });
      final browser = MockClient((r) async {
        seen.add('browser');
        return http.Response('from the browser', 200);
      });
      final c = SiteClient(direct: direct, browser: browser);
      expect(await fetchHtml(Uri.parse(baseUrl), client: c), 'ok');
      expect(seen, ['direct as $directUserAgent']);

      refuse = true;
      seen.clear();
      expect(
        await fetchHtml(Uri.parse(baseUrl), client: c),
        'from the browser',
      );
      expect(seen, ['direct as $directUserAgent', 'browser']);

      // Refused once: the browser is used for a while, without asking again.
      refuse = false;
      seen.clear();
      expect(
        await fetchHtml(Uri.parse(baseUrl), client: c),
        'from the browser',
      );
      expect(seen, ['browser']);

      // A verification page with 200 is a refusal too.
      final challenged = SiteClient(
        direct: MockClient(
          (_) async => http.Response(fx('challenge.html'), 200),
        ),
        browser: browser,
      );
      expect(
        await fetchHtml(Uri.parse(baseUrl), client: challenged),
        'from the browser',
      );

      // A search's form goes along on the direct connection.
      late String body;
      final posting = SiteClient(
        direct: MockClient((r) async {
          body = r.body;
          return http.Response('<html></html>', 200);
        }),
        browser: browser,
      );
      expect(await search('king', client: posting), isEmpty);
      expect(body, 'keyword=king');
    });

    test(
      '429 waits and asks again; gives up after the waits run out',
      () async {
        tooManyWaits = const [Duration.zero, Duration.zero];
        var calls = 0;
        final once = MockClient(
          (_) async =>
              ++calls == 1 ? http.Response('x', 429) : http.Response('ok', 200),
        );
        expect(await fetchHtml(Uri.parse(baseUrl), client: once), 'ok');
        expect(calls, 2);
        calls = 0;
        final always = MockClient((_) async {
          calls++;
          return http.Response('x', 429);
        });
        await expectLater(
          fetchHtml(Uri.parse(baseUrl), client: always),
          throwsFetch,
        );
        expect(calls, 3);
      },
    );

    test('real pages are not mistaken for a challenge', () async {
      for (final f in [
        'novel.html',
        'chapter.html',
        'chapter_last.html',
        'search.html',
      ]) {
        final c = MockClient(
          (_) async => http.Response.bytes(utf8.encode(fx(f)), 200),
        );
        expect(
          await fetchHtml(Uri.parse(baseUrl), client: c),
          isNotEmpty,
          reason: f,
        );
      }
    });

    test('sends a browser User-Agent', () async {
      late http.Request seen;
      final c = MockClient((r) async {
        seen = r;
        return http.Response('ok', 200);
      });
      await fetchHtml(Uri.parse(baseUrl), client: c);
      expect(seen.headers['User-Agent'], userAgent);
    });

    test('search POSTs with keyword', () async {
      late http.Request seen;
      final c = MockClient((r) async {
        seen = r;
        return http.Response('<html></html>', 200);
      });
      expect(await search('king', client: c), isEmpty);
      expect(seen.method, 'POST');
      expect(seen.url.path, '/search');
      expect(seen.body, 'keyword=king');
    });

    group('index', () {
      late List<String> pages;
      late MockClient c;
      setUp(() {
        pages = [];
        c = MockClient((r) async {
          final p = r.url.queryParameters['page']!;
          pages.add(p);
          return http.Response(indexJson(int.parse(p)), 200);
        });
      });

      test('fetchAllChapters joins the pages in order', () async {
        final all = await fetchAllChapters('x', client: c);
        expect(all.map((e) => e.url), [for (var n = 1; n <= 6; n++) ch(n)]);
      });

      test('fetchNewChapters returns only the later ones', () async {
        final r = await fetchNewChapters('x', ch(4), client: c);
        expect(r.map((e) => e.url), [ch(5), ch(6)]);
        expect(pages, ['1', '3', '2']);
      });

      test('fetchNewChapters with nothing new', () async {
        expect(await fetchNewChapters('x', ch(6), client: c), isEmpty);
        expect(pages, ['1', '3']);
      });

      test(
        'last known one is gone: ParseException after seeing everything once',
        () async {
          await expectLater(
            fetchNewChapters('x', ch(99), client: c),
            throwsParse,
          );
          expect(pages, ['1', '3', '2']);
        },
      );
    });
  });
}
