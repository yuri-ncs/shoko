class SearchResult {
  final String slug, title, coverUrl;
  const SearchResult(this.slug, this.title, this.coverUrl);
}

class NovelInfo {
  final String slug, title, coverUrl, latestChapterUrl;

  /// Dados da página da obra; vazios quando o site não traz.
  final String author, status, synopsis;
  const NovelInfo(
    this.slug,
    this.title,
    this.coverUrl,
    this.latestChapterUrl, {
    this.author = '',
    this.status = '',
    this.synopsis = '',
  });
}

class ChapterRef {
  final String title, url;
  const ChapterRef(this.title, this.url);
}

class IndexPage {
  final List<ChapterRef> chapters;
  final int totalPage;
  const IndexPage(this.chapters, this.totalPage);
}

class ChapterContent {
  final String title, text;
  const ChapterContent(this.title, this.text);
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
