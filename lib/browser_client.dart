import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:webview_flutter/webview_flutter.dart';

import 'freewebnovel.dart' show baseUrl;
import 'l10n.dart';

/// Default User-Agent of the device's WebView: what goes to the site when the
/// owner hasn't chosen another. Empty if the WebView doesn't respond.
Future<String> deviceUserAgent() async {
  try {
    return await WebViewController().getUserAgent() ?? '';
  } on Object {
    return '';
  }
}

/// The origin of [url], or null if it has none (`about:`, `data:`, garbage).
String? _originOf(String url) {
  try {
    return Uri.parse(url).origin;
  } on Object {
    return null;
  }
}

/// Invisible page opened on a site, with a channel for the JavaScript there
/// to answer the app. It's the basis of [BrowserClient] and of script sources.
class HiddenPage {
  final Uri url;

  /// Empty = default User-Agent of the device's WebView.
  final String userAgent;

  /// If given, the page only navigates within these origins.
  final List<String>? origins;

  /// JavaScript run once on every page load.
  final String setup;
  HiddenPage(this.url, this.userAgent, {this.origins, this.setup = ''});

  WebViewController? _web;
  Future<void>? _ready;
  int _seq = 0;
  final _pending = <int, Completer<Map<String, dynamic>>>{};

  /// Opens (or reopens, in the same WebView) the page. Fails if it doesn't
  /// actually load.
  Future<void> _init() async {
    var web = _web;
    if (web == null) {
      web = WebViewController();
      await web.setJavaScriptMode(JavaScriptMode.unrestricted);
      if (userAgent.isNotEmpty) await web.setUserAgent(userAgent);
      await web.addJavaScriptChannel(
        'Shoko',
        onMessageReceived: (m) {
          // The page can send anything through the channel; only a reply in
          // the agreed format counts.
          try {
            final data = jsonDecode(m.message) as Map<String, dynamic>;
            _pending.remove(data['id'])?.complete(data);
          } on Object {
            // someone else's message: ignore
          }
        },
      );
      _web = web;
    }
    final loaded = Completer<void>();
    await web.setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest: (r) =>
            origins == null || origins!.contains(_originOf(r.url))
            ? NavigationDecision.navigate
            : NavigationDecision.prevent,
        // With no network Android shows an error page and also calls
        // onPageFinished; the error arrives first and marks the load as failed.
        onWebResourceError: (e) {
          if (e.isForMainFrame != false && !loaded.isCompleted) {
            loaded.completeError(e.description);
          }
        },
        // On every load (including a reload done by the site or by the
        // Cloudflare check) the setup runs again, before any call: the
        // WebView executes in the order it receives.
        onPageFinished: (_) {
          if (setup.isNotEmpty) web!.runJavaScript(setup).ignore();
          if (!loaded.isCompleted) loaded.complete();
        },
      ),
    );
    await web.loadRequest(url);
    await loaded.future.timeout(const Duration(seconds: 30));
  }

  /// Reloads the page before the next call.
  void reset() => _ready = null;

  /// Runs [js] (which receives the call number) and waits for the page to send
  /// `Shoko.postMessage(JSON.stringify({id, ...}))` with that number.
  Future<Map<String, dynamic>> eval(
    String Function(int id) js, {
    Duration? timeout,
  }) async {
    try {
      await (_ready ??= _init());
    } on Object catch (e) {
      reset();
      throw http.ClientException(
        t('internal browser did not open: {e}', {'e': e}),
        url,
      );
    }
    final id = _seq++;
    final reply = Completer<Map<String, dynamic>>();
    _pending[id] = reply;
    // The timeout also covers delivering the command: with the page stuck in
    // a loop, the WebView doesn't even get to accept it.
    Future<Map<String, dynamic>> run() async {
      await _web!.runJavaScript(js(id));
      return reply.future;
    }

    try {
      return await (timeout == null ? run() : run().timeout(timeout));
    } on Object catch (e) {
      _pending.remove(id);
      reset();
      throw http.ClientException(
        t('internal browser did not answer: {e}', {'e': e}),
        url,
      );
    }
  }
}

