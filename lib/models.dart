class SearchResult {
  final String slug, title, coverUrl;

  /// A fonte que devolveu este resultado.
  final String sourceId;
  const SearchResult(
    this.slug,
    this.title,
    this.coverUrl, {
    this.sourceId = 'freewebnovel',
  });
}

class NovelInfo {
  final String slug, title, coverUrl, latestChapterUrl;

  /// Dados da página da obra; vazios quando o site não traz.
  final String author, status, synopsis;

  /// Endereço da obra no site, para "Copiar link"; vazio se a fonte não informa.
  final String url;
  const NovelInfo(
    this.slug,
    this.title,
    this.coverUrl,
    this.latestChapterUrl, {
    this.author = '',
    this.status = '',
    this.synopsis = '',
    this.url = '',
  });
}

class ChapterRef {
  final String title, url;

  /// Quando o capítulo saiu, se a fonte informa na lista.
  final DateTime? date;
  const ChapterRef(this.title, this.url, {this.date});
}

class IndexPage {
  final List<ChapterRef> chapters;
  final int totalPage;
  const IndexPage(this.chapters, this.totalPage);
}

class ChapterContent {
  final String title, text;

  /// Quando o capítulo saiu (ou foi alterado pela última vez), se a página diz.
  final DateTime? date;
  const ChapterContent(this.title, this.text, {this.date});
}

/// A página veio, mas não tem a estrutura esperada.
class ParseException implements Exception {
  final String message;
  const ParseException(this.message);
  @override
  String toString() => 'ParseException: $message';
}

/// A página não veio: rede, status HTTP ou bloqueio do site.
class FetchException implements Exception {
  final String message;

  /// O site recusou por verificação de navegador (Cloudflare).
  final bool blocked;
  const FetchException(this.message, {this.blocked = false});
  @override
  String toString() => 'FetchException: $message';
}
