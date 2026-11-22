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

/// Executor de mentira: responde o que o teste mandar e anota as chamadas.
class _Runner extends ScriptRunner {
  final Future<Object?> Function(String op, List<Object?> args) reply;
  final calls = <(String, List<Object?>)>[];

  /// O que [stuck] responde: a página parou de responder?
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

  test('as quatro operações passam pelo script e voltam validadas', () async {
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

    // O script só recebe o termo, a chave e URLs: nada do app.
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
    'erro, bloqueio, demora e resposta malformada viram falhas claras',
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
      ); // nunca responde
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
    'capítulo e capa fora dos sites da fonte nem chegam ao script',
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
    'script que trava o navegador: a fonte se desliga e falha na hora',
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
      // Dali em diante nem tenta: não faz ninguém esperar outro prazo.
      await expectLater(source.search('x'), throwsA(isA<FetchException>()));
      expect(await source.cover(url('/c.jpg')), isNull);
      expect([runner.calls.length, told], [1, 1]);
    },
  );

  test('listas da fonte (populares, recentes) são opcionais', () async {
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
    // A fonte não tem a lista: não é erro, só não aparece.
    expect(await source.list('latest'), isNull);
    // Nome de lista que o app não conhece nem chega ao script.
    expect(await source.list('qualquer'), isNull);
  });
}
