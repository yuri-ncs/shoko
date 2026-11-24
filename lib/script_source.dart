import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'browser_client.dart';
import 'db.dart';
import 'models.dart';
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
class ScriptSource implements Source, ListingSource {
  final SourceRow row;
  final ScriptRunner runner;
  final Duration timeout;

  /// Notified once, when the source hangs the internal browser.
  final Future<void> Function()? onStuck;
  ScriptSource(
    this.row,
    this.runner, {
    this.timeout = const Duration(seconds: 60),
    this.onStuck,
  });

  bool _dead = false;
  FetchException get _deadError => FetchException(
    '$name travou o navegador interno e foi desligada. Feche e abra o app.',
  );

  @override
  String get id => row.id;
  @override
  String get name => row.name;
  @override
  String get lang => row.lang;

  /// The page the script runs on; it's where the site's check gets solved.
  String get origin => row.origins.first;

  bool _mine(String url) {
    final u = Uri.tryParse(url);
    return u != null && u.scheme == 'https' && row.origins.contains(u.origin);
  }

  Future<T> _run<T>(
    String op,
    List<Object?> args,
    T Function(Object? raw) check,
  ) async {
    if (_dead) throw _deadError;
    try {
      return check(await runner.call(op, args).timeout(timeout));
    } on ScriptError catch (e) {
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
      throw FetchException('$name: a fonte não respondeu a tempo');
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
  Future<List<SearchResult>?> list(String kind) async {
    if (_dead || !sourceLists.containsKey(kind)) return null;
    try {
      return checkSearch(
        await runner.call(kind, const []).timeout(timeout),
        id,
        row.origins,
      );
    } on ScriptError catch (e) {
      if (e.missing) return null;
      throw FetchException('$name: ${e.message}', blocked: e.blocked);
    } on TimeoutException {
      throw FetchException('$name: a fonte não respondeu a tempo');
    } on http.ClientException catch (e) {
      throw FetchException('$name: ${e.message}');
    } on SourceResultException catch (e) {
      throw ParseException('$name: ${e.message}');
    }
  }

  @override
  Future<NovelInfo> novel(String key) =>
      _run('novel', [key], (raw) => checkNovelInfo(raw, key, row.origins));

  @override
  Future<List<ChapterRef>> chapters(String key, {String? afterUrl}) => _run(
    'chapters',
    [key, afterUrl],
    (raw) => checkChapters(raw, row.origins),
  );

  @override
  Future<ChapterContent> chapter(String url) async {
    if (!_mine(url)) {
      throw ParseException('$name: capítulo fora dos sites da fonte');
    }
    return _run('chapter', [url], checkChapter);
  }

  @override
  Future<Uint8List?> cover(String url) async {
    if (_dead || !_mine(url)) return null;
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
  WebScriptRunner(List<String> origins, String script, String userAgent)
    : _page = HiddenPage(
        Uri.parse('${origins.first}/robots.txt'),
        userAgent,
        origins: origins,
        setup: '$_prelude\n$script',
      );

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
        throw ScriptError('capa: ${r['error'] ?? 'HTTP ${r['status']}'}');
      }
      // base64 takes 4/3 of the image's size.
      if (body.length > _maxCoverBytes * 4 ~/ 3) {
        throw const ScriptError('capa grande demais');
      }
      return body;
    }
    // ponytail: there is a single block flag per page; two calls at the same
    // time can swap the signal between them. Becomes per-call if sources
    // start running operations in parallel.
    final r = await _page.eval(
      (id) =>
          '''
(async () => {
  const st = window.__shoko;
  const send = (m) => Shoko.postMessage(JSON.stringify({id: $id, ...m}));
  try {
    if (!st || !st.ops) throw new Error('o script não registrou a fonte');
    if (typeof st.ops[${jsonEncode(op)}] !== 'function') {
      return send({ok: false, missing: true, error: 'a fonte não tem a operação ' + ${jsonEncode(op)}});
    }
    st.blocked = false;
    const data = await st.ops[${jsonEncode(op)}](...${jsonEncode(args)});
    send({ok: true, data: data === undefined ? null : data});
  } catch (e) {
    // Bloqueio: o app viu um desafio do Cloudflare, ou o script avisou com
    // um erro marcado `blocked = true` (verificação própria do site).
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
