// The engine's shortcuts for URL and TextDecoder must give exactly what the
// engine's own (full) versions give: a chapter's address is its identity, so
// one character of difference would make it a new chapter.
//   JSF_LIBRARY_PATH=<pub cache>/hosted/pub.dev/jsf-<version>/windows/jsf.dll
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jsf/jsf.dart';
import 'package:shoko/direct_runner.dart';

String? _noEngine() {
  try {
    JsRuntime().dispose();
    return null;
  } on Object catch (e) {
    return 'JavaScript engine not available here ($e); set JSF_LIBRARY_PATH';
  }
}

const _bases = [
  null,
  'https://site.example/',
  'https://site.example/novel/x/',
  'https://site.example/novel/x/chapter-1?a=b#f',
  'https://site.example/novel/x/chapter-1',
  'http://a.b.example',
  'https://Site.Example/',
  'https://site.example:443/x/',
  'https://xn--bcher-kva.example/',
  'https://1.2.3.4/',
  'not a url',
];

const _inputs = [
  '/novel/x/chapter-2',
  'chapter-2',
  'chapter-2?x=1#y',
  './chapter-2',
  '../y',
  '?page=2',
  '?',
  '#top',
  '#',
  '',
  '//cdn.example/img.jpg',
  '//CDN.example/img.jpg',
  'https://other.example/a b',
  'https://other.example/a%20b',
  'https://other.example/a%2Fb%zz',
  '/a/b/../c',
  '/a/%2e%2e/c',
  '/a/.%2E/c',
  '/a/./c',
  '/a?b=c&d=e#f',
  '/a?b=c#f?g',
  '/a#b#c',
  "/it's",
  "/a?q='x'",
  "/a#it's",
  '/a|b',
  '/a^b',
  '/a[1]',
  '/ünï',
  '/a?ü=1',
  'HTTPS://X.EXAMPLE/',
  'https://x.example',
  'https://x.example?q',
  'https://x.example#h',
  'https://x.example./',
  'https://-x.example/',
  'https://x.example:8080/',
  'https://x.example:443/',
  'https://u:p@x.example/',
  'https://1.2.3.4/x',
  'https://0x7f.1/x',
  'https://x.123/',
  'https://xn--bcher-kva.example/a',
  'http://x.example/a',
  'mailto:x@y.example',
  'javascript:void(0)',
  'https:foo',
  ' /lead',
  '/trail ',
  '/a\\b',
  '/a\tb',
  '/a\nb',
  '/a{b}',
  '/a`b',
  '/a"b',
  '/a<b>',
  '//',
  '///x',
  'a:b',
  '/%',
  '/a=b;c,d@e:f!g\$h&i(j)*k+l~m_n.o-p',
];

const _fields = [
  'href',
  'origin',
  'protocol',
  'username',
  'password',
  'host',
  'hostname',
  'port',
  'pathname',
  'search',
  'hash',
];

/// For every input and base: each field of the URL, or the error's name.
final _urlProbe =
    '''
(() => {
  const bases = ${jsonEncode(_bases)}, inputs = ${jsonEncode(_inputs)};
  const fields = ${jsonEncode(_fields)};
  const out = [];
  for (const base of bases) for (const input of inputs) {
    try {
      const u = base === null ? new URL(input) : new URL(input, base);
      out.push([input, base, fields.map((f) => u[f]), String(u), JSON.stringify(u),
        u instanceof URL]);
    } catch (e) {
      out.push([input, base, 'throws ' + e.name]);
    }
  }
  // Changing it after it was made.
  const u = new URL('https://site.example/a?x=1#h');
  u.searchParams.set('y', '2');
  const v = new URL('https://site.example/a');
  v.pathname = '/b c';
  v.hash = 'z';
  out.push([u.href, u.search, u.searchParams.get('x'), v.href, v.pathname]);
  return JSON.stringify(out);
})()''';

/// Texts as bytes, decoded whole and in pieces of every size.
final _textProbe =
    '''
(() => {
  const samples = [
    [104, 105],
    [239, 187, 191, 104, 105],
    ${jsonEncode(utf8.encode('Capítulo 3 — “o fim” ção 🎉 漢字 ' * 30))},
    [104, 255, 105, 195, 40, 226, 130],
    [237, 160, 128, 104],
    [195],
    ${jsonEncode(utf8.encode('%41 + %zz plain ascii'))},
  ];
  const out = [];
  for (const s of samples) {
    const bytes = new Uint8Array(s);
    out.push(new TextDecoder().decode(bytes));
    out.push(new TextDecoder('utf-8', {ignoreBOM: true}).decode(bytes));
    for (const size of [1, 2, 3, 5, 64]) {
      const d = new TextDecoder();
      let text = '';
      for (let i = 0; i < bytes.length; i += size) {
        text += d.decode(bytes.subarray(i, i + size), {stream: true});
      }
      out.push(text + d.decode());
    }
  }
  return JSON.stringify(out);
})()''';

void main() {
  final skip = _noEngine();

  Future<List<Object?>> withShortcuts(String probe) async {
    final runner = DirectScriptRunner(
      ['https://site.example'],
      'registerSource({ async probe() { return $probe; } });',
      transport: SiteTransport(
        client: MockClient((_) async => http.Response('', 404)),
      ),
      domSource: () => File('assets/js/dom.js').readAsString(),
    );
    try {
      return jsonDecode(await runner.call('probe', const []) as String) as List;
    } finally {
      runner.dispose();
    }
  }

  Future<List<Object?>> full(String probe) async {
    final js = JsRuntime();
    try {
      return jsonDecode(await js.evalAsync(probe) as String) as List;
    } finally {
      js.dispose();
    }
  }

  test('URL: the same as the full one, for every input', () async {
    final fast = await withShortcuts(_urlProbe);
    final slow = await full(_urlProbe);
    expect(fast.length, slow.length);
    for (var i = 0; i < fast.length; i++) {
      expect(fast[i], slow[i], reason: 'case ${slow[i]}');
    }
  }, skip: skip);

  test('TextDecoder: the same as the full one, whole and in pieces', () async {
    expect(await withShortcuts(_textProbe), await full(_textProbe));
  }, skip: skip);
}
