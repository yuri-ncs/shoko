// The engine is native code. On a computer the tests need its library:
//   JSF_LIBRARY_PATH=<pub cache>/hosted/pub.dev/jsf-<version>/windows/jsf.dll
// (the package ships it). Without it these tests are skipped.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jsf/jsf.dart';
import 'package:shoko/direct_runner.dart';
import 'package:shoko/script_source.dart';

String? _noEngine() {
  try {
    JsRuntime().dispose();
    return null;
  } on Object catch (e) {
    return 'JavaScript engine not available here ($e); set JSF_LIBRARY_PATH';
  }
}

Future<String> _dom() => File('assets/js/dom.js').readAsString();

class _FakeBrowser extends ScriptRunner {
  final calls = <String>[];
  @override
  Future<Object?> call(String op, List<Object?> args) async {
    calls.add(op);
    return 'from the browser';
  }
}

void main() {
  final skip = _noEngine();

  test(
    'the engine runs apart: reading a big page does not hold the app',
    () async {
      // A novel index as sites serve it: 2,000 chapter rows, about 300 KB.
      final rows = [
        for (var i = 1; i <= 2000; i++)
          '<li><a href="/novel/x/chapter-$i"><span class="t">Chapter $i: a '
              'title long enough</span></a></li>',
      ].join();
      final runner = DirectScriptRunner(
        ['https://site.example'],
        '''
registerSource({
  async chapters(key) {
    const r = await fetch('/novel/' + key);
    const doc = new DOMParser().parseFromString(await r.text(), 'text/html');
    return [...doc.querySelectorAll('li a')].map((a) => ({
      title: a.querySelector('.t').textContent,
      url: new URL(a.getAttribute('href'), location.href).href,
    }));
  },
});''',
        transport: SiteTransport(
          client: MockClient((_) async => http.Response('<ul>$rows</ul>', 200)),
        ),
        domSource: _dom,
      );
      // The longest the app's isolate went without running a 1 ms timer.
      var last = DateTime.now(), worst = Duration.zero;
      final tick = Timer.periodic(const Duration(milliseconds: 1), (_) {
        final now = DateTime.now();
        if (now.difference(last) > worst) worst = now.difference(last);
        last = now;
      });
      final list = await runner.call('chapters', ['x']) as List;
      tick.cancel();
      runner.dispose();
      expect(list, hasLength(2000));
      // On the same engine run inside the app's isolate this was over 1 s.
      expect(worst, lessThan(const Duration(milliseconds: 150)));
    },
    skip: skip,
  );

  test('a script reaches its site directly: answers, cookies kept and sent, '
      'the app\'s own name, and nothing outside its sites', () async {
    final seen = <http.BaseRequest>[];
    final transport = SiteTransport(
      client: MockClient((r) async {
        seen.add(r);
        if (r.url.path == '/login') {
          return http.Response(
            '{}',
            200,
            headers: {'set-cookie': 'sid=abc; Path=/'},
          );
        }
        return http.Response(
          '{"items": ["${r.url.queryParameters['q']}"]}',
          200,
        );
      }),
    );
    final runner = DirectScriptRunner(
      ['https://site.example'],
      '''
registerSource({
  async search(query) {
    await fetch('/login');
    const r = await fetch('https://site.example/find?q=' + encodeURIComponent(query));
    return (await r.json()).items.map((title) => ({key: title, title, where: location.hostname, lang: SOURCE_LANG}));
  },
  async elsewhere() { await fetch('https://other.example/'); return 'no'; },
});''',
      transport: transport,
      lang: 'pt-BR',
      domSource: _dom,
    );
    expect(await runner.call('search', ['tale']), [
      {
        'key': 'tale',
        'title': 'tale',
        'where': 'site.example',
        'lang': 'pt-BR',
      },
    ]);
    expect(seen.map((r) => r.url.path), ['/login', '/find']);
    expect(seen.last.headers['cookie'], 'sid=abc');
    expect(seen.last.headers['user-agent'], directUserAgent);

    await expectLater(
      runner.call('elsewhere', const []),
      throwsA(isA<ScriptError>()),
    );
    expect(seen.length, 2); // the other site was never asked
    await expectLater(
      runner.call('nothing', const []),
      throwsA(isA<ScriptError>().having((e) => e.missing, 'missing', isTrue)),
    );
    runner.dispose();
  }, skip: skip);

  test(
    'the freewebnovel script reads real-shaped pages with the DOM',
    () async {
      const site = 'https://freewebnovel.com';
      final pages = <String, String>{
        '/sort/most-popular': '''<html><body>
        <div class="li-row"><div class="pic"><img src="/c/1.jpg"></div>
          <h3 class="tit"><a href="/novel/tale-one">Tale One</a></h3></div>
        <div class="li-row"><h3 class="tit"><a href="/novel/tale-two">Tale Two</a></h3></div>
      </body></html>''',
        '/novel/tale-one':
            '''<html><head>
        <meta property="og:novel:lastest_chapter_url" content="$site/novel/tale-one/chapter-2">
        <meta property="og:novel:author" content="An Author">
        <meta property="og:novel:status" content="OnGoing"></head><body>
        <h1 class="tit">Tale One</h1><div class="pic"><img src="/c/1.jpg"></div>
        <div class="m-desc"><div class="inner"><p>First line.</p><p>Second line.</p></div></div>
        <div class="m-newest1"><ul><li><a href="/novel/tale-one/chapter-2">Chapter 2: Two</a></li></ul></div>
        <ul id="idData"><li><a href="/novel/tale-one/chapter-1">Chapter 1: One</a></li>
          <li><a href="/novel/tale-one/chapter-2">Chapter 2: Two</a></li></ul>
      </body></html>''',
        '/novel/tale-one/chapter-1': '''<html><head>
        <script type="application/ld+json">{"dateModified":"2026-11-20T16:01:49+08:00"}</script>
        </head><body><span class="chapter">Chapter 1: One</span>
        <div id="article"><p>Once upon a time.</p><p></p><p>The end.</p></div></body></html>''',
      };
      final runner = DirectScriptRunner(
        [site],
        File('tool/sources-example/freewebnovel.js').readAsStringSync(),
        transport: SiteTransport(
          client: MockClient(
            (r) async => pages.containsKey(r.url.path)
                ? http.Response(
                    pages[r.url.path]!,
                    200,
                    headers: {'content-type': 'text/html; charset=utf-8'},
                  )
                : http.Response('not here', 404),
          ),
        ),
        domSource: _dom,
      );
      expect(await runner.call('popular', const []), [
        {'key': 'tale-one', 'title': 'Tale One', 'coverUrl': '$site/c/1.jpg'},
        {'key': 'tale-two', 'title': 'Tale Two', 'coverUrl': ''},
      ]);
      final novel = await runner.call('novel', ['tale-one']) as Map;
      expect(
        [
          novel['title'],
          novel['latestChapterUrl'],
          novel['author'],
          novel['status'],
          novel['synopsis'],
        ],
        [
          'Tale One',
          '$site/novel/tale-one/chapter-2',
          'An Author',
          'OnGoing',
          'First line.\n\nSecond line.',
        ],
      );
      // The list worked out from the novel's page: every chapter, in order.
      final piece = await runner.call('chapterPage', ['tale-one', 1]) as Map;
      expect(piece['guessed'], isTrue);
      expect((piece['chapters'] as List).map((c) => (c as Map)['title']), [
        'Chapter 1: One',
        'Chapter 2: Two',
      ]);
      final chapter =
          await runner.call('chapter', ['$site/novel/tale-one/chapter-1'])
              as Map;
      expect(chapter['text'], 'Once upon a time.\n\nThe end.');
      expect(chapter['date'], '2026-11-20T16:01:49+08:00');
      runner.dispose();
    },
    skip: skip,
  );

  test('a challenge hands the source to the browser, which keeps it; any other '
      'failure stays an error', () async {
    var challenge = true;
    final direct = DirectScriptRunner(
      ['https://guarded.example'],
      '''
registerSource({
  async search() {
    const r = await fetch('/');
    if (!r.ok) throw new Error('HTTP ' + r.status);
    return 'direct';
  },
  async broken() { throw new Error('page changed'); },
});''',
      transport: SiteTransport(
        client: MockClient(
          (_) async => challenge
              ? http.Response(
                  '<title>Just a moment...</title>',
                  403,
                  headers: {'cf-mitigated': 'challenge'},
                )
              : http.Response('ok', 200),
        ),
      ),
      domSource: _dom,
    );
    final browser = _FakeBrowser();
    final runner = SourceRunner(direct: direct, browser: () => browser);
    await expectLater(
      runner.call('broken', const []),
      throwsA(isA<ScriptError>().having((e) => e.blocked, 'blocked', isFalse)),
    );
    expect(runner.inBrowser, isFalse);
    expect(await runner.call('search', const []), 'from the browser');
    expect(runner.inBrowser, isTrue);
    challenge = false; // it stays in the browser while the app runs
    expect(await runner.call('search', const []), 'from the browser');
    expect(browser.calls, ['search', 'search']);

    // A script that asks for the browser from the start never runs directly.
    final asked = _FakeBrowser();
    final browserOnly = SourceRunner(
      direct: direct,
      browser: () => asked,
      browserOnly: true,
    );
    expect(await browserOnly.call('search', const []), 'from the browser');
    direct.dispose();
  }, skip: skip);

  test('atob and btoa behave as in a browser', () async {
    final runner = DirectScriptRunner(
      ['https://b64.example'],
      '''
registerSource({
  async search() {
    const raw = String.fromCharCode(0, 1, 127, 128, 255) + 'Shoko';
    return [btoa('Man'), btoa('Ma'), btoa('M'), atob('TWFu'), atob(btoa(raw)) === raw];
  },
});''',
      transport: SiteTransport(
        client: MockClient((_) async => http.Response('', 200)),
      ),
      domSource: _dom,
    );
    expect(await runner.call('search', const []), [
      'TWFu',
      'TWE=',
      'TQ==',
      'Man',
      true,
    ]);
    runner.dispose();
  }, skip: skip);

  test('a script stuck in a loop is interrupted, and the next call still '
      'works', () async {
    final runner = DirectScriptRunner(
      ['https://loop.example'],
      '''
registerSource({
  async search() { while (true) {} },
  async latest() { return 'still here'; },
});''',
      transport: SiteTransport(
        client: MockClient((_) async => http.Response('', 200)),
      ),
      busyLimit: const Duration(milliseconds: 500),
      domSource: _dom,
    );
    await expectLater(
      runner.call('search', const []),
      throwsA(isA<ScriptError>()),
    );
    expect(await runner.call('latest', const []), 'still here');
    runner.dispose();
  }, skip: skip);
}
