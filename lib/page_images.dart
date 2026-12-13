import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'l10n.dart';
import 'models.dart';
import 'source_repo.dart' show readUpTo;

/// What the app says it is when it fetches a picture. A plain name: the
/// pictures of a chapter come from wherever the source says (often another
/// host than the site), by a plain GET, with no cookies.
const pageImageUserAgent = 'Shoko/1.0';

/// The most one picture may weigh. A tall webtoon strip runs to a few MB; past
/// this it's a wrong address rather than a page, and it would be held whole in
/// memory. Pictures come from any HTTPS host a source names, so this is the
/// only bound on them.
const maxPictureBytes = 20 * 1024 * 1024;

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
      // Running out of time stops the download itself, not only the wait.
      final timeUp = Completer<void>();
      final timer = Timer(const Duration(seconds: 30), timeUp.complete);
      final int status;
      Uint8List? bytes;
      try {
        final r = await _client.send(
          http.AbortableRequest('GET', uri, abortTrigger: timeUp.future)
            ..headers.addAll({
              'User-Agent': pageImageUserAgent,
              'Referer': ?referer,
            }),
        );
        status = r.statusCode;
        if (status == 200) {
          bytes = await readUpTo(r.stream, maxPictureBytes);
          if (bytes == null) throw FetchException(t('picture is too large'));
        } else {
          r.stream.listen(null).cancel().ignore(); // the error page isn't read
        }
      } on http.RequestAbortedException {
        throw FetchException(t('timed out'));
      } on SocketException catch (e) {
        throw FetchException(e.message);
      } on http.ClientException catch (e) {
        throw FetchException(e.message);
      } finally {
        timer.cancel();
      }
      if (bytes != null && bytes.isNotEmpty) return bytes;
      // Too many at once: wait a little and ask once more.
      if (status == 429 && attempt == 0) {
        await Future<void>.delayed(const Duration(seconds: 2));
        continue;
      }
      throw FetchException('HTTP $status');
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
  int _parallel, _ahead;
  final int count;
  final Future<void> Function(int index) load;

  PageQueue({
    required this.count,
    required this.load,
    int parallel = 3,
    int ahead = 3,
  }) : assert(parallel > 0),
       assert(ahead >= 0),
       _parallel = parallel,
       _ahead = ahead;

  final _wanted = <int>{};
  final _running = <int>{};
  final _done = <int>{};
  int _focus = 0, _visible = 0;
  bool _closed = false;

  bool _settled(int index) => _done.contains(index) || _running.contains(index);

  /// Updates the preload window and concurrency when the connection changes.
  void configure({required int parallel, required int ahead}) {
    assert(parallel > 0 && ahead >= 0);
    _parallel = parallel;
    _ahead = ahead;
    _pump();
  }

  /// [index] is the first page in the current view. A spread gets both of
  /// its pages before prefetching farther ahead.
  void focusOn(int index, {int visiblePages = 1}) {
    if (_closed || count == 0) return;
    _focus = index.clamp(0, count - 1);
    _visible = visiblePages;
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

  int? _next() {
    // Prefetch candidates depend on the *current* focus and budget. A jump or
    // a switch to a metered connection drops speculative work still waiting.
    final stop = _focus + _visible + _ahead;
    for (var i = _focus; _visible != 0 && i < stop && i < count; i++) {
      if (!_settled(i)) return i;
    }
    if (_wanted.isEmpty) return null;
    return _wanted.reduce((a, b) => _rank(a) <= _rank(b) ? a : b);
  }

  void _pump() {
    while (!_closed && _running.length < _parallel) {
      final index = _next();
      if (index == null) return;
      _wanted.remove(index);
      _running.add(index);
      Future<void>.sync(() => load(index)).whenComplete(() {
        _running.remove(index);
        _done.add(index);
        _pump();
      }).ignore();
    }
  }

  /// Stops starting new loads (the chapter was closed).
  void close() {
    _closed = true;
    _wanted.clear();
  }
}
