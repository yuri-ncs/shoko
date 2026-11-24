import 'dart:io';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shoko/source_install.dart';
import 'package:shoko/source_repo.dart';

final _from = Uri.parse('https://repo.example/shoko.json');
const _sha =
    'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855'; // of ''

Map<String, Object?> _source([Map<String, Object?> over = const {}]) => {
  'id': 'someone/site-x',
  'name': 'Site X',
  'lang': 'en',
  'version': 3,
  'origins': ['https://site-x.example'],
  'script': 'https://repo.example/site-x.js',
  'sha256': _sha,
  ...over,
};

String _repo(List<Map<String, Object?>> sources) =>
    jsonEncode({'name': "Someone's sources", 'sources': sources});

void main() {
  group('parseRepo', () {
    test('valid repository', () {
      final repo = parseRepo(_repo([_source()]), _from);
      expect(repo.name, "Someone's sources");
      final s = repo.sources.single;
      expect(
        [s.id, s.name, s.lang, s.version],
        ['someone/site-x', 'Site X', 'en', 3],
      );
      expect(s.origins, ['https://site-x.example']);
      expect(s.scriptUrl.toString(), 'https://repo.example/site-x.js');
      expect(s.sha256, _sha);
    });

    test('rejects with the reason', () {
      String why(String json, [Uri? from]) {
        try {
          parseRepo(json, from ?? _from);
        } on RepoException catch (e) {
          return e.message;
        }
        return 'accepted';
      }

      expect(
        why(_repo([_source()]), Uri.parse('http://repo.example/shoko.json')),
        contains('HTTPS'),
      );
      expect(why('<html>'), contains('JSON'));
      expect(why('{"name":"x","sources":[]}'), contains('no sources'));
      expect(
        why(
          _repo([
            _source({'id': ''}),
          ]),
        ),
        contains('id'),
      );
      expect(
        why(
          _repo([
            _source({'id': 'freewebnovel'}),
          ]),
        ),
        contains('reserved'),
      );
      expect(why(_repo([_source(), _source()])), contains('repeated'));
      expect(
        why(
          _repo([
            _source({'origins': <String>[]}),
          ]),
        ),
        contains('origins'),
      );
      expect(
        why(
          _repo([
            _source({
              'origins': ['http://site-x.example'],
            }),
          ]),
        ),
        contains('HTTPS'),
      );
      expect(
        why(
          _repo([
            _source({'script': 'http://repo.example/x.js'}),
          ]),
        ),
        contains('HTTPS'),
      );
      expect(
        why(
          _repo([
            _source({'sha256': 'abc'}),
          ]),
        ),
        contains('sha256'),
      );
      expect(
        why(
          _repo([
            _source({'version': 'three'}),
          ]),
        ),
        contains('format'),
      );
    });
  });

  test('scriptMatches checks the sha256 of the script', () {
    expect(scriptMatches('', _sha), isTrue);
    expect(scriptMatches('', _sha.toUpperCase()), isTrue);
    expect(scriptMatches('other', _sha), isFalse);
  });

  group('script result', () {
    const origins = ['https://site-x.example'];
    String url(String path) => 'https://site-x.example$path';
    Matcher refuses(String field) => throwsA(
      isA<SourceResultException>().having(
        (e) => e.message,
        'message',
        contains(field),
      ),
    );

    test('search', () {
      final r = checkSearch(
        [
          {'key': 'novel', 'title': 'Novel', 'coverUrl': url('/c.jpg')},
          {'key': 'no-cover', 'title': 'No cover'},
        ],
        'someone/site-x',
        origins,
      );
      expect(r.map((x) => x.slug), ['novel', 'no-cover']);
      expect(r.first.sourceId, 'someone/site-x');
      expect(r.last.coverUrl, '');
      expect(() => checkSearch({'key': 'x'}, 's', origins), refuses('a list'));
      expect(
        () => checkSearch(
          [
            {'title': 'x'},
          ],
          's',
          origins,
        ),
        refuses('key'),
      );
      expect(
        () => checkSearch(
          List.filled(201, {'key': 'k', 'title': 't'}),
          's',
          origins,
        ),
        refuses('200'),
      );
    });

    test('novel', () {
      final n = checkNovelInfo(
        {
          'title': 'Novel',
          'coverUrl':
              'https://other.example/c.jpg', // outside the origins: no cover
          'latestChapterUrl': url('/novel/2'),
          'author': 'Author',
          'url': url('/novel'),
        },
        'novel',
        origins,
      );
      expect(
        [n.slug, n.title, n.coverUrl, n.author, n.url],
        ['novel', 'Novel', '', 'Author', url('/novel')],
      );
      expect(
        () => checkNovelInfo({'latestChapterUrl': url('/1')}, 'k', origins),
        refuses('title'),
      );
      expect(
        () => checkNovelInfo(
          {'title': 't', 'latestChapterUrl': 'https://other.example/1'},
          'k',
          origins,
        ),
        refuses('latestChapterUrl'),
      );
      expect(() => checkNovelInfo('text', 'k', origins), refuses('an object'));
    });

    test('chapters', () {
      final list = checkChapters([
        {'title': 'C1', 'url': url('/novel/1')},
        {'title': 'C2', 'url': url('/novel/2')},
      ], origins);
      expect(list.map((c) => c.url), [url('/novel/1'), url('/novel/2')]);
      expect(
        () => checkChapters([
          {'title': 'C1', 'url': '/novel/1'},
        ], origins),
        refuses('url'),
      );
      expect(
        () => checkChapters([
          {'title': 'C1', 'url': 'https://other.example/1'},
        ], origins),
        refuses('url'),
      );
      expect(
        () => checkChapters([
          {'title': 'C1', 'url': url('/novel/1')},
          {'title': 'again', 'url': url('/novel/1')},
        ], origins),
        refuses('repeated'),
      );
    });

    test('chapter', () {
      final c = checkChapter({'title': 'C1', 'text': 'One.\n\nTwo.'});
      expect([c.title, c.text], ['C1', 'One.\n\nTwo.']);
      expect(() => checkChapter({'title': 'C1'}), refuses('text'));
      expect(
        () => checkChapter({'title': 'C1', 'text': '  '}),
        refuses('empty'),
      );
      expect(
        () =>
            checkChapter({'title': 'C1', 'text': 'x' * (2 * 1024 * 1024 + 1)}),
        refuses('too large'),
      );
    });
  });

  test('the example in tool/ is a valid repository and the sha256 matches', () {
    const dir = 'tool/sources-example';
    final repo = parseRepo(
      File('$dir/shoko.json').readAsStringSync(),
      Uri.parse('https://my.example/sources/shoko.json'),
    );
    final s = repo.sources.single;
    expect(s.id, 'example/freewebnovel');
    expect(s.origins, ['https://freewebnovel.com']);
    // Relative path: the script lives next to the .json, wherever that is.
    expect(
      s.scriptUrl.toString(),
      'https://my.example/sources/freewebnovel.js',
    );
    expect(
      scriptMatches(File('$dir/freewebnovel.js').readAsStringSync(), s.sha256),
      isTrue,
      reason: 'changed the script? run sha256sum and update shoko.json',
    );
  });

  test('relative script is fine; absolute http is still rejected', () {
    String repo(String script) => jsonEncode({
      'sources': [
        {
          'id': 'a/b',
          'name': 'B',
          'lang': 'en',
          'version': 1,
          'origins': ['https://b.example'],
          'script': script,
          'sha256': 'a' * 64,
        },
      ],
    });
    final from = Uri.parse('https://repo.example/dir/shoko.json');
    expect(
      parseRepo(repo('js/b.js'), from).sources.single.scriptUrl.toString(),
      'https://repo.example/dir/js/b.js',
    );
    expect(
      () => parseRepo(repo('http://repo.example/b.js'), from),
      throwsA(isA<RepoException>()),
    );
  });

  test('impossible script address becomes a repository error', () {
    final json = jsonEncode({
      'sources': [
        {
          'id': 'a/b',
          'name': 'B',
          'lang': 'en',
          'version': 1,
          'origins': ['https://b.example'],
          'script': 'https://[::',
          'sha256': 'a' * 64,
        },
      ],
    });
    expect(
      () => parseRepo(json, Uri.parse('https://repo.example/shoko.json')),
      throwsA(isA<RepoException>()),
    );
  });

  test(
    'source in a single file: the .js header stands in for the repository',
    () {
      const script = '''
// ==ShokoSource==
// @id      someone/site-x
// @name    Site X
// @lang    pt-BR
// @version 3
// @origin  https://site-x.example
// @origin  https://cdn.site-x.example/
// ==/ShokoSource==
registerSource({});
''';
      final repo = parseSourceFile(script, 'site-x.js');
      final s = repo.sources.single;
      expect(
        [s.id, s.name, s.lang, s.version],
        ['someone/site-x', 'Site X', 'pt-BR', 3],
      );
      expect(s.origins, [
        'https://site-x.example',
        'https://cdn.site-x.example',
      ]);
      expect(s.scriptUrl.pathSegments.last, 'site-x.js');
      // The sha256 is that of the file itself: the source is stored with it.
      expect(scriptMatches(script, s.sha256), isTrue);

      // No header, missing field, non-HTTPS origin and reserved id: rejected.
      for (final bad in [
        'registerSource({});',
        script.replaceFirst(RegExp(r'// @id.*\n'), ''),
        script.replaceFirst('// @version 3', '// @version three'),
        script.replaceFirst('https://site-x.example', 'http://site-x.example'),
        script.replaceFirst('someone/site-x', 'freewebnovel'),
      ]) {
        expect(
          () => parseSourceFile(bad, 'site-x.js'),
          throwsA(isA<RepoException>()),
          reason: bad.split('\n').take(4).join(' | '),
        );
      }
    },
  );

  test(
    'the example .js also works on its own, with the same data as the .json',
    () {
      const dir = 'tool/sources-example';
      final alone = parseSourceFile(
        File('$dir/freewebnovel.js').readAsStringSync(),
        'freewebnovel.js',
      ).sources.single;
      final listed = parseRepoFile(
        File('$dir/shoko.json').readAsStringSync(),
      ).sources.single;
      expect(
        [
          alone.id,
          alone.name,
          alone.lang,
          alone.version,
          alone.origins,
          alone.sha256,
        ],
        [
          listed.id,
          listed.name,
          listed.lang,
          listed.version,
          listed.origins,
          listed.sha256,
        ],
      );
    },
  );

  test(
    'chapter date is optional: accepts ISO or milliseconds, ignores garbage',
    () {
      const origins = ['https://x.example'];
      final list = checkChapters([
        {
          'title': 'C1',
          'url': 'https://x.example/1',
          'date': '2026-03-04T10:00:00Z',
        },
        {'title': 'C2', 'url': 'https://x.example/2', 'date': 1767225600000},
        {'title': 'C3', 'url': 'https://x.example/3', 'date': 'yesterday'},
        {'title': 'C4', 'url': 'https://x.example/4'},
      ], origins);
      expect(list[0].date!.toUtc(), DateTime.utc(2026, 3, 4, 10));
      expect(list[1].date!.toUtc(), DateTime.utc(2026, 1, 1));
      expect([list[2].date, list[3].date], [null, null]);
      expect(
        checkChapter({
          'title': 'C1',
          'text': 'One.',
          'date': '2026-03-04',
        }).date,
        DateTime(2026, 3, 4),
      );
    },
  );

  test('the sources in tool/sources install on their own (valid header)', () {
    final files = Directory('tool/sources')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.js'));
    expect(files, isNotEmpty);
    for (final f in files) {
      final name = f.uri.pathSegments.last;
      final source = parseSourceFile(f.readAsStringSync(), name).sources.single;
      expect(source.id, isNot('freewebnovel'), reason: name);
      expect(source.origins, isNotEmpty, reason: name);
    }
  });
}
