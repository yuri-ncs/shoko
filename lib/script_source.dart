import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;
import 'package:http/http.dart' as http;

import 'browser_client.dart';
import 'db.dart';
import 'l10n.dart';
import 'models.dart';
import 'page_images.dart';
import 'source.dart';
import 'source_repo.dart';

/// The script failed; [blocked] = the site asked for a browser check.
class ScriptError implements Exception {
  final String message;
  final bool blocked;

  /// The script didn't register the requested operation (lists are optional).
  final bool missing;
  const ScriptError(this.message, {this.blocked = false, this.missing = false});
  @override
  String toString() => 'ScriptError: $message';
}

/// What actually runs a script operation. In the app it's the
/// [WebScriptRunner]; in tests, a fake one.
abstract class ScriptRunner {
  /// [op] is `search`, `novel`, `chapters`, `chapter` or `cover` (the last
  /// one belongs to the app, not the script: it returns the image in base64).
  /// Fails with [ScriptError].
  Future<Object?> call(String op, List<Object?> args);

  /// Called when an operation times out: has the page stopped responding
  /// for good (script stuck in a loop)? That holds up the whole internal
  /// browser, not just this source.
  Future<bool> stuck() async => false;
}

/// A source installed by the owner. The script only receives the search
/// term, the novel's key and URLs; everything it returns goes through
/// validation before being used, and is treated as text.
class ScriptSource
    implements Source, ListingSource, PagedSource, LinkSource, PagesSource {
  final SourceRow row;
  final ScriptRunner runner;
  final Duration timeout;

  /// 'manga' or 'novel': what the script's header says it reads.
  final String kind;

  /// The language this source is in, for a script that offers several (one
  /// source per language, see [SourceRow.sourceIdFor]). Null = the row's own.
  final String? language;

  /// Notified once, when the source hangs the internal browser.
  final Future<void> Function()? onStuck;
  ScriptSource(
    this.row,
    this.runner, {
    this.timeout = const Duration(seconds: 60),
    this.onStuck,
    this.kind = 'novel',
    this.language,
  });

  // A working operation (e.g. Latest) does not prove another one
  // (e.g. search) has cleared its browser check.
  final _blockedOps = <String>{};
  final _needsVerification = ValueNotifier(false);
  ValueListenable<bool> get needsVerification => _needsVerification;

  bool _dead = false;
  FetchException get _deadError => FetchException(
    t(
      '{name} hung the internal browser and was turned off. Close and reopen the app.',
      {'name': name},
    ),
  );

  @override
  String get id => row.sourceIdFor(lang);

  /// With several languages, the name says which one this is.
  @override
  String get name =>
      row.langs.length < 2 ? row.name : '${row.name} · ${lang.toUpperCase()}';
  @override
  String get lang => language ?? row.langs.firstOrNull ?? row.lang;

  /// The page the script runs on; it's where the site's check gets solved.
  String get origin => row.origins.first;

  @override
  List<String> get origins => row.origins;

  /// Through the optional `fromUrl(url)` operation.
  @override
  Future<String?> keyFromUrl(String url) => _run(
    'fromUrl',
    [url],
    (raw) => raw is String && raw.trim().isNotEmpty ? raw.trim() : null,
    ifMissing: () => null,
  );

  Future<T> _run<T>(
    String op,
    List<Object?> args,
    FutureOr<T> Function(Object? raw) check, {
    T Function()? ifMissing,
    Duration? limit,
  }) async {
    if (_dead) throw _deadError;
    try {
      final result = await check(
        await runner.call(op, args).timeout(limit ?? timeout),
      );
      if (_blockedOps.remove(op)) {
        _needsVerification.value = _blockedOps.isNotEmpty;
      }
      return result;
    } on ScriptError catch (e) {
      if (e.blocked) {
        _blockedOps.add(op);
        _needsVerification.value = true;
      }
      // An optional operation the script doesn't have.
      if (e.missing && ifMissing != null) return ifMissing();
      throw FetchException('$name: ${e.message}', blocked: e.blocked);
    } on TimeoutException {
      // An ordinary delay (network, promise that never resolves) only loses
      // this call. A script stuck in a loop doesn't give the browser back:
      // the source is taken out.
      if (await runner.stuck()) {
        _dead = true;
        await onStuck?.call();
        throw _deadError;
      }
      throw FetchException(
        t('{name}: the source did not answer in time', {'name': name}),
      );
    } on http.ClientException catch (e) {
      throw FetchException('$name: ${e.message}');
    } on SourceResultException catch (e) {
      throw ParseException('$name: ${e.message}');
    }
  }

  @override
  Future<List<SearchResult>> search(String query) =>
      _run('search', [query], (raw) => checkSearch(raw, id, row.origins));

  @override
  Future<CatalogPage?> list(String kind, {int page = 1}) async {
    if (_dead || !sourceLists.containsKey(kind)) return null;
    return _run(
      kind,
      [page],
      (raw) => (
        results: checkSearch(
          raw is Map ? raw['results'] : raw,
          id,
          row.origins,
        ),
        hasMore: raw is Map && raw['hasMore'] == true,
      ),
      ifMissing: () => null,
    );
  }

  @override
  Future<NovelInfo> novel(String key) =>
      _run('novel', [key], (raw) => checkNovelInfo(raw, key, row.origins));

  @override
  Future<List<ChapterRef>> chapters(String key, {String? afterUrl}) => _run(
    'chapters',
    [key, afterUrl],
    (raw) => checkChaptersApart(raw, row.origins),
  );

  /// The chapter list in pieces, through the optional
  /// `chapterPage(key, step, near)` operation: the app asks for step 1, 2… up
  /// to the `steps` the script says there are. A script without it gives the
  /// whole list as one piece.
  ///
  /// Each step has its own time limit, and a longer one than the other
  /// operations: a script that paces its requests to the site's limit spends
  /// most of a step waiting its turn.
  @override
  Stream<ChapterPage> chapterPages(String key, {int near = 1}) async* {
    for (var step = 1; ; step++) {
      final piece = await _run(
        'chapterPage',
        [key, step, near],
        (raw) => checkChapterPageApart(raw, row.origins),
        ifMissing: () => null,
        limit: const Duration(minutes: 2),
      );
      if (piece == null) {
        yield (
          first: 1,
          chapters: await chapters(key),
          guessed: false,
          total: null,
        );
        return;
      }
      yield (
        first: piece.first,
        chapters: piece.chapters,
        guessed: piece.guessed,
        total: piece.total,
      );
      if (step >= piece.steps) return;
    }
  }

  @override
  Future<ChapterContent> chapter(String url) async {
    if (!inOrigins(url, row.origins)) {
      throw ParseException(
        t('{name}: chapter outside the sites of the source', {'name': name}),
      );
    }
    return _run('chapter', [url], checkChapter);
  }

  @override
  bool get readsPages => kind == 'manga';

  /// Through the `pages(chapterUrl)` operation.
  @override
  Future<List<MangaPage>> pages(String chapterUrl) async {
    if (!inOrigins(chapterUrl, row.origins)) {
      throw ParseException(
        t('{name}: chapter outside the sites of the source', {'name': name}),
      );
    }
    return _run('pages', [chapterUrl], (raw) => checkPages(raw, row.origins));
  }

  /// Through the optional `image(pageUrl)` operation.
  @override
  Future<String> pageImage(String pageUrl) =>
      _run('image', [pageUrl], checkPageImage);

  @override
  Future<Uint8List?> cover(String url) async {
    if (_dead || !inOrigins(url, row.origins)) return null;
    // A picture on another host than the page the script runs on can't be read
    // from that page (the browser keeps one site's page from reading another
    // site's answers), so the app fetches it itself.
    if (Uri.parse(url).origin != origin) {
      try {
        // Match a browser's cross-origin image request. Some image hosts
        // reject covers without a referrer. Never send the title or query.
        return await pageImages.get(url, referer: '$origin/');
      } on Exception {
        return null;
      }
    }
    try {
      final raw = await runner.call('cover', [url]).timeout(timeout);
      return raw is String ? base64Decode(raw) : null;
    } on Exception {
      return null; // novel with no stored cover; not a reason to fail
    }
  }
}

