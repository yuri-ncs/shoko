import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'l10n.dart';
import 'models.dart';

/// What the app says it is when it fetches a picture. A plain name: the
/// pictures of a chapter come from wherever the source says (often another
/// host than the site), by a plain GET, with no cookies.
const pageImageUserAgent = 'Shoko/1.0';

/// The pictures of manga pages: fetched over the network once and kept on disk
/// for a while, so going back a page (or reopening the chapter) doesn't fetch
/// them again. This is a cache, apart from the downloads: it empties itself.
class PageImages {
  final http.Client _client;
  final Directory _dir;

  /// How long a picture stays on disk since it was last used.
  final Duration keep;

  /// Most the cache holds; past it, the pictures used longest ago go first.
  final int maxBytes;

  PageImages({
    http.Client? client,
    Directory? dir,
    this.keep = const Duration(days: 1),
    this.maxBytes = 300 * 1024 * 1024,
  }) : _client = client ?? http.Client(),
       _dir =
           dir ?? Directory('${Directory.systemTemp.path}/shoko-page-images');

  File _file(String url) =>
      File('${_dir.path}/${sha1.convert(utf8.encode(url))}');

  /// The picture at [url] (https only). [referer] goes along when the site
  /// only hands its pictures to its own pages.
  /// [cache] = false for a download, which stores the picture itself.
  Future<Uint8List> get(
    String url, {
    String? referer,
    bool cache = true,
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      throw ParseException(t('page picture with an invalid address'));
    }
    final file = _file(url);
    try {
      if (await file.exists()) {
        final bytes = await file.readAsBytes();
        // Used now: the size cap drops the ones used longest ago first.
        file.setLastModified(DateTime.now()).ignore();
        return bytes;
      }
    } on FileSystemException {
      // An unreadable copy: fetch it again.
    }
    final bytes = await _fetch(uri, referer);
    if (!cache) return bytes;
    try {
      await _dir.create(recursive: true);
      // Written whole or not at all: a half picture must not look cached.
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(file.path);
    } on FileSystemException {
      // No room or no folder: the picture still shows, it just isn't kept.
    }
    return bytes;
  }

  Future<Uint8List> _fetch(Uri uri, String? referer) async {
    for (var attempt = 0; ; attempt++) {
      final http.Response r;
      try {
        r = await _client
            .get(
              uri,
              headers: {'User-Agent': pageImageUserAgent, 'Referer': ?referer},
            )
            .timeout(const Duration(seconds: 30));
      } on TimeoutException {
        throw FetchException(t('timed out'));
      } on SocketException catch (e) {
        throw FetchException(e.message);
      } on http.ClientException catch (e) {
        throw FetchException(e.message);
      }
      if (r.statusCode == 200 && r.bodyBytes.isNotEmpty) return r.bodyBytes;
      // Too many at once: wait a little and ask once more.
      if (r.statusCode == 429 && attempt == 0) {
        await Future<void>.delayed(const Duration(seconds: 2));
        continue;
      }
      throw FetchException('HTTP ${r.statusCode}');
    }
  }

  /// Deletes the pictures unused for longer than [keep], then the ones used
  /// longest ago until the rest fits in [maxBytes]. Returns how many went.
  Future<int> sweep({DateTime? now}) async {
    if (!await _dir.exists()) return 0;
    final limit = (now ?? DateTime.now()).subtract(keep);
    var gone = 0, total = 0;
    final kept = <(File, FileStat)>[];
    await for (final entry in _dir.list()) {
      if (entry is! File) continue;
      try {
        final stat = await entry.stat();
        if (stat.modified.isBefore(limit)) {
          await entry.delete();
          gone++;
        } else {
          kept.add((entry, stat));
          total += stat.size;
        }
      } on FileSystemException {
        // In use or already gone: the next sweep deals with it.
      }
    }
    kept.sort((a, b) => a.$2.modified.compareTo(b.$2.modified));
    for (final (file, stat) in kept) {
      if (total <= maxBytes) break;
      try {
        await file.delete();
        gone++;
        total -= stat.size;
      } on FileSystemException {
        // Same as above.
      }
    }
    return gone;
  }
}

/// The app's one picture cache: pages of chapters, and covers that live on
/// another host than their source's site.
final pageImages = PageImages();

/// The order in which the pages of a chapter load: the one being looked at
/// first, then the ones right after it, a few at a time, and only then the
/// ones left behind. Moving to another part of the chapter moves the order
/// with it, so a jump doesn't wait for pages nobody is looking at.
class PageQueue {
  /// How many pages load at once.
  final int parallel;

  /// How many pages after the one being looked at load ahead of time.
  final int ahead;
  final int count;
  final Future<void> Function(int index) load;

  PageQueue({
    required this.count,
    required this.load,
    this.parallel = 3,
    this.ahead = 3,
  });

  final _wanted = <int>{};
  final _running = <int>{};
  final _done = <int>{};
  int _focus = 0;
  bool _closed = false;

  bool _settled(int index) => _done.contains(index) || _running.contains(index);

  /// Page [index] is the one being looked at: it and the next ones go first.
  void focusOn(int index) {
    if (_closed || count == 0) return;
    _focus = index.clamp(0, count - 1);
    for (var i = _focus; i <= _focus + ahead && i < count; i++) {
      if (!_settled(i)) _wanted.add(i);
    }
    _pump();
  }

  /// Page [index] is on screen or close to it: it has to load, after whatever
  /// is nearer to the page being looked at.
  void want(int index) {
    if (_closed || index < 0 || index >= count || _settled(index)) return;
    // A strip resumed at page N builds every page before it once; those far
    // behind load when scrolled back to, not all at once now.
    // shortcut: "far" is 10 pages behind the estimated page; a strip whose
    // page heights throw the estimate off by more would leave earlier pages
    // blank until scrolled, upgrade to visibility-based wants if that shows up.
    if (index < _focus - 10) return;
    _wanted.add(index);
    _pump();
  }

  /// Page [index] has to load again (it failed, or its picture was dropped).
  void forget(int index) => _done.remove(index);

  /// From the page being looked at onwards, in order; then the ones before
  /// it, nearest first.
  int _rank(int index) =>
      index >= _focus ? index - _focus : count + (_focus - index);

  void _pump() {
    while (!_closed && _running.length < parallel && _wanted.isNotEmpty) {
      final index = _wanted.reduce((a, b) => _rank(a) <= _rank(b) ? a : b);
      _wanted.remove(index);
      _running.add(index);
      load(index).whenComplete(() {
        _running.remove(index);
        _done.add(index);
        // Keep a few pages ahead of the reader ready.
        if (!_closed) focusOn(_focus);
      });
    }
  }

  /// Stops starting new loads (the chapter was closed).
  void close() {
    _closed = true;
    _wanted.clear();
  }
}
