import 'dart:typed_data';

import 'models.dart';

/// Where the novels come from. Everything the app needs from a site goes
/// through here: no screen or task calls the site directly.
abstract class Source {
  /// Stable and unique: "freewebnovel", "someone/site-x".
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

/// The novel is from a source that is no longer installed.
class SourceMissing implements Exception {
  final String sourceId;
  const SourceMissing(this.sourceId);
  @override
  String toString() => 'SourceMissing: $sourceId';
}

/// Lists a source can offer besides search.
const sourceLists = {'popular': 'Populares', 'latest': 'Recentes'};

/// Source that can list novels without a search. It's optional: Explorar only
/// shows the lists of the sources that implement this.
abstract interface class ListingSource {
  /// [kind] is a key of [sourceLists]. Null = the source has no such list.
  Future<List<SearchResult>?> list(String kind);
}
