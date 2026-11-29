/// Detection of missing chapters from the numbering in the titles.
library;

import 'dart:isolate';

/// Key of the setting that turns the detector on ('1' = on; off by default).
const detectGapsKey = 'detect_gaps';

class Gap {
  /// `ord` of the chapter that comes right after the gap.
  final int beforeOrd;

  /// First and last missing number.
  final int from, to;
  const Gap(this.beforeOrd, this.from, this.to);

  int get count => to - from + 1;
}

// "Chapter 41", "Ch 41", "chapter41"; otherwise, the first number in the title.
final _labelled = RegExp(r'\bch(?:apter)?\.?\s*(\d+)', caseSensitive: false);
final _anyNumber = RegExp(r'\d+');

int? chapterNumber(String title) {
  final m = _labelled.firstMatch(title);
  return int.tryParse(
    m?.group(1) ?? _anyNumber.firstMatch(title)?.group(0) ?? '',
  );
}

/// [chapters] in reading order, as (ord, title). Only a jump forward counts:
/// titles without a number, repeats and a volume restart don't.
List<Gap> findGaps(Iterable<(int ord, String title)> chapters) {
  final gaps = <Gap>[];
  int? last;
  for (final (ord, title) in chapters) {
    final n = chapterNumber(title);
    if (n == null) continue;
    if (last != null && n > last + 1) gaps.add(Gap(ord, last + 1, n - 1));
    last = n;
  }
  return gaps;
}

/// [findGaps], each gap with the position in [chapters] of the chapter right
/// after it: what [gapRows] places them by.
List<(Gap, int)> placedGaps(List<(int ord, String title)> chapters) {
  final at = {for (final (i, (ord, _)) in chapters.indexed) ord: i};
  return [for (final g in findGaps(chapters)) (g, at[g.beforeOrd]!)];
}

/// [placedGaps] on another isolate: reading thousands of titles is a pause
/// the screen feels. Top level on purpose: a closure made inside a page's
/// method carries the page along, and a page can't cross isolates (the novel
/// page went black with "object is unsendable").
Future<List<(Gap, int)>> placedGapsApart(List<(int ord, String title)> list) =>
    Isolate.run(() => placedGaps(list));

/// Where the gap rows go in a list of [n] chapters, newest first ([desc]) or
/// oldest first: row -> gap. The gap sits between the two chapters around it.
Map<int, Gap> gapRows(List<(Gap, int)> gaps, int n, {required bool desc}) {
  final sorted = [...gaps]
    ..sort((a, b) => desc ? b.$2.compareTo(a.$2) : a.$2.compareTo(b.$2));
  return {
    for (final (k, (g, at)) in sorted.indexed) (desc ? n - at : at) + k: g,
  };
}
