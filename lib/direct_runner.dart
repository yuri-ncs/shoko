import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:jsf/jsf.dart';

import 'l10n.dart';
import 'script_source.dart';

/// What the app says it is when a script talks to its site directly.
const directUserAgent = 'Shoko/1.0';

/// The cookies the app's direct requests carry: one jar for every source, as
/// a browser has (and as Mihon's single HTTP client has).
abstract class SiteCookies {
  /// The `Cookie` header for a request to [url]; empty when there is none.
  Future<String> read(Uri url);

  /// Keeps the `Set-Cookie` headers a response to [url] brought.
  Future<void> store(Uri url, List<String> setCookies);
}

/// Cookies kept in memory: for as long as the app runs.
// shortcut: by host and name only, ignoring path, expiry and the domain
// attribute; the device's jar ([DeviceCookies]) is the real one when there is
// a screen, this covers the background task and tests.
class MemoryCookies implements SiteCookies {
  final _byHost = <String, Map<String, String>>{};

  @override
  Future<String> read(Uri url) async => [
    for (final e in (_byHost[url.host] ?? const {}).entries)
      '${e.key}=${e.value}',
  ].join('; ');

  @override
  Future<void> store(Uri url, List<String> setCookies) async {
    for (final line in setCookies) {
      final pair = line.split(';').first;
      final at = pair.indexOf('=');
      if (at <= 0) continue;
      (_byHost[url.host] ??= {})[pair.substring(0, at).trim()] = pair
          .substring(at + 1)
          .trim();
    }
  }
}

/// The cookies of the device's WebView (Android's CookieManager): the ones
/// the verification screen and the internal browser have. A site check solved
/// there is carried by the direct requests too, and the other way round.
/// Without the activity (the background task) it falls back to memory.
class DeviceCookies implements SiteCookies {
  static const _channel = MethodChannel('shoko/window');
  final _memory = MemoryCookies();
  bool _native = true;

  @override
  Future<String> read(Uri url) async {
    if (_native) {
      try {
        return await _channel.invokeMethod<String>('cookies', '$url') ?? '';
      } on MissingPluginException {
        _native = false;
      } on PlatformException {
        _native = false;
      }
    }
    return _memory.read(url);
  }

  @override
  Future<void> store(Uri url, List<String> setCookies) async {
    if (setCookies.isEmpty) return;
    if (_native) {
      try {
        await _channel.invokeMethod<void>('setCookies', {
          'url': '$url',
          'cookies': setCookies,
        });
        return;
      } on MissingPluginException {
        _native = false;
      } on PlatformException {
        _native = false;
      }
    }
    await _memory.store(url, setCookies);
  }
}

/// How scripts reach their sites when they run in the app's own JavaScript
/// engine: a plain connection, with the shared cookies.
///
/// It goes under the app's own name. A site that let the browser through a
/// check gives a `cf_clearance` cookie, which only holds for the browser that
/// earned it: with one, the request goes under the browser's name instead.
///
/// Answers carrying Cloudflare's challenge header (`cf-mitigated: challenge`,
/// the documented way to spot one) are counted in [challenges]: the runner
/// uses that to hand the source over to the internal browser.
class SiteTransport implements JsStreamingFetchTransport {
  final http.Client _client;
  final SiteCookies cookies;

  /// The internal browser's User-Agent, for requests carrying its clearance.
  final Future<String> Function() browserUserAgent;
  SiteTransport({
    http.Client? client,
    SiteCookies? cookies,
    Future<String> Function()? browserUserAgent,
  }) : _client = client ?? http.Client(),
       cookies = cookies ?? MemoryCookies(),
       browserUserAgent = browserUserAgent ?? (() async => '');

  /// How many challenge pages came so far.
  int challenges = 0;

  Future<http.StreamedResponse> _send(
    String method,
    Uri url, {
    List<List<String>> headers = const [],
    Uint8List? body,
    Future<void>? abort,
  }) async {
    final request = http.AbortableRequest(method, url, abortTrigger: abort)
      // The engine follows redirects itself, checking each one against the
      // sites the source may use.
      ..followRedirects = false;
    for (final h in headers) {
      if (h.length < 2) continue;
      final name = h[0].toLowerCase();
      // A browser doesn't let a page set these either.
      if (name == 'cookie' || name == 'user-agent' || name == 'host') continue;
      request.headers[name] = request.headers.containsKey(name)
          ? '${request.headers[name]}, ${h[1]}'
          : h[1];
    }
    if (body != null) request.bodyBytes = body;
    final cookie = await cookies.read(url);
    if (cookie.isNotEmpty) request.headers['cookie'] = cookie;
    final browser = cookie.contains('cf_clearance=')
        ? await browserUserAgent()
        : '';
    request.headers['user-agent'] = browser.isEmpty ? directUserAgent : browser;
    final response = await _client.send(request);
    await cookies.store(url, response.headersSplitValues['set-cookie'] ?? []);
    if (response.headers['cf-mitigated'] == 'challenge') challenges++;
    return response;
  }

