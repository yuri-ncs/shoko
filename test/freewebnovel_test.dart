// Fixtures capturadas de freewebnovel.com em 2026-11-21.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shoko/freewebnovel.dart';
import 'package:shoko/models.dart';

String fx(String name) => File('test/fixtures/$name').readAsStringSync();

String ch(int n) => 'https://freewebnovel.com/novel/x/chapter-$n';

/// Site sintético: 6 capítulos, 2 por página.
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

  group('extrator', () {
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
      // Dados da página da obra (tela 06): autor, situação e sinopse.
      expect(n.author, isNotEmpty);
      expect(n.status, isNotEmpty);
      expect(n.synopsis.length, greaterThan(40));
      expect(n.synopsis, isNot(contains('<')));
    });

    test('parseIndexJson: ordem crescente e último = último da novel', () {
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
      // A data vem dos dados estruturados da página (dateModified).
      expect(c.date!.toUtc(), DateTime.utc(2026, 11, 20, 8, 1, 49));
      expect(
        parseChapter('<div id="article"><p>Só texto.</p></div>').date,
        isNull,
      );
    });

    test('busca: o aviso de espera do site não é "nenhum resultado"', () async {
      const wait =
          '<div class="rank-empty">Please wait 3 seconds before searching again.</div>';
      expect(() => parseSearch(wait), throwsA(isA<FetchException>()));

      // Na rede: espera e tenta de novo uma vez; se insistir, vira erro.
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

    test('estrutura inesperada lança ParseException', () {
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

  group('rede', () {
    test('página de desafio com 200 vira FetchException', () {
      final c = MockClient(
        (_) async => http.Response(fx('challenge.html'), 200),
      );
      expect(fetchHtml(Uri.parse(baseUrl), client: c), throwsFetch);
    });

    test('status diferente de 200 vira FetchException', () {
      final c = MockClient((_) async => http.Response('x', 503));
      expect(fetchHtml(Uri.parse(baseUrl), client: c), throwsFetch);
    });

    test('páginas reais não são confundidas com desafio', () async {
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

    test('envia User-Agent de navegador', () async {
      late http.Request seen;
      final c = MockClient((r) async {
        seen = r;
        return http.Response('ok', 200);
      });
      await fetchHtml(Uri.parse(baseUrl), client: c);
      expect(seen.headers['User-Agent'], userAgent);
    });

    test('search faz POST com keyword', () async {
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

    group('índice', () {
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

      test('fetchAllChapters junta as páginas em ordem', () async {
        final all = await fetchAllChapters('x', client: c);
        expect(all.map((e) => e.url), [for (var n = 1; n <= 6; n++) ch(n)]);
      });

      test('fetchNewChapters devolve só os posteriores', () async {
        final r = await fetchNewChapters('x', ch(4), client: c);
        expect(r.map((e) => e.url), [ch(5), ch(6)]);
        expect(pages, ['1', '3', '2']);
      });

      test('fetchNewChapters sem novidades', () async {
        expect(await fetchNewChapters('x', ch(6), client: c), isEmpty);
        expect(pages, ['1', '3']);
      });

      test(
        'último conhecido sumiu: ParseException após ver tudo uma vez',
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
