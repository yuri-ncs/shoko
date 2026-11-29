/// A novel's chapter list read from the database a page at a time: a novel
/// can have thousands of chapters, and reading them all to show a dozen was
/// felt every time a list opened.
library;

import 'package:flutter/foundation.dart';

import 'db.dart';

class ChapterWindow extends ChangeNotifier {
  ChapterWindow(this.db, this.novelId, {this.filter = 0, this.desc = true});

  final Db db;
  final int novelId;

  /// Which chapters and in what order ([Db.chapterPage]); [reload] after
  /// changing them.
  int filter;
  bool desc;

  /// Chapters in the list, as of the last [reload].
  int count = 0;

  static const pageSize = 200;
  final _pages = <int, List<ChapterRow>>{};
  final _loading = <int>{};

  // Moves on with each reload and on dispose: a page read before it is stale.
  int _generation = 0;

  /// The chapter at position [i], or null while its page is being read (the
  /// listeners hear when it arrives).
  ChapterRow? at(int i) {
    final page = _pages[i ~/ pageSize];
    if (page == null) {
      _load(i ~/ pageSize);
      return null;
    }
    final j = i % pageSize;
    return j < page.length ? page[j] : null;
  }

  Future<List<ChapterRow>> _read(int page) => db.chapterPage(
    novelId,
    filter: filter,
    desc: desc,
    offset: page * pageSize,
    limit: pageSize,
  );

  Future<void> _load(int page) async {
    if (!_loading.add(page)) return;
    final generation = _generation;
    final rows = await _read(page);
    if (generation != _generation) return;
    _loading.remove(page);
    _pages[page] = rows;
    notifyListeners();
  }

  /// Counts again and reads anew the pages of positions [around] (what is on
  /// screen), swapping them in at once: the rows on screen don't blink.
  Future<void> reload({Iterable<int> around = const []}) async {
    final generation = ++_generation;
    _loading.clear();
    final n = await db.chapterCount(novelId, filter: filter);
    final fresh = <int, List<ChapterRow>>{};
    for (final page in {for (final i in around) i ~/ pageSize}) {
      if (page >= 0 && page * pageSize < n) fresh[page] = await _read(page);
    }
    if (generation != _generation) return;
    count = n;
    _pages
      ..clear()
      ..addAll(fresh);
    notifyListeners();
  }

  @override
  void dispose() {
    _generation++;
    super.dispose();
  }
}