  @override
  Future<JsFetchResponse> send(
    JsFetchRequest request,
    JsFetchCancellation cancellation,
  ) async {
    cancellation.throwIfCancelled();
    final aborted = Completer<void>();
    final stop = cancellation.onCancel((_) {
      if (!aborted.isCompleted) aborted.complete();
    });
    try {
      final body =
          request.body ??
          (request.bodyStream == null
              ? null
              : Uint8List.fromList(
                  await request.bodyStream!.expand((b) => b).toList(),
                ));
      final response = await _send(
        request.method,
        request.url,
        headers: request.headers,
        body: body,
        abort: aborted.future,
      );
      return JsFetchResponse(
        status: response.statusCode,
        statusText: response.reasonPhrase ?? '',
        headers: [
          for (final e in response.headersSplitValues.entries)
            for (final v in e.value) [e.key, v],
        ],
        body: response.stream,
      );
    } finally {
      stop();
    }
  }

  /// The bytes at [url] (a cover), or null when it doesn't come.
  Future<Uint8List?> bytes(Uri url, {int max = 5 * 1024 * 1024}) async {
    try {
      final r = await _send('GET', url).timeout(const Duration(seconds: 30));
      if (r.statusCode != 200) return null;
      final out = BytesBuilder(copy: false);
      await for (final chunk in r.stream) {
        out.add(chunk);
        if (out.length > max) return null;
      }
      return out.takeBytes();
    } on Exception {
      return null;
    }
  }

  @override
  void close() => _client.close();
}

/// What a page in a browser has and the engine doesn't, that scripts (and the
/// DOM library) count on: base64 in `atob`/`btoa`, on "binary" strings (one
/// character per byte), as in a browser; and a bare `Intl.NumberFormat`.
const _browserBasics = r'''
(() => {
  const abc = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  if (typeof globalThis.atob !== 'function') {
    globalThis.atob = (input) => {
      const s = String(input).replace(/[\t\n\f\r =]/g, '');
      if (s.length % 4 === 1 || /[^A-Za-z0-9+/]/.test(s)) {
        throw new Error('atob: not base64');
      }
      let out = '', bits = 0, value = 0;
      for (const c of s) {
        value = (value << 6) | abc.indexOf(c);
        bits += 6;
        if (bits >= 8) {
          bits -= 8;
          out += String.fromCharCode((value >> bits) & 255);
        }
      }
      return out;
    };
  }
  // shortcut: only Intl.NumberFormat, and only what the DOM library's CSS
  // part asks of it (numbers without grouping, a few decimals). A script that
  // needs real localisation won't find it here.
  if (typeof globalThis.Intl === 'undefined') {
    globalThis.Intl = {
      NumberFormat: class {
        constructor(_, options = {}) {
          this.digits = options.maximumFractionDigits ?? 3;
        }
        format(n) {
          return String(Number(Number(n).toFixed(this.digits)));
        }
      },
    };
  }
  if (typeof globalThis.btoa !== 'function') {
    globalThis.btoa = (input) => {
      const s = String(input);
      let out = '';
      for (let i = 0; i < s.length; i += 3) {
        const a = s.charCodeAt(i), b = s.charCodeAt(i + 1), c = s.charCodeAt(i + 2);
        if (a > 255 || b > 255 || c > 255) throw new Error('btoa: not binary');
        const n = (a << 16) | ((b || 0) << 8) | (c || 0);
        out += abc[(n >> 18) & 63] + abc[(n >> 12) & 63] +
          (i + 1 < s.length ? abc[(n >> 6) & 63] : '=') +
          (i + 2 < s.length ? abc[n & 63] : '=');
      }
      return out;
    };
  }
})();
''';

/// Runs a source script in the app's own JavaScript engine (QuickJS), with no
/// browser: its `fetch` is a plain connection ([SiteTransport]), and
/// `DOMParser` comes from a DOM written in JavaScript (linkedom), loaded only
/// for scripts that use it. This is how most sources run; a site that demands
/// a real browser is handed to [WebScriptRunner] by [SourceRunner].
///
/// The script may only reach its own sites (the source's origins), checked on
/// every request and redirect; `location` is its first site, as on the page a
/// browser would run it in.
class DirectScriptRunner extends ScriptRunner {
  final List<String> origins;
  final String script, lang;
  final SiteTransport transport;
  final Future<String> Function() domSource;

  /// How long the script may run without waiting on anything.
  final Duration busyLimit;
  DirectScriptRunner(
    this.origins,
    this.script, {
    required this.transport,
    this.lang = '',
    this.busyLimit = const Duration(seconds: 10),
    Future<String> Function()? domSource,
  }) : domSource =
           domSource ?? (() => rootBundle.loadString('assets/js/dom.js'));

