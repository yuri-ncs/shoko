/// Detection of missing chapters from the numbering in the titles.
library;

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
