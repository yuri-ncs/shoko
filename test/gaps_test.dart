import 'package:flutter_test/flutter_test.dart';
import 'package:shoko/gaps.dart';

List<(int, String)> chapters(List<String> titles) => [
  for (final (i, t) in titles.indexed) (i + 1, t),
];

void main() {
  test('continuous sequence has no gap', () {
    expect(
      findGaps(chapters(['Chapter 1', 'Chapter 2: Name', 'Chapter 3'])),
      isEmpty,
    );
  });

  test('jump from 40 to 45: 41 to 44 missing, flagged at 45', () {
    final g = findGaps(
      chapters([
        'Chapter 39',
        'Chapter 40',
        'Chapter 45: Return',
        'Chapter 46',
      ]),
    ).single;
    expect((g.beforeOrd, g.from, g.to, g.count), (3, 41, 44, 4));
  });

  test('several jumps, and title number different from position', () {
    final g = findGaps(
      chapters(['Chapter 10', 'Chapter 12', 'Chapter 13', 'Chapter 20']),
    );
    expect(g.map((e) => (e.beforeOrd, e.from, e.to)), [
      (2, 11, 11),
      (4, 14, 19),
    ]);
  });

  test('chapter without a number does not break the count', () {
    expect(
      findGaps(chapters(['Chapter 1', 'Prologue', 'Side Story', 'Chapter 2'])),
      isEmpty,
    );
    expect(
      findGaps(chapters(['Chapter 1', 'Interlude', 'Chapter 4'])).single.count,
      2,
    );
  });

  test('repeat, part 2 and volume restart are not gaps', () {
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

  test('accepts "Ch 7", "chapter7" and a bare number', () {
    expect(
      findGaps(chapters(['Ch 7', 'chapter8', '10 - Name'])).single.from,
      9,
    );
  });

  test('titles that carry two numbers ("Chapter 75: Ch 70") raise no false '
      'alarm', () {
    // Seen on a real site: the title repeats an older numbering after the
    // chapter's own, and the two drift apart along the novel.
    expect(
      findGaps([
        for (var n = 1; n <= 75; n++)
          (n, 'Chapter $n: Ch ${n <= 40 ? n : n - 5}'),
      ]),
      isEmpty,
    );
  });
}