  JsRuntime? _js;
  Future<JsRuntime>? _ready;

  Future<JsRuntime> _start() async {
    final watch = Stopwatch()..start();
    final js = JsRuntime(
      options: JsRuntimeOptions(
        memoryLimitBytes: 128 * 1024 * 1024,
        maxStackSizeBytes: 1024 * 1024,
        // A script stuck in a loop is interrupted instead of holding the app.
        timeout: busyLimit,
        fetch: JsFetchOptions(
          transport: transport,
          baseUrl: Uri.parse('${origins.first}/'),
          allowRequest: (url) => origins.contains(url.origin),
        ),
      ),
    );
    try {
      js.execInitScript(_browserBasics);
      js.execInitScript('''
globalThis.location = new URL(${jsonEncode('${origins.first}/')});
globalThis.SOURCE_LANG = ${jsonEncode(lang)};
globalThis.__shoko = {ops: null};
globalThis.registerSource = (ops) => { globalThis.__shoko.ops = ops; };''');
      final dom = script.contains('DOMParser');
      if (dom) js.execInitScript(await domSource());
      js.execInitScript(script);
      debugPrint(
        'shoko: ${origins.first} ($lang) started in the app engine in '
        '${watch.elapsedMilliseconds} ms${dom ? ', with the DOM' : ''}',
      );
    } on Object {
      js.dispose();
      rethrow;
    }
    return _js = js;
  }

  @override
  Future<Object?> call(String op, List<Object?> args) async {
    final JsRuntime js;
    try {
      js = await (_ready ??= _start());
    } on Object catch (e) {
      _ready = null;
      throw ScriptError(t('the script did not start: {e}', {'e': e}));
    }
    if (op == 'cover') {
      final bytes = await transport.bytes(Uri.parse(args.first as String));
      if (bytes == null) throw ScriptError(t('cover: no image'));
      return base64Encode(bytes);
    }
    final before = transport.challenges;
    final Object? raw;
    try {
      raw = await js.evalAsync('''
(async () => {
  const st = globalThis.__shoko;
  try {
    if (!st || !st.ops) throw new Error(${jsonEncode(t('the script did not register the source'))});
    if (typeof st.ops[${jsonEncode(op)}] !== 'function') {
      return JSON.stringify({ok: false, missing: true, error: ${jsonEncode(t('the source does not have the operation {op}', {'op': op}))}});
    }
    const data = await st.ops[${jsonEncode(op)}](...${jsonEncode(args)});
    return JSON.stringify({ok: true, data: data === undefined ? null : data});
  } catch (e) {
    return JSON.stringify({ok: false, error: String(e), blocked: !!(e && e.blocked)});
  }
})()''');
    } on Object catch (e) {
      // Interrupted (a loop past the time limit), out of memory, a bug.
      throw ScriptError('$e');
    }
    // Through JSON, as from the browser: the same values reach the checks.
    final r = jsonDecode(raw as String) as Map<String, dynamic>;
    if (r['ok'] == true) return r['data'];
    throw ScriptError(
      '${r['error']}',
      blocked: r['blocked'] == true || transport.challenges != before,
      missing: r['missing'] == true,
    );
  }

  void dispose() {
    _js?.dispose();
    _js = null;
    _ready = null;
  }
}

/// Runs a source the way Mihon does: directly by default, and in the internal
/// browser only once the site asks for a browser check. From then on, for as
/// long as the app runs, that source stays in the browser (where the check
/// can be solved); the next time the app opens it tries directly again,
/// which works when the browser's clearance is accepted from the app too.
class SourceRunner extends ScriptRunner {
  final ScriptRunner direct;
  final ScriptRunner Function() _makeBrowser;
  bool _inBrowser;
  SourceRunner({
    required this.direct,
    required ScriptRunner Function() browser,
    bool browserOnly = false,
  }) : _makeBrowser = browser,
       _inBrowser = browserOnly;

  ScriptRunner? _browser;
  ScriptRunner get _page => _browser ??= _makeBrowser();

  /// Whether calls go to the internal browser now.
  bool get inBrowser => _inBrowser;

  @override
  Future<Object?> call(String op, List<Object?> args) async {
    if (!_inBrowser) {
      try {
        return await direct.call(op, args);
      } on ScriptError catch (e) {
        if (!e.blocked) rethrow;
        _inBrowser = true;
        debugPrint(
          'shoko: $op met a site check; the source moves to the browser',
        );
      }
    }
    return _page.call(op, args);
  }

  @override
  Future<bool> stuck() => _inBrowser ? _page.stuck() : direct.stuck();

  /// Lets go of the engine (no source uses this runner any more).
  void dispose() {
    final d = direct;
    if (d is DirectScriptRunner) d.dispose();
  }
}
