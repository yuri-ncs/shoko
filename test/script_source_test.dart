import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shoko/db.dart';
import 'package:shoko/models.dart';
import 'package:shoko/script_source.dart';

const _row = SourceRow(
  id: 'fulano/site-x',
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

  test('all four operations go through the script, return validated', () async {
    final runner = _Runner(
      (op, args) async => switch (op) {
        'search' => [
          {'key': 'obra', 'title': 'Obra'},
        ],
        'novel' => {'title': 'Obra', 'latestChapterUrl': url('/obra/2')},
        'chapters' => [
          {'title': 'C1', 'url': url('/obra/1')},
          {'title': 'C2', 'url': url('/obra/2')},
        ],
        'chapter' => {'title': 'C1', 'text': 'Um.\n\nDois.'},
        _ => null,
      },
    );
    final source = ScriptSource(_row, runner);
    expect(
      [source.id, source.name, source.lang],
      ['fulano/site-x', 'Site X', 'pt-BR'],
    );

    final found = await source.search('obra');
    expect(found.single.sourceId, 'fulano/site-x');
    expect((await source.novel('obra')).latestChapterUrl, url('/obra/2'));
    expect((await source.chapters('obra', afterUrl: url('/obra/1'))).length, 2);
    expect((await source.chapter(url('/obra/1'))).text, 'Um.\n\nDois.');

    // The script only gets the term, the key and URLs: nothing from the app.
    expect(
      [
        for (final (op, args) in runner.calls) [op, ...args],
      ],
      [
        ['search', 'obra'],
        ['novel', 'obra'],
        ['chapters', 'obra', url('/obra/1')],
        ['chapter', url('/obra/1')],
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
            contains('tempo'),
          ),
        ),
      );

      final garbage = ScriptSource(
        _row,
        _Runner((_, _) async => 'isto não é uma obra'),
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
        source.chapter('https://outro.example/c1'),
        throwsA(isA<ParseException>()),
      );
      expect(await source.cover('https://outro.example/c.jpg'), isNull);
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
            contains('travou'),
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
                {'key': 'obra', 'title': 'Obra'},
              ]
            : throw const ScriptError('sem latest', missing: true),
      ),
    );
    expect((await source.list('popular'))!.single.sourceId, 'fulano/site-x');
    // The source lacks the list: not an error, it just does not show.
    expect(await source.list('latest'), isNull);
    // A list name the app does not know never reaches the script.
    expect(await source.list('qualquer'), isNull);
  });
}