/// Page setup: stores the operations the script registers and notes when one
/// of its requests hits the Cloudflare check.
const _prelude = '''
(() => {
  const st = window.__shoko = {ops: null, blocked: false};
  const realFetch = window.fetch.bind(window);
  window.fetch = async (...a) => {
    const r = await realFetch(...a);
    if ((r.status === 403 || r.status === 503) && r.headers.get('cf-mitigated')) st.blocked = true;
    return r;
  };
  window.registerSource = (ops) => { st.ops = ops; };
})();
''';

const _maxCoverBytes = 5 * 1024 * 1024;

/// Runs the script in an invisible WebView opened on the source's own site
/// (the first declared origin), which only navigates within its origins.
class WebScriptRunner extends ScriptRunner {
  final HiddenPage _page;

  /// [lang] reaches the script as the global `SOURCE_LANG`: a script that
  /// offers several languages runs once per language, each in its own page.
  WebScriptRunner(
    List<String> origins,
    String script,
    String userAgent, {
    String lang = '',
  }) : _page = HiddenPage(
         Uri.parse('${origins.first}/robots.txt'),
         userAgent,
         origins: origins,
         setup: '$_prelude\nconst SOURCE_LANG = ${jsonEncode(lang)};\n$script',
       );

  /// Closes the page (no source uses this runner any more).
  void dispose() => _page.dispose();

