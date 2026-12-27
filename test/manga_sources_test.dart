import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jsf/jsf.dart';
import 'package:shoko/direct_runner.dart';
import 'package:shoko/script_source.dart';
import 'package:shoko/source_install.dart';
import 'package:shoko/source_repo.dart';

void main() {
  String? skip;
  try {
    JsRuntime().dispose();
  } on Object {
    skip = 'Set JSF_LIBRARY_PATH for QuickJS';
  }

  test(
    'Ranobes offers the browser check for a captcha, not for a pause',
    () async {
      var body =
          '<title>Just a moment...</title><div class="vb-custom-captcha">';
      final runner = DirectScriptRunner(
        const ['https://ranobes.top'],
        File('tool/sources/ranobes/ranobes.js').readAsStringSync(),
        domSource: () => File('assets/js/dom.js').readAsString(),
        transport: SiteTransport(
          client: MockClient(
            (_) async =>
                http.Response(body, 503, headers: {'retry-after': '60'}),
          ),
        ),
      );
      addTearDown(runner.dispose);
      Matcher fails({required bool blocked}) => throwsA(
        isA<ScriptError>().having((e) => e.blocked, 'blocked', blocked),
      );
      await expectLater(
        runner.call('search', ['shadow slave']),
        fails(blocked: true),
      );
      body = '<title>Just a moment...</title>';
      await expectLater(
        runner.call('search', ['shadow slave']),
        fails(blocked: false),
      );
    },
    skip: skip,
  );

  for (final name in ['asurascans', 'manganato']) {
    final script = File('tool/sources/$name/$name.js').readAsStringSync();
    final source = parseSourceFile(script, '$name.js').sources.single;
    final origins = source.origins;
    final site = origins.first;
    final asura = name == 'asurascans';
    const key = 'a-story-12345678';
    final link = '$site/${asura ? "comics" : "manga"}/$key';
    final prefix = '$link/chapter${asura ? "/" : "-"}';

    test('$name imports as a standalone English manga source', () {
      expect(source.id, 'shoko/$name');
      expect(source.lang, 'en');
      expect(scriptKind(script), 'manga');
    });

    if (asura) {
      test('Asura navigates to public chapters in browser mode', () async {
        // Model the WebView case where navigation works but fetch is blocked.
        final runner = DirectScriptRunner(
          origins,
          '''
let active = false;
globalThis.document = {
  createElement(tag) {
    if (tag !== 'iframe' || active) throw new Error('Unexpected frame');
    active = true;
    return {remove() { active = false; }};
  },
  body: {
    appendChild(frame) {
      const doc = new DOMParser().parseFromString(
        '<html><body><img alt="Page 1" src="/1.webp"></body></html>', 'text/html');
      doc.location = new URL(frame.src);
      doc.title = frame.src.endsWith('/2') ? 'Just a moment...' : 'Chapter';
      frame.contentDocument = doc;
      frame.onload();
    }
  }
};
$script
''',
          domSource: () => File('assets/js/dom.js').readAsString(),
          transport: SiteTransport(
            client: MockClient(
              (_) async => http.Response('Access denied', 403),
            ),
          ),
        );
        addTearDown(runner.dispose);
        await expectLater(
          runner.call('pages', ['${prefix}2']),
          throwsA(
            isA<ScriptError>().having((e) => e.blocked, 'challenge', true),
          ),
        );
        final pages = checkPages(
          await runner.call('pages', ['${prefix}1']),
          origins,
        );
        expect(pages.single.image, '$site/1.webp');
      }, skip: skip);
    }

    test('$name parses search, updates, and pages in the app engine', () async {
      String? forbidden;
      final runner = DirectScriptRunner(
        origins,
        script,
        domSource: () => File('assets/js/dom.js').readAsString(),
        transport: SiteTransport(
          client: MockClient((req) async {
            final url = req.url;
            String body;
            if (forbidden != null) {
              return http.Response(forbidden, 403);
            }
            if (url.path == '/api/series') {
              final second = url.queryParameters['offset'] == '20';
              body = second
                  ? '{"data":[{"title":"Next","slug":"next"}],"meta":{"has_more":false}}'
                  : '{"data":[{"title":"A Story","public_url":"/comics/$key","cover":"https://cdn.asurascans.com/a.webp"}],"meta":{"has_more":true}}';
            } else if (url.path == '/home/search/json') {
              body =
                  '[{"name":"A Story","slug":"$key","thumb":"https://img-r1.2xstorage.com/thumb/a.webp"}]';
            } else if (url.path.startsWith('/manga-list/')) {
              final host = url.path.endsWith('hot-manga')
                  ? 'imgs-2.2xstorage.com'
                  : 'storage.waitst.com';
              body = url.queryParameters['page'] == '2'
                  ? '<a class="list-story-item" href="/manga/next" title="Next"></a>'
                  : '<a class="list-story-item" href="$link" title="A Story"><img src="https://$host/thumb/a.webp"></a>'
                        '<a href="${url.path}?page=2">2</a>';
            } else if (url.path.endsWith('/chapters')) {
              body = url.queryParameters['offset'] == '0'
                  ? '{"data":{"pagination":{"offset":0,"has_more":true},"chapters":[{"chapter_slug":"chapter-2","chapter_name":"Chapter 2"}]}}'
                  : '{"data":{"pagination":{"offset":1,"has_more":false},"chapters":[{"chapter_slug":"chapter-1-5","chapter_name":"Chapter 1.5"},{"chapter_slug":"chapter-1","chapter_name":"Chapter 1"}]}}';
            } else if (url.toString() == link) {
              body =
                  '<div class="manga-info-text"><h1>A Story</h1></div>'
                  '<a href="${prefix}2">Chapter 2</a><a href="${prefix}1">First Chapter</a>'
                  '<a href="${prefix}3">Chapter 3 Locked</a>'
                  '<astro-island props=\'{"chapters":[1,[[0,{"number":[0,4],"is_premium":[0,true]}],[0,{"number":[0,2],"is_premium":[0,false]}]]]}\'></astro-island>'
                  '<a href="${prefix}4">Chapter 4</a>'
                  '<a href="${prefix}1.5">Chapter 1.5</a><a href="${prefix}1">Chapter 1</a>';
            } else if (url.toString() == '${prefix}4') {
              body = '<div>Checking chapter access</div>';
            } else if (url.toString() == '${prefix}1') {
              body =
                  '<img src="/banner"><div class="container-chapter-reader">'
                  '<img alt="Page 1 - Chapter 1" src="https://example.org/a.webp">'
                  '<img alt="Page 2 - Chapter 1" data-src="https://example.org/b.webp"></div>';
            } else {
              return http.Response('not found', 404);
            }
            return http.Response(
              body.startsWith('<') ? '<html><body>$body</body></html>' : body,
              200,
            );
          }),
        ),
      );
      addTearDown(runner.dispose);
      for (final op in ['search', 'popular', 'latest']) {
        final result = checkSearch(
          await runner.call(op, op == 'search' ? ['A story'] : []),
          source.id,
          origins,
        );
        expect(result.single.slug, key);
        if (!asura) {
          final host = switch (op) {
            'popular' => 'imgs-2.2xstorage.com',
            'latest' => 'storage.waitst.com',
            _ => 'img-r1.2xstorage.com',
          };
          expect(result.single.coverUrl, 'https://$host/thumb/a.webp');
        }
      }
      for (final op in ['popular', 'latest']) {
        final first = await runner.call(op, [1]) as Map;
        expect(first['hasMore'], isTrue);
        expect(
          checkSearch(first['results'], source.id, origins).single.slug,
          key,
        );
        final last = await runner.call(op, [2]) as Map;
        expect(last['hasMore'], isFalse);
        expect(
          checkSearch(last['results'], source.id, origins).single.slug,
          'next',
        );
      }
      expect(await runner.call('fromUrl', ['${prefix}1']), key);
      expect(
        await runner.call('fromUrl', ['https://example.org/manga/x']),
        isNull,
      );
      final info = checkNovelInfo(
        await runner.call('novel', [key]),
        key,
        origins,
      );
      expect(info.title, 'A Story');
      expect(info.latestChapterUrl, '${prefix}2');
      if (asura) {
        expect(info.lockedChapters, {
          '${prefix}3': 'Chapter 3',
          '${prefix}4': 'Chapter 4',
        });
        await expectLater(
          runner.call('pages', ['${prefix}4']),
          throwsA(
            isA<ScriptError>()
                .having((e) => e.blocked, 'verification', false)
                .having(
                  (e) => e.message,
                  'access',
                  contains('not yet available'),
                ),
          ),
        );
      }
      final chapters = checkChapters(
        await runner.call('chapters', [key, null]),
        origins,
      );
      expect(chapters.map((c) => c.title), [
        'Chapter 1',
        'Chapter 1.5',
        'Chapter 2',
      ]);
      final updates = checkChapters(
        await runner.call('chapters', [key, chapters[1].url]),
        origins,
      );
      expect(updates.single.url, info.latestChapterUrl);
      final pages = checkPages(
        await runner.call('pages', [chapters.first.url]),
        origins,
      );
      expect(pages.map((p) => p.image), [
        'https://example.org/a.webp',
        'https://example.org/b.webp',
      ]);
      expect(pages.first.referer, '$site/');
      forbidden = '<title>Just a moment...</title>';
      await expectLater(
        runner.call('pages', [chapters.first.url]),
        throwsA(
          isA<ScriptError>().having((e) => e.blocked, 'verification', true),
        ),
      );
      if (asura) {
        forbidden = 'Access denied';
        await expectLater(
          runner.call('pages', [chapters.first.url]),
          throwsA(
            isA<ScriptError>()
                .having((e) => e.blocked, 'verification', false)
                .having((e) => e.message, 'status', contains('403')),
          ),
        );
      }
    }, skip: skip);
  }
}
