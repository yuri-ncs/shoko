import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shoko/freewebnovel.dart';
import 'package:shoko/gaps.dart';

List<(int, String)> chapters(List<String> titles) => [
  for (final (i, t) in titles.indexed) (i + 1, t),
];

void main() {
  test('sequência contínua não tem falha', () {
    expect(
      findGaps(chapters(['Chapter 1', 'Chapter 2: Nome', 'Chapter 3'])),
      isEmpty,
    );
  });

  test('salto de 40 para 45: faltam 41 a 44, marcado no 45', () {
    final g = findGaps(
      chapters(['Chapter 39', 'Chapter 40', 'Chapter 45: Volta', 'Chapter 46']),
    ).single;
    expect((g.beforeOrd, g.from, g.to, g.count), (3, 41, 44, 4));
  });

  test('vários saltos e número do título diferente da posição', () {
    final g = findGaps(
      chapters(['Chapter 10', 'Chapter 12', 'Chapter 13', 'Chapter 20']),
    );
    expect(g.map((e) => (e.beforeOrd, e.from, e.to)), [
      (2, 11, 11),
      (4, 14, 19),
    ]);
  });

  test('capítulo sem número não quebra a contagem', () {
    expect(
      findGaps(chapters(['Chapter 1', 'Prologue', 'Side Story', 'Chapter 2'])),
      isEmpty,
    );
    expect(
      findGaps(chapters(['Chapter 1', 'Interlude', 'Chapter 4'])).single.count,
      2,
    );
  });

  test('repetição, parte 2 e recomeço de volume não são falha', () {
    expect(
      findGaps(
        chapters([
          'Chapter 5',
          'Chapter 5 (2)',
          'Chapter 6',
          'Chapter 1',
          'Chapter 2',
        ]),
      ),
      isEmpty,
    );
  });

  test('aceita "Ch 7", "chapter7" e número solto', () {
    expect(
      findGaps(chapters(['Ch 7', 'chapter8', '10 - Nome'])).single.from,
      9,
    );
  });

  test(
    'índice real do site (títulos "Chapter 75: Ch 70") não gera falso alarme',
    () {
      final index = parseIndexJson(
        File('test/fixtures/index_all.json').readAsStringSync(),
      ).chapters;
      expect(
        findGaps([for (final (i, c) in index.indexed) (i + 1, c.title)]),
        isEmpty,
      );
    },
  );
}
