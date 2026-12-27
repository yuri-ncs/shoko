import 'dart:typed_data';

import 'models.dart';

/// Where the novels come from. Everything the app needs from a site goes
/// through here: no screen or task calls the site directly.
abstract class Source {
  /// Stable and unique: "someone/site-x".
  String get id;
  String get name;

  /// Language of the content ("en", "pt-BR"…).
  String get lang;

  Future<List<SearchResult>> search(String query);

  /// [key] identifies the novel within the source (the "slug" in the database).
  Future<NovelInfo> novel(String key);

  /// Chapters in ascending order. With [afterUrl], only those after it; if it
  /// no longer exists in the source, the whole list may come (the app ignores
  /// the ones it already has).
  Future<List<ChapterRef>> chapters(String key, {String? afterUrl});

  Future<ChapterContent> chapter(String url);

  /// Bytes of the cover, or null if it can't be fetched.
  Future<Uint8List?> cover(String url);
}

/// Source that can hand over a novel's chapter list in pieces as it reads
/// them, in whatever order serves the reader best: a long novel opens with
/// some chapters while the rest arrives. It's optional; without it the list
/// comes whole from [Source.chapters].
abstract interface class PagedSource {
  /// [near] is the chapter number the reader is at (1 = starting): a source
  /// that takes long to list a novel hands over what is around it first.
  Stream<ChapterPage> chapterPages(String key, {int near = 1});
}

/// Source whose chapters can be pages of pictures instead of text.
abstract interface class PagesSource {
  /// Whether this source's chapters are pictures (a manga source).
  bool get readsPages;

  /// The pages of a chapter, in reading order.
  Future<List<MangaPage>> pages(String chapterUrl);

  /// The picture of a page that came without one ([MangaPage.url]).
  Future<String> pageImage(String pageUrl);
}

/// Source that can tell which of its novels a page address is about: what
/// lets a novel be added by pasting its link. It's optional.
abstract interface class LinkSource {
  /// The sites (origins) this source answers for.
  List<String> get origins;

  /// The novel's key, or null if [url] isn't a novel of this source.
  Future<String?> keyFromUrl(String url);
}

/// The novel is from a source that is no longer installed.
class SourceMissing implements Exception {
  final String sourceId;
  const SourceMissing(this.sourceId);
  @override
  String toString() => 'SourceMissing: $sourceId';
}

/// Lists a source can offer besides search.
const sourceLists = {'popular': 'Popular', 'latest': 'Latest'};

typedef CatalogPage = ({List<SearchResult> results, bool hasMore});

/// Source that can list novels without a search. It's optional: Explore only
/// shows the lists of the sources that implement this.
abstract interface class ListingSource {
  /// [kind] is a key of [sourceLists]. Null = the source has no such list.
  Future<CatalogPage?> list(String kind, {int page = 1});
}
