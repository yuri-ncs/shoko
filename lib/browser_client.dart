import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:webview_flutter/webview_flutter.dart';

import 'freewebnovel.dart' show baseUrl;

/// Cliente HTTP que faz cada requisição com `fetch()` dentro de um WebView
/// invisível aberto no próprio site. Quem fala com o site é um navegador de
/// verdade, com os cookies dele (os mesmos da tela de verificação).
class BrowserClient extends http.BaseClient {
  /// Vazio = User-Agent padrão do WebView do aparelho.
  final String customUserAgent;
  BrowserClient(this.customUserAgent);

  WebViewController? _web;
  Future<void>? _ready;
  int _seq = 0;
  final _pending = <int, Completer<Map<String, dynamic>>>{};

  Future<void> _init() async {
    final web = WebViewController();
    await web.setJavaScriptMode(JavaScriptMode.unrestricted);
    if (customUserAgent.isNotEmpty) await web.setUserAgent(customUserAgent);
    await web.addJavaScriptChannel('Shoko', onMessageReceived: (m) {
      final data = jsonDecode(m.message) as Map<String, dynamic>;
      _pending.remove(data['id'])?.complete(data);
    });
    final loaded = Completer<void>();
    await web.setNavigationDelegate(NavigationDelegate(onPageFinished: (_) {
      if (!loaded.isCompleted) loaded.complete();
    }));
    // Página leve do mesmo domínio, só para o fetch() ser de mesma origem.
    await web.loadRequest(Uri.parse('$baseUrl/robots.txt'));
    await loaded.future.timeout(const Duration(seconds: 30));
    _web = web;
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    try {
      await (_ready ??= _init());
    } on Object catch (e) {
      _ready = null; // tenta abrir o WebView de novo na próxima requisição
      throw http.ClientException('navegador interno não abriu: $e', request.url);
    }
    final id = _seq++;
    final reply = Completer<Map<String, dynamic>>();
    _pending[id] = reply;
    // O navegador não deixa (nem precisa) definir estes dois cabeçalhos.
    final headers = {...request.headers}..removeWhere(
        (k, _) => const {'user-agent', 'cookie'}.contains(k.toLowerCase()));
    final options = jsonEncode({
      'method': request.method,
      'headers': headers,
      'credentials': 'include',
      if (request is http.Request && request.method != 'GET') 'body': request.body,
    });
    await _web!.runJavaScript('''
fetch(${jsonEncode(request.url.toString())}, $options)
  .then(async (r) => {
    // Corpo em base64: serve para HTML, JSON e imagens (capas).
    const bytes = new Uint8Array(await r.arrayBuffer());
    let s = '';
    for (let i = 0; i < bytes.length; i += 32768) s += String.fromCharCode.apply(null, bytes.subarray(i, i + 32768));
    Shoko.postMessage(JSON.stringify({id: $id, status: r.status, body: btoa(s)}));
  })
  .catch((e) => Shoko.postMessage(JSON.stringify({id: $id, error: String(e)})));''');
    final data = await reply.future.timeout(const Duration(seconds: 30), onTimeout: () {
      _pending.remove(id);
      throw http.ClientException('navegador interno não respondeu', request.url);
    });
    if (data['error'] != null) throw http.ClientException('${data['error']}', request.url);
    return http.StreamedResponse(
      Stream.value(base64Decode(data['body'] as String)),
      data['status'] as int,
      request: request,
    );
  }
}
