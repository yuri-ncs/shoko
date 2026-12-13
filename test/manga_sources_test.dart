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

    test('$name parses search, updates, and pages in the app engine', () async {
      var blocked = false;
      final runner = DirectScriptRunner(
        origins,
        script,
        domSource: () => File('assets/js/dom.js').readAsString(),
        transport: SiteTransport(
          client: MockClient((req) async {
            final url = req.url;
            String body;
            if (blocked) {
              return http.Response('<title>Just a moment...</title>', 403);
            }
            if (url.path == '/api/series') {
              body =
                  '{"data":[{"title":"A Story","public_url":"/comics/$key","cover":"https://cdn.asurascans.com/a.webp"}]}';
            } else if (url.path == '/home/search/json') {
              body =
                  '[{"name":"A Story","slug":"$key","thumb":"https://img-r1.2xstorage.com/thumb/a.webp"}]';
            } else if (url.path.startsWith('/manga-list/')) {
              body =
                  '<a class="list-story-item" href="$link" title="A Story"><img src="/thumb.jpg"></a>';
            } else if (url.path.endsWith('/chapters')) {
              body = url.queryParameters['offset'] == '0'
                  ? '{"data":{"pagination":{"offset":0,"has_more":true},"chapters":[{"chapter_slug":"chapter-2","chapter_name":"Chapter 2"}]}}'
                  : '{"data":{"pagination":{"offset":1,"has_more":false},"chapters":[{"chapter_slug":"chapter-1-5","chapter_name":"Chapter 1.5"},{"chapter_slug":"chapter-1","chapter_name":"Chapter 1"}]}}';
            } else if (url.toString() == link) {
              body =
                  '<div class="manga-info-text"><h1>A Story</h1></div>'
                  '<a href="${prefix}2">Chapter 2</a><a href="${prefix}1">First Chapter</a>'
                  '<a href="${prefix}3">Chapter 3 Locked</a>'
                  '<a href="${prefix}1.5">Chapter 1.5</a><a href="${prefix}1">Chapter 1</a>';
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
      blocked = true;
      await expectLater(
        runner.call('pages', [chapters.first.url]),
        throwsA(
          isA<ScriptError>().having((e) => e.blocked, 'verification', true),
        ),
      );
    }, skip: skip);
  }
}
