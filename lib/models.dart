class SearchResult {
  final String slug, title, coverUrl;

  /// The source that returned this result.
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

  /// Data from the novel's page; empty when the site doesn't provide them.
  final String author, status, synopsis;

  /// The novel's address on the site, for "Copiar link"; empty if the source
  /// doesn't provide it.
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

  /// When the chapter came out, if the source gives it in the list.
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

  /// When the chapter came out (or was last modified), if the page says so.
  final DateTime? date;
  const ChapterContent(this.title, this.text, {this.date});
}

/// The page came, but doesn't have the expected structure.
class ParseException implements Exception {
  final String message;
  const ParseException(this.message);
  @override
  String toString() => 'ParseException: $message';
}

/// The page didn't come: network, HTTP status or a block by the site.
class FetchException implements Exception {
  final String message;

  /// The site refused because of a browser check (Cloudflare).
  final bool blocked;
  const FetchException(this.message, {this.blocked = false});
  @override
  String toString() => 'FetchException: $message';
}
