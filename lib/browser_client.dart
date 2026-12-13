import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:webview_flutter/webview_flutter.dart';

import 'l10n.dart';

/// Default User-Agent of the device's WebView: what goes to the site when the
/// owner hasn't chosen another. Empty if the WebView doesn't respond.
///
/// Asked once (each time builds a WebView); an empty answer is asked again.
Future<String> deviceUserAgent() async {
  final ua = await (_deviceUa ??= _askUserAgent());
  if (ua.isEmpty) _deviceUa = null;
  return ua;
}

Future<String>? _deviceUa;

Future<String> _askUserAgent() async {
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
/// to answer the app. It's what script sources run on.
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
        // shortcut: only the page's own navigations are held to the origins;
        // its fetch, pictures and beacons reach any host (a script in browser
        // mode could send what it is asked, the searches, elsewhere). Holding
        // those needs the native side to intercept every request
        // (shouldInterceptRequest); do it if scripts from strangers get common.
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
          // Not on the blank page a closed one is left on.
          if (setup.isNotEmpty && identical(web, _web)) {
            web!.runJavaScript(setup).ignore();
          }
          if (!loaded.isCompleted) loaded.complete();
        },
      ),
    );
    await web.loadRequest(url);
    await loaded.future.timeout(const Duration(seconds: 30));
  }

  /// Reloads the page before the next call.
  void reset() => _ready = null;

  /// Closes the page: a blank one ends the site's scripts and timers, the
  /// WebView goes with its last reference, and calls still waiting fail.
  void dispose() {
    final web = _web;
    _web = null;
    _ready = null;
    web?.loadHtmlString('<html></html>').ignore();
    for (final reply in _pending.values) {
      reply.future.ignore(); // its call may not be listening yet
      reply.completeError(StateError('the page was closed'));
    }
    _pending.clear();
  }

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
