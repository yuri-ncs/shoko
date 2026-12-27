class SearchResult {
  final String slug, title, coverUrl;

  /// The source that returned this result.
  final String sourceId;
  const SearchResult(
    this.slug,
    this.title,
    this.coverUrl, {
    required this.sourceId,
  });
}

/// A piece of a novel's chapter list: [chapters] in ascending order, the first
/// of them being chapter number [first] of the novel (1 = the oldest).
///
/// [guessed]: the source worked these out instead of reading them from its
/// index (links built from a pattern, titles that are placeholders). They fill
/// what is missing and never replace what is already stored; a piece that is
/// not guessed corrects them.
///
/// [total]: how many chapters the novel has, when the source already knows it
/// before the whole list has come; the page shows that number meanwhile.
typedef ChapterPage = ({
  int first,
  List<ChapterRef> chapters,
  bool guessed,
  int? total,
});

class NovelInfo {
  final String slug, title, coverUrl, latestChapterUrl;

  /// URL to title for chapters announced but not yet freely readable.
  final Map<String, String> lockedChapters;

  /// Data from the novel's page; empty when the site doesn't provide them.
  final String author, status, synopsis;

  /// The novel's address on the site, for "Copy link"; empty if the source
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
    this.lockedChapters = const {},
  });
}

class ChapterRef {
  final String title, url;

  /// When the chapter came out, if the source gives it in the list.
  final DateTime? date;
  const ChapterRef(this.title, this.url, {this.date});
}

/// One page of a chapter that is read as pictures (a manga). [image] is the
/// picture's address. Some sites only give it on each page's own address:
/// then [url] comes instead, and the picture is looked up when the page is
/// about to show. [referer] goes with the request for sites that only hand
/// their pictures to their own pages.
class MangaPage {
  final String url;
  final String? image, referer;
  const MangaPage({this.url = '', this.image, this.referer});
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
