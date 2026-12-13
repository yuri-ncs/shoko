/// Terms for one novel and one target language. Matches are case-insensitive,
/// whole terms, with longer phrases taking precedence over overlapping words.
class TranslationGlossary {
  final Map<String, String> _terms;
  final RegExp? _pattern;

  TranslationGlossary(Map<String, String> terms)
    : _terms = Map.unmodifiable(terms),
      _pattern = terms.isEmpty ? null : _termPattern(terms.keys);

  static RegExp _termPattern(Iterable<String> terms) {
    final sorted = terms.toList()..sort((a, b) => b.length.compareTo(a.length));
    final alternatives = sorted.map(RegExp.escape).join('|');
    const word = r'[\p{L}\p{M}\p{N}_]';
    return RegExp(
      '(?<!$word)(?:$alternatives)(?!$word)',
      caseSensitive: false,
      unicode: true,
    );
  }

  Iterable<(Match, String, String)> _matches(String text) sync* {
    final pattern = _pattern;
    if (pattern == null) return;
    final byCase = {for (final term in _terms.keys) term.toLowerCase(): term};
    for (final match in pattern.allMatches(text)) {
      final word = match[0]!;
      final key =
          byCase[word.toLowerCase()] ??
          _terms.keys.firstWhere(
            (term) => RegExp(
              '^${RegExp.escape(term)}\$',
              caseSensitive: false,
              unicode: true,
            ).hasMatch(word),
          );
      yield (match, key, _terms[key]!);
    }
  }

  Map<String, String> termsIn(String text) => {
    for (final (_, term, replacement) in _matches(text)) term: replacement,
  };

  /// Gives the device model the whole paragraph with protected terms in place.
  /// If the model removes or changes any markers, translates the surrounding
  /// spans individually so the chosen words still appear exactly as entered.
  Future<String> translateWithDevice(
    String paragraph,
    Future<String> Function(String) translate,
  ) async {
    final matches = _matches(paragraph).toList();
    if (matches.isEmpty) return translate(paragraph);
    var prefix = '⟦SHOKO';
    while (paragraph.contains(prefix)) {
      prefix += 'X';
    }
    final protected = StringBuffer();
    var end = 0;
    for (final (i, (match, _, _)) in matches.indexed) {
      protected.write(paragraph.substring(end, match.start));
      protected.write('$prefix$i⟧');
      end = match.end;
    }
    protected.write(paragraph.substring(end));
    final translated = await translate(protected.toString());
    final markers = RegExp('${RegExp.escape(prefix)}([0-9]+)⟧');
    final found = markers
        .allMatches(translated)
        .map((m) => int.tryParse(m[1]!))
        .toList();
    if (found.length == matches.length &&
        found.toSet().length == matches.length &&
        found.every((i) => i != null && i < matches.length)) {
      return translated.replaceAllMapped(
        markers,
        (m) => matches[int.parse(m[1]!)].$3,
      );
    }

    final result = StringBuffer();
    end = 0;
    for (final (match, _, replacement) in matches) {
      result.write(
        await _translateSpan(paragraph.substring(end, match.start), translate),
      );
      result.write(replacement);
      end = match.end;
    }
    result.write(await _translateSpan(paragraph.substring(end), translate));
    return result.toString();
  }

  static final _hasWord = RegExp(r'[\p{L}\p{N}]', unicode: true);

  static Future<String> _translateSpan(
    String text,
    Future<String> Function(String) translate,
  ) async {
    if (!_hasWord.hasMatch(text)) return text;
    final body = text.trim();
    final start = text.length - text.trimLeft().length;
    final end = text.trimRight().length;
    return '${text.substring(0, start)}${(await translate(body)).trim()}${text.substring(end)}';
  }
}