  @override
  Future<bool> stuck() async {
    try {
      await _page.eval(
        (id) => 'Shoko.postMessage(JSON.stringify({id: $id}))',
        timeout: const Duration(seconds: 3),
      );
      return false;
    } on Object {
      return true;
    }
  }

  @override
  Future<Object?> call(String op, List<Object?> args) async {
    if (op == 'cover') {
      final r = await _page.eval((id) => fetchJs(id, args.first as String));
      final body = r['body'];
      if (r['status'] != 200 || body is! String) {
        throw ScriptError(
          t('cover: {e}', {'e': r['error'] ?? 'HTTP ${r['status']}'}),
        );
      }
      // base64 takes 4/3 of the image's size.
      if (body.length > _maxCoverBytes * 4 ~/ 3) {
        throw ScriptError(t('cover is too large'));
      }
      return body;
    }
    // shortcut: there is a single block flag per page; two calls at the same
    // time can swap the signal between them. Becomes per-call if sources
    // start running operations in parallel.
    final r = await _page.eval(
      (id) =>
          '''
(async () => {
  const st = window.__shoko;
  const send = (m) => Shoko.postMessage(JSON.stringify({id: $id, ...m}));
  try {
    if (!st || !st.ops) throw new Error(${jsonEncode(t('the script did not register the source'))});
    if (typeof st.ops[${jsonEncode(op)}] !== 'function') {
      return send({ok: false, missing: true, error: ${jsonEncode(t('the source does not have the operation {op}', {'op': op}))}});
    }
    st.blocked = false;
    const data = await st.ops[${jsonEncode(op)}](...${jsonEncode(args)});
    send({ok: true, data: data === undefined ? null : data});
  } catch (e) {
    // Blocked: the app saw a Cloudflare challenge, or the script said so
    // with an error marked `blocked = true` (the site's own check).
    send({ok: false, error: String(e), blocked: !!((st && st.blocked) || (e && e.blocked))});
  }
})();''',
    );
    if (r['ok'] == true) return r['data'];
    throw ScriptError(
      '${r['error']}',
      blocked: r['blocked'] == true,
      missing: r['missing'] == true,
    );
  }
}
