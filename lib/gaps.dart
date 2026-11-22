/// Detecção de capítulos faltando pela numeração dos títulos.
library;

/// Chave da configuração que liga o detector ('1' = ligado; desligado por padrão).
const detectGapsKey = 'detect_gaps';

class Gap {
  /// `ord` do capítulo que vem logo depois da falha.
  final int beforeOrd;

  /// Primeiro e último número faltando.
  final int from, to;
  const Gap(this.beforeOrd, this.from, this.to);

  int get count => to - from + 1;
}

// "Chapter 41", "Ch 41", "chapter41"; senão, o primeiro número do título.
final _labelled = RegExp(r'\bch(?:apter)?\.?\s*(\d+)', caseSensitive: false);
final _anyNumber = RegExp(r'\d+');

int? chapterNumber(String title) {
  final m = _labelled.firstMatch(title);
  return int.tryParse(
    m?.group(1) ?? _anyNumber.firstMatch(title)?.group(0) ?? '',
  );
}

/// [chapters] em ordem de leitura, como (ord, título). Só um salto para
/// frente conta: títulos sem número, repetições e recomeço de volume não.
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