/// JavaScript that fetches [url] and replies `{id, status, body}` with the
/// body in base64 (works for HTML, JSON and images), or `{id, error}`.
String fetchJs(int id, String url, [String options = '{}']) =>
    '''
fetch(${jsonEncode(url)}, $options)
  .then(async (r) => {
    const bytes = new Uint8Array(await r.arrayBuffer());
    let s = '';
    for (let i = 0; i < bytes.length; i += 32768) s += String.fromCharCode.apply(null, bytes.subarray(i, i + 32768));
    Shoko.postMessage(JSON.stringify({id: $id, status: r.status, body: btoa(s)}));
  })
  .catch((e) => Shoko.postMessage(JSON.stringify({id: $id, error: String(e)})));''';

/// HTTP client that makes each request with `fetch()` inside an invisible
/// WebView opened on the site itself. What talks to the site is a real
/// browser, with its cookies (the same ones as the verification screen).
class BrowserClient extends http.BaseClient {
  /// Empty = default User-Agent of the device's WebView.
  final String customUserAgent;
  BrowserClient(this.customUserAgent)
    : _page = HiddenPage(Uri.parse('$baseUrl/robots.txt'), customUserAgent);

  final HiddenPage _page;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    // The browser doesn't allow (or need) setting these two headers.
    final headers = {...request.headers}
      ..removeWhere(
        (k, _) => const {'user-agent', 'cookie'}.contains(k.toLowerCase()),
      );
    final options = jsonEncode({
      'method': request.method,
      'headers': headers,
      'credentials': 'include',
      if (request is http.Request && request.method != 'GET')
        'body': request.body,
    });
    final Map<String, dynamic> data;
    try {
      data = await _page.eval(
        (id) => fetchJs(id, request.url.toString(), options),
        timeout: const Duration(seconds: 30),
      );
    } on http.ClientException catch (e) {
      throw http.ClientException(e.message, request.url);
    }
    if (data['error'] != null) {
      // Network failure or wrong origin page (e.g. app opened without
      // internet): reload before the next request.
      _page.reset();
      throw http.ClientException('${data['error']}', request.url);
    }
    return http.StreamedResponse(
      Stream.value(base64Decode(data['body'] as String)),
      data['status'] as int,
      request: request,
    );
  }
}

/// What the app says it is when it talks to the site directly. The site
/// refuses a connection that claims to be a browser without being one (the
/// User-Agent says Chrome, the connection isn't Chrome's); an honest name goes
/// through.
const directUserAgent = 'Shoko/1.0';

/// The client the app uses with the site: a plain connection first, and the
/// hidden browser ([BrowserClient]) only when the site refuses it or answers
/// with a verification page. The browser costs more (a WebView to open, every
/// body carried over as text) and doesn't always start in the background task.
class SiteClient extends http.BaseClient {
  final http.Client direct, browser;

  /// After a refusal the plain connection isn't tried again for this long.
  final Duration coolOff;
  SiteClient({
    required this.direct,
    required this.browser,
    this.coolOff = const Duration(minutes: 10),
  });

  /// The client of the app itself; [customUserAgent] is for the browser.
  factory SiteClient.forApp(String customUserAgent) => SiteClient(
    direct: http.Client(),
    browser: BrowserClient(customUserAgent),
  );

  DateTime _refusedAt = DateTime(0);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (DateTime.now().difference(_refusedAt) >= coolOff) {
      final plain = http.Request(request.method, request.url)
        ..headers.addAll(request.headers)
        ..headers['User-Agent'] = directUserAgent;
      if (request is http.Request && request.method != 'GET') {
        plain.bodyBytes = request.bodyBytes;
      }
      try {
        final got = await http.Response.fromStream(await direct.send(plain));
        // 403/503 or Cloudflare's page: the site wants a browser. The same
        // signs fetchHtml looks for, so what gets there is a real answer.
        final refused =
            got.statusCode == 403 ||
            got.statusCode == 503 ||
            got.body.contains('<title>Just a moment') ||
            got.body.contains('cf-challenge');
        if (!refused) {
          return http.StreamedResponse(
            Stream.value(got.bodyBytes),
            got.statusCode,
            headers: got.headers,
            request: request,
          );
        }
      } on Exception {
        // No answer this way (network, TLS): the browser gets its try, and
        // its error is the one reported.
      }
      _refusedAt = DateTime.now();
    }
    return browser.send(request);
  }

  @override
  void close() {
    direct.close();
    browser.close();
  }
}
