import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shoko/db.dart';
import 'package:shoko/l10n.dart';
import 'package:shoko/models.dart';
import 'package:shoko/script_source.dart';

const _row = SourceRow(
  id: 'someone/site-x',
  name: 'Site X',
  lang: 'pt-BR',
  origins: ['https://site-x.example'],
  version: 1,
);

/// Fake runner: replies with whatever the test says and records the calls.
class _Runner extends ScriptRunner {
  final Future<Object?> Function(String op, List<Object?> args) reply;
  final calls = <(String, List<Object?>)>[];

  /// What [stuck] answers: has the page stopped responding?
  final bool frozen;
  _Runner(this.reply, {this.frozen = false});

  @override
  Future<bool> stuck() async => frozen;

  @override
  Future<Object?> call(String op, List<Object?> args) {
    calls.add((op, args));
    return reply(op, args);
  }
}

void main() {
  String url(String path) => 'https://site-x.example$path';

  test('a long list is checked apart, with the same result and errors, in '
      'the app language', () async {
    List<Map<String, String>> list(int n, {String? bad}) => [
      for (var i = 1; i <= n; i++)
        {'title': 'C$i', 'url': i == n && bad != null ? bad : url('/tale/$i')},
    ];
    final long = await ScriptSource(
      _row,
      _Runner((op, args) async => list(2500)),
    ).chapters('tale');
    expect(long, hasLength(2500));
    expect(long.last.url, url('/tale/2500'));

    applyLanguage('pt');
    addTearDown(() => applyLanguage('en'));
    final outside = ScriptSource(
      _row,
      _Runner((op, args) async => list(2500, bad: 'https://other.example/x')),
    ).chapters('tale');
    await expectLater(
      outside,
      throwsA(
        isA<ParseException>().having(
          (e) => e.message,
          'message',
          contains(
            t('chapter url outside the origins: {url}', {
              'url': 'https://other.example/x',
            }),
          ),
        ),
      ),
    );
  });

  test('chapterPage: the list comes in pieces, each with its place', () async {
    final runner = _Runner(
      (op, args) async => switch ((op, args[1])) {
        // The oldest chapter first, then the two newest.
        ('chapterPage', 1) => {
          'steps': 2,
          'first': 1,
          'total': 3,
          'chapters': [
            {'title': 'C1', 'url': url('/tale/1')},
          ],
        },
        ('chapterPage', 2) => {
          'steps': 2,
          'first': 2,
          'chapters': [
            {'title': 'C2', 'url': url('/tale/2')},
            {'title': 'C3', 'url': url('/tale/3')},
          ],
        },
        _ => throw StateError('asked for more than there is: $op $args'),
      },
    );
    final pieces = await ScriptSource(
      _row,
      runner,
    ).chapterPages('tale').toList();
    expect(
      [
        for (final p in pieces)
          [p.first, p.total, p.guessed, for (final c in p.chapters) c.title],
      ],
      [
        [1, 3, false, 'C1'],
        [2, null, false, 'C2', 'C3'],
      ],
    );
    expect(
      [
        for (final (op, args) in runner.calls) [op, ...args],
      ],
      [
        ['chapterPage', 'tale', 1, 1],
        ['chapterPage', 'tale', 2, 1],
      ],
    );
  });

  test('chapterPage: a list the script worked out comes marked as guessed; '
      'fromUrl says which novel a pasted address is', () async {
    final runner = _Runner(
      (op, args) async => switch (op) {
        'chapterPage' => {
          'steps': 1,
          'first': 1,
          'total': 2,
          'guessed': true,
          'chapters': [
            {'title': 'Chapter 1', 'url': url('/tale/1')},
            {'title': 'Chapter 2', 'url': url('/tale/2')},
          ],
        },
        'fromUrl' => (args.single as String).contains('/tale/') ? 'tale' : null,
        _ => null,
      },
    );
    final source = ScriptSource(_row, runner);
    final piece = (await source.chapterPages('tale').toList()).single;
    expect([piece.guessed, piece.total, piece.chapters.length], [true, 2, 2]);

    expect(source.origins, ['https://site-x.example']);
    expect(await source.keyFromUrl(url('/tale/2')), 'tale');
    expect(await source.keyFromUrl(url('/about')), isNull);
    // A script without the operation simply can't tell.
    final plain = ScriptSource(
      _row,
      _Runner(
        (op, args) async =>
            throw const ScriptError('no such operation', missing: true),
      ),
    );
    expect(await plain.keyFromUrl(url('/tale/2')), isNull);
  });

  test('a manga source reads pages: every picture at once, or one address '
      'per page looked up later', () async {
    final runner = _Runner(
      (op, args) async => switch (op) {
        'pages' => [
          {'image': 'https://cdn.elsewhere.example/1.jpg'},
          {'url': url('/tale/1/2')},
        ],
        'image' => 'https://cdn.elsewhere.example/2.jpg',
        _ => null,
      },
    );
    final manga = ScriptSource(_row, runner, kind: 'manga');
    expect(manga.readsPages, isTrue);
    expect(ScriptSource(_row, runner).readsPages, isFalse);

    final pages = await manga.pages(url('/tale/1'));
    expect(pages.map((p) => p.image), [
      'https://cdn.elsewhere.example/1.jpg',
      null,
    ]);
    expect(
      await manga.pageImage(pages.last.url),
      'https://cdn.elsewhere.example/2.jpg',
    );
    // A chapter on a site the source doesn't answer for isn't even asked.
    await expectLater(
      manga.pages('https://other.example/tale/1'),
      throwsA(isA<ParseException>()),
    );
    expect(
      [
        for (final (op, args) in runner.calls) [op, ...args],
      ],
      [
        ['pages', url('/tale/1')],
        ['image', url('/tale/1/2')],
      ],
    );
  });

  test('chapterPage: a script without it gives the list whole; a piece '
      'without its place is refused', () async {
    final whole = _Runner(
      (op, args) async => op == 'chapters'
          ? [
              {'title': 'C1', 'url': url('/tale/1')},
            ]
          : throw const ScriptError('no such operation', missing: true),
    );
    final pieces = await ScriptSource(
      _row,
      whole,
    ).chapterPages('tale').toList();
    expect(pieces.single.first, 1);
    expect(pieces.single.chapters.single.title, 'C1');

    final broken = _Runner(
      (op, args) async => {
        'steps': 1,
        'chapters': [
          {'title': 'C1', 'url': url('/tale/1')},
        ],
      },
    );
    await expectLater(
      ScriptSource(_row, broken).chapterPages('tale').toList(),
      throwsA(isA<ParseException>()),
    );
  });

  test('all four operations go through the script, return validated', () async {
    final runner = _Runner(
      (op, args) async => switch (op) {
        'search' => [
          {'key': 'tale', 'title': 'Tale'},
        ],
        'novel' => {'title': 'Tale', 'latestChapterUrl': url('/tale/2')},
        'chapters' => [
          {'title': 'C1', 'url': url('/tale/1')},
          {'title': 'C2', 'url': url('/tale/2')},
        ],
        'chapter' => {'title': 'C1', 'text': 'One.\n\nTwo.'},
        _ => null,
      },
    );
    final source = ScriptSource(_row, runner);
    expect(
      [source.id, source.name, source.lang],
      ['someone/site-x', 'Site X', 'pt-BR'],
    );

    final found = await source.search('tale');
    expect(found.single.sourceId, 'someone/site-x');
    expect((await source.novel('tale')).latestChapterUrl, url('/tale/2'));
    expect((await source.chapters('tale', afterUrl: url('/tale/1'))).length, 2);
    expect((await source.chapter(url('/tale/1'))).text, 'One.\n\nTwo.');

    // The script only gets the term, the key and URLs: nothing from the app.
    expect(
      [
        for (final (op, args) in runner.calls) [op, ...args],
      ],
      [
        ['search', 'tale'],
        ['novel', 'tale'],
        ['chapters', 'tale', url('/tale/1')],
        ['chapter', url('/tale/1')],
      ],
    );
  });

  test(
    'error, block, slowness and malformed reply become clear failures',
    () async {
      Future<Object?> failing(Object error) =>
          ScriptSource(_row, _Runner((_, _) async => throw error)).novel('k');

      await expectLater(
        failing(const ScriptError('TypeError: x is undefined')),
        throwsA(
          isA<FetchException>()
              .having((e) => e.blocked, 'blocked', isFalse)
              .having((e) => e.message, 'message', contains('TypeError')),
        ),
      );
      await expectLater(
        failing(const ScriptError('HTTP 403', blocked: true)),
        throwsA(
          isA<FetchException>().having((e) => e.blocked, 'blocked', isTrue),
        ),
      );

      final stuck = _Runner(
        (_, _) => Completer<Object?>().future,
      ); // never replies
      final slow = ScriptSource(
        _row,
        stuck,
        timeout: const Duration(milliseconds: 20),
      );
      await expectLater(
        slow.novel('k'),
        throwsA(
          isA<FetchException>().having(
            (e) => e.message,
            'message',
            contains('in time'),
          ),
        ),
      );

      final garbage = ScriptSource(
        _row,
        _Runner((_, _) async => 'this is not a novel'),
      );
      await expectLater(garbage.novel('k'), throwsA(isA<ParseException>()));
    },
  );

  test(
    'chapter and cover outside the source sites never reach the script',
    () async {
      final runner = _Runner((_, _) async => null);
      final source = ScriptSource(_row, runner);
      await expectLater(
        source.chapter('https://other.example/c1'),
        throwsA(isA<ParseException>()),
      );
      expect(await source.cover('https://other.example/c.jpg'), isNull);
      expect(await source.cover(''), isNull);
      expect(runner.calls, isEmpty);
    },
  );

  test(
    'script that hangs the browser: the source disables itself and fails fast',
    () async {
      final runner = _Runner(
        (_, _) => Completer<Object?>().future,
        frozen: true,
      );
      var told = 0;
      final source = ScriptSource(
        _row,
        runner,
        timeout: const Duration(milliseconds: 20),
        onStuck: () async => told++,
      );
      await expectLater(
        source.novel('k'),
        throwsA(
          isA<FetchException>().having(
            (e) => e.message,
            'message',
            contains('hung'),
          ),
        ),
      );
      expect(told, 1);
      // From then on it does not even try: nobody waits out another timeout.
      await expectLater(source.search('x'), throwsA(isA<FetchException>()));
      expect(await source.cover(url('/c.jpg')), isNull);
      expect([runner.calls.length, told], [1, 1]);
    },
  );

  test('source lists (popular, latest) are optional', () async {
    final source = ScriptSource(
      _row,
      _Runner(
        (op, _) async => op == 'popular'
            ? [
                {'key': 'tale', 'title': 'Tale'},
              ]
            : throw const ScriptError('no latest', missing: true),
      ),
    );
    final page = (await source.list('popular'))!;
    expect(page.results.single.sourceId, 'someone/site-x');
    expect(page.hasMore, isFalse);
    // The source lacks the list: not an error, it just does not show.
    expect(await source.list('latest'), isNull);
    // A list name the app does not know never reaches the script.
    expect(await source.list('whatever'), isNull);
  });
}
