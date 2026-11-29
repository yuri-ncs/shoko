import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:jsf/jsf.dart';

import 'l10n.dart';
import 'script_source.dart';
import 'source_repo.dart' show readUpTo;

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
class SiteTransport {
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
    return response;
  }

  /// The bytes at [url] (a cover), or null when it doesn't come.
  Future<Uint8List?> bytes(Uri url, {int max = 5 * 1024 * 1024}) async {
    try {
      final r = await _send('GET', url).timeout(const Duration(seconds: 30));
      if (r.statusCode != 200) return null;
      return await readUpTo(r.stream, max);
    } on Exception {
      return null;
    }
  }
}

/// The most a script's request may bring back. The answer is held whole on its
/// way to the engine (whose memory is 128 MB), and a source can have 16
/// requests going at once.
const _maxAnswerBytes = 16 * 1024 * 1024;

/// What a page in a browser has and the engine doesn't, that scripts (and the
/// DOM library) count on: base64 in `atob`/`btoa`, on "binary" strings (one
/// character per byte), as in a browser; and a bare `Intl.NumberFormat`.
///
/// Also two shortcuts for what the engine has but writes in JavaScript, slowly
/// (a list of 2,000 chapters spent about 0.5 s in `new URL` and 0.1 s
/// decoding its page): an address already in its final form (http or https,
/// plain ASCII, lowercase host, no port, nothing to encode or resolve) is
/// built directly, and UTF-8 text is decoded by the engine's native
/// `escape`/`decodeURIComponent`. Anything else goes to the full versions, so
/// every result is the same as theirs.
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
(() => {
  const Full = globalThis.URL;
  if (typeof Full !== 'function') return;
  // scheme://host, the host in lowercase labels and not a number at the end
  // (that would be an IPv4 address, which the full parser rewrites).
  const ORIGIN = /^(https?):\/\/((?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.)*[a-z](?:[a-z0-9-]*[a-z0-9])?)(?=[/?#]|$)/;
  // Characters that stay as they are in each part (RFC 3986's, a subset of
  // what the URL standard leaves alone).
  const PATH = /^\/[A-Za-z0-9\-._~!$&'()*+,;=:@%/]*$/;
  const QUERY = /^\?[A-Za-z0-9\-._~!$&()*+,;=:@%/?]*$/;
  const FRAGMENT = /^#[A-Za-z0-9\-._~!$&'()*+,;=:@%/?]*$/;
  const DOTS = /(^|\/)(\.|%2e){1,2}(\/|$)/i;
  const SCHEME = /^[a-zA-Z][a-zA-Z0-9+.-]*:/;
  // "path?query#fragment" when already final, or null.
  const tail = (rest) => {
    let path = rest, search = '', hash = '';
    const h = path.indexOf('#');
    if (h >= 0) {
      hash = path.slice(h);
      path = path.slice(0, h);
      if (!FRAGMENT.test(hash)) return null;
    }
    const q = path.indexOf('?');
    if (q >= 0) {
      search = path.slice(q);
      path = path.slice(0, q);
      if (!QUERY.test(search)) return null;
    }
    if (path === '') path = '/';
    return PATH.test(path) && !DOTS.test(path) ? path + search + hash : null;
  };
  const absolute = (s) => {
    const m = ORIGIN.exec(s);
    if (!m || m[2].includes('xn--')) return null;
    const t = tail(s.slice(m[0].length));
    return t === null ? null : m[0] + t;
  };
  const resolve = (input, base) => {
    const b = absolute(base);
    if (b === null) return null;
    if (SCHEME.test(input)) return absolute(input);
    const origin = ORIGIN.exec(b)[0];
    if (input.startsWith('//')) return absolute(origin.slice(0, origin.indexOf(':') + 1) + input);
    let path = b.slice(origin.length), query = '';
    const h = path.indexOf('#');
    if (h >= 0) path = path.slice(0, h);
    const q = path.indexOf('?');
    if (q >= 0) {
      query = path.slice(q);
      path = path.slice(0, q);
    }
    const rest = input === '' ? path + query
      : input[0] === '#' ? path + query + input
      : input[0] === '?' ? path + input
      : input[0] === '/' ? input
      : path.slice(0, path.lastIndexOf('/') + 1) + input;
    const t = tail(rest);
    return t === null ? null : origin + t;
  };

  const HREF = Symbol('href'), REAL = Symbol('url');
  // The full URL, made the first time something needs more than reading.
  const real = (u) => u[REAL] || (u[REAL] = new Full(u[HREF]));
  const parts = (h) => {
    const protocol = h.startsWith('https:') ? 'https:' : 'http:';
    const at = protocol.length + 2;
    const pathAt = h.indexOf('/', at);
    const hashAt = h.indexOf('#');
    let queryAt = h.indexOf('?');
    if (hashAt >= 0 && queryAt > hashAt) queryAt = -1;
    const end = hashAt >= 0 ? hashAt : h.length;
    const search = queryAt >= 0 ? h.slice(queryAt, end) : '';
    const hash = hashAt >= 0 ? h.slice(hashAt) : '';
    return {
      protocol,
      host: h.slice(at, pathAt),
      pathname: h.slice(pathAt, queryAt >= 0 ? queryAt : end),
      search: search === '?' ? '' : search,
      hash: hash === '#' ? '' : hash,
    };
  };
  const proto = Object.create(Full.prototype);
  const read = {
    href: (h) => h,
    origin: (h) => { const p = parts(h); return p.protocol + '//' + p.host; },
    protocol: (h) => parts(h).protocol,
    username: () => '',
    password: () => '',
    host: (h) => parts(h).host,
    hostname: (h) => parts(h).host,
    port: () => '',
    pathname: (h) => parts(h).pathname,
    search: (h) => parts(h).search,
    hash: (h) => parts(h).hash,
  };
  for (const [name, get] of Object.entries(read)) {
    Object.defineProperty(proto, name, {
      get() { return this[REAL] ? this[REAL][name] : get(this[HREF]); },
      set(v) { real(this)[name] = v; },
      configurable: true,
      enumerable: true,
    });
  }
  Object.defineProperty(proto, 'searchParams', {
    get() { return real(this).searchParams; },
    configurable: true,
    enumerable: true,
  });
  proto.toString = function () { return this.href; };
  proto.toJSON = function () { return this.href; };

  function URL(input, base) {
    if (!new.target) throw new TypeError("Failed to construct 'URL': Please use the 'new' operator.");
    const s = String(input);
    const href = base === undefined ? absolute(s) : resolve(s, String(base));
    if (href === null) return new Full(input, base);
    const u = Object.create(proto);
    u[HREF] = href;
    return u;
  }
  URL.prototype = Full.prototype;
  Object.setPrototypeOf(URL, Full);
  globalThis.URL = URL;
})();
(() => {
  const TD = globalThis.TextDecoder;
  if (typeof TD !== 'function' || typeof escape !== 'function') return;
  const slow = TD.prototype.decode;
  const HELD = Symbol('held'), SLOW = Symbol('slow'), SEEN = Symbol('seen');
  const view = (input) => input === undefined ? new Uint8Array(0)
    : input instanceof Uint8Array ? input
    : ArrayBuffer.isView(input) ? new Uint8Array(input.buffer, input.byteOffset, input.byteLength)
    : new Uint8Array(input);
  TD.prototype.decode = function (input, options) {
    if (this.encoding !== 'utf-8' || this.fatal || this[SLOW]) return slow.call(this, input, options);
    let bytes = view(input);
    const held = this[HELD];
    if (held) {
      const joined = new Uint8Array(held.length + bytes.length);
      joined.set(held);
      joined.set(bytes, held.length);
      bytes = joined;
      this[HELD] = null;
    }
    const stream = !!(options && options.stream);
    // A character cut at the end of a streamed piece waits for the next one.
    let end = bytes.length;
    if (stream) {
      let i = end - 1;
      while (i >= 0 && end - i <= 3 && (bytes[i] & 0xc0) === 0x80) i--;
      if (i >= 0 && bytes[i] >= 0xc0) {
        const size = bytes[i] >= 0xf0 ? 4 : bytes[i] >= 0xe0 ? 3 : 2;
        if (end - i < size) end = i;
      }
    }
    let start = 0;
    if (!this[SEEN] && end > 0) {
      if (end < 3) {
        // Too short to know whether it starts with a BOM: the full decoder.
        this[SLOW] = true;
        return slow.call(this, bytes, options);
      }
      this[SEEN] = true;
      if (!this.ignoreBOM && bytes[0] === 0xef && bytes[1] === 0xbb && bytes[2] === 0xbf) start = 3;
    }
    let binary = '';
    for (let i = start; i < end; i += 8192) {
      binary += String.fromCharCode.apply(null, bytes.subarray(i, Math.min(i + 8192, end)));
    }
    let text;
    try {
      text = decodeURIComponent(escape(binary));
    } catch (_) {
      // Not valid UTF-8: the full decoder replaces what is broken.
      this[SLOW] = true;
      return slow.call(this, bytes.subarray(start), options);
    }
    if (end < bytes.length) this[HELD] = bytes.slice(end);
    if (!stream) this[SEEN] = false;
    return text;
  };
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

  _Engine? _js;
  Future<_Engine>? _ready;
  bool _disposed = false;

  Future<_Engine> _start() async {
    final watch = Stopwatch()..start();
    final dom = script.contains('DOMParser');
    final engine = await _Engine.start(
      origins: origins,
      busyLimit: busyLimit,
      transport: transport,
      init: [
        _browserBasics,
        '''
globalThis.location = new URL(${jsonEncode('${origins.first}/')});
globalThis.SOURCE_LANG = ${jsonEncode(lang)};
globalThis.__shoko = {ops: null};
globalThis.registerSource = (ops) => { globalThis.__shoko.ops = ops; };''',
        if (dom) await domSource(),
        script,
      ],
    );
    debugPrint(
      'shoko: ${origins.first} ($lang) started in the app engine in '
      '${watch.elapsedMilliseconds} ms${dom ? ', with the DOM' : ''}',
    );
    // Disposed while this one started: it goes too.
    if (_disposed) engine.dispose();
    return _js = engine;
  }

  @override
  Future<Object?> call(String op, List<Object?> args) async {
    // A screen or a download that still holds the old source.
    if (_disposed) throw ScriptError(t('the source was updated or removed'));
    final _Engine js;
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
    final before = js.challenges;
    final Object? raw;
    try {
      raw = await js.eval('''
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
      // Interrupted (a loop past the time limit), out of memory, a bug. An
      // engine that stopped starts again on the next call.
      if (js.stopped && identical(_js, js)) {
        _js = null;
        _ready = null;
      }
      throw ScriptError('$e');
    }
    // Through JSON, as from the browser: the same values reach the checks.
    final r = await _decode(raw as String) as Map<String, dynamic>;
    if (r['ok'] == true) return r['data'];
    throw ScriptError(
      '${r['error']}',
      blocked: r['blocked'] == true || js.challenges != before,
      missing: r['missing'] == true,
    );
  }

  /// A call ran past its time limit. The engine's own limit only counts time
  /// spent without waiting, so a loop that awaits (`for (;;) await 0;`) would
  /// spin a core for good: the engine is let go, and the next call starts a
  /// new one. Only this source's calls are lost; nothing else is held up.
  @override
  Future<bool> stuck() async {
    _restart();
    return false;
  }

  void _restart() {
    _js?.dispose();
    _js = null;
    _ready = null;
  }

  /// Lets go of the engine for good: a later call fails instead of starting
  /// another one that nobody would let go.
  void dispose() {
    _disposed = true;
    _restart();
  }
}

/// [raw] decoded; a long answer (a list of thousands of chapters) on another
/// isolate, since on a phone decoding it is a pause the screen feels.
Future<Object?> _decode(String raw) async => raw.length < 100000
    ? jsonDecode(raw)
    : await Isolate.run(() => jsonDecode(raw));

/// The JavaScript engine of one source, on an isolate of its own: a script
/// that takes a second to read a big page holds that isolate, not the screen.
/// Its requests come back here and go out through the [SiteTransport], with
/// the app's cookies and the check against the source's sites.
class _Engine {
  final SendPort _commands;
  final ReceivePort _port, _exits;
  final Isolate _isolate;
  final SiteTransport _transport;
  final _calls = <int, Completer<String>>{};
  final _aborts = <int, Completer<void>>{};
  var _next = 0;

  /// The isolate is gone (crashed, out of memory, let go): every call fails.
  bool stopped = false;

  /// How many answers were Cloudflare's challenge (`cf-mitigated: challenge`,
  /// the documented way to spot one). One during a call hands the source over
  /// to the internal browser. Counted per engine, so another source's
  /// challenge never moves this one.
  int challenges = 0;

  _Engine._(
    this._commands,
    this._port,
    this._exits,
    this._isolate,
    this._transport,
  );

  static Future<_Engine> start({
    required List<String> origins,
    required Duration busyLimit,
    required SiteTransport transport,
    required List<String> init,
  }) async {
    final port = ReceivePort(), exits = ReceivePort();
    final ready = Completer<SendPort>();
    _Engine? engine;
    port.listen((m) {
      final msg = m as List;
      if (msg[0] == 'ready') return ready.complete(msg[1] as SendPort);
      if (msg[0] == 'failed' && !ready.isCompleted) {
        return ready.completeError(msg[1] as String);
      }
      engine?._receive(msg);
    });
    exits.listen((m) {
      // The isolate ended; with an error, onError says why first.
      final why = m is List ? '${m.first}' : 'the engine stopped';
      if (!ready.isCompleted) ready.completeError(why);
      engine?._stop(why);
    });
    final Isolate isolate;
    try {
      isolate = await Isolate.spawn(
        _engineMain,
        [port.sendPort, origins, busyLimit.inMilliseconds, init],
        onExit: exits.sendPort,
        onError: exits.sendPort,
        debugName: 'shoko-js ${origins.first}',
      );
      final commands = await ready.future;
      return engine = _Engine._(commands, port, exits, isolate, transport);
    } on Object {
      port.close();
      exits.close();
      rethrow;
    }
  }

  /// Runs [code] (an expression that ends in a string) and gives its value.
  Future<String> eval(String code) {
    if (stopped) return Future.error('the engine stopped');
    final id = _next++;
    final done = _calls[id] = Completer<String>();
    _commands.send(['eval', id, code]);
    return done.future;
  }

  void _receive(List<Object?> msg) {
    final id = msg[1] as int;
    switch (msg[0]) {
      case 'result':
        _calls.remove(id)?.complete(msg[2] as String);
      case 'error':
        _calls.remove(id)?.completeError(msg[2] as String);
      case 'fetch':
        _fetch(id, msg[2] as String, Uri.parse(msg[3] as String), [
          for (final h in msg[4] as List) (h as List).cast<String>(),
        ], (msg[5] as TransferableTypedData?)?.materialize().asUint8List());
      case 'abort':
        _aborts.remove(id)?.complete();
    }
  }

  /// A request from the script: made here, its answer sent back whole.
  Future<void> _fetch(
    int id,
    String method,
    Uri url,
    List<List<String>> headers,
    Uint8List? body,
  ) async {
    final abort = _aborts[id] = Completer<void>();
    try {
      final r = await _transport._send(
        method,
        url,
        headers: headers,
        body: body,
        abort: abort.future,
      );
      if (r.headers['cf-mitigated'] == 'challenge') challenges++;
      final bytes =
          await readUpTo(r.stream, _maxAnswerBytes) ??
          (throw http.ClientException(
            t('the answer is larger than {mb} MB', {
              'mb': _maxAnswerBytes ~/ (1024 * 1024),
            }),
            url,
          ));
      if (stopped) return;
      _commands.send([
        'response',
        id,
        r.statusCode,
        r.reasonPhrase ?? '',
        [
          for (final e in r.headersSplitValues.entries)
            for (final v in e.value) [e.key, v],
        ],
        TransferableTypedData.fromList([bytes]),
      ]);
    } on Object catch (e) {
      if (!stopped) _commands.send(['failed', id, '$e']);
    } finally {
      _aborts.remove(id);
    }
  }

  void _stop(String why) {
    if (stopped) return;
    stopped = true;
    for (final c in _calls.values) {
      c.completeError(why);
    }
    _calls.clear();
    for (final a in _aborts.values) {
      a.complete();
    }
    _aborts.clear();
    _port.close();
    _exits.close();
  }

  void dispose() {
    if (stopped) return;
    _stop('the engine was let go');
    _isolate.kill(priority: Isolate.immediate);
  }
}

/// The engine's isolate: starts the runtime with the init scripts, then runs
/// what comes. Requests go to the app's isolate ([_Relay]).
void _engineMain(List<Object?> args) {
  final host = args[0] as SendPort;
  final origins = (args[1] as List).cast<String>();
  final relay = _Relay(host);
  final commands = ReceivePort();
  final JsRuntime js;
  try {
    js = JsRuntime(
      options: JsRuntimeOptions(
        memoryLimitBytes: 128 * 1024 * 1024,
        maxStackSizeBytes: 1024 * 1024,
        // A script stuck in a loop is interrupted instead of holding it.
        timeout: Duration(milliseconds: args[2] as int),
        fetch: JsFetchOptions(
          transport: relay,
          baseUrl: Uri.parse('${origins.first}/'),
          allowRequest: (url) => origins.contains(url.origin),
        ),
      ),
    );
    for (final code in (args[3] as List).cast<String>()) {
      js.execInitScript(code);
    }
  } on Object catch (e) {
    host.send(['failed', '$e']);
    commands.close();
    return;
  }
  host.send(['ready', commands.sendPort]);
  commands.listen((m) async {
    final msg = m as List;
    if (msg[0] != 'eval') return relay.answer(msg);
    final id = msg[1] as int;
    try {
      host.send(['result', id, await js.evalAsync(msg[2] as String) as String]);
    } on Object catch (e) {
      host.send(['error', id, '$e']);
    }
  });
}

/// The engine's network, inside its isolate: each request is made by the
/// app's isolate, which answers with the whole response.
class _Relay implements JsStreamingFetchTransport {
  final SendPort host;
  final _waiting = <int, Completer<List<Object?>>>{};
  var _next = 0;
  _Relay(this.host);

  void answer(List<Object?> msg) =>
      _waiting.remove(msg[1] as int)?.complete(msg);

  @override
  Future<JsFetchResponse> send(
    JsFetchRequest request,
    JsFetchCancellation cancellation,
  ) async {
    cancellation.throwIfCancelled();
    final body =
        request.body ??
        (request.bodyStream == null
            ? null
            : Uint8List.fromList(
                await request.bodyStream!.expand((b) => b).toList(),
              ));
    final id = _next++;
    final done = _waiting[id] = Completer<List<Object?>>();
    final stop = cancellation.onCancel((reason) {
      host.send(['abort', id]);
      if (_waiting.remove(id) != null) done.completeError(reason);
    });
    host.send([
      'fetch',
      id,
      request.method,
      '${request.url}',
      request.headers,
      body == null ? null : TransferableTypedData.fromList([body]),
    ]);
    try {
      final r = await done.future;
      // A failed request reaches the script as a TypeError, as in a browser.
      if (r[0] == 'failed') throw Exception(r[2]);
      return JsFetchResponse(
        status: r[2] as int,
        statusText: r[3] as String,
        headers: [for (final h in r[4] as List) (h as List).cast<String>()],
        body: Stream.value(
          (r[5] as TransferableTypedData).materialize().asUint8List(),
        ),
      );
    } finally {
      stop();
    }
  }

  @override
  void close() {}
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

  /// Lets go of the engine and the page (no source uses this runner any more).
  void dispose() {
    final d = direct, b = _browser;
    if (d is DirectScriptRunner) d.dispose();
    if (b is WebScriptRunner) b.dispose();
    _browser = null;
    // A late call goes to the engine, which says the source is gone, instead
    // of opening a new page.
    _inBrowser = false;
  }
}
