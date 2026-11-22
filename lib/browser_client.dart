import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:webview_flutter/webview_flutter.dart';

import 'freewebnovel.dart' show baseUrl;

/// User-Agent padrão do WebView do aparelho: o que vai ao site quando o dono
/// não escolheu outro. Vazio se o WebView não responder.
Future<String> deviceUserAgent() async {
  try {
    return await WebViewController().getUserAgent() ?? '';
  } on Object {
    return '';
  }
}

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

  /// Abre (ou reabre, no mesmo WebView) uma página leve do site, para o
  /// fetch() ser de mesma origem. Falha se a página não carregar de verdade.
  Future<void> _init() async {
    var web = _web;
    if (web == null) {
      web = WebViewController();
      await web.setJavaScriptMode(JavaScriptMode.unrestricted);
      if (customUserAgent.isNotEmpty) await web.setUserAgent(customUserAgent);
      await web.addJavaScriptChannel(
        'Shoko',
        onMessageReceived: (m) {
          final data = jsonDecode(m.message) as Map<String, dynamic>;
          _pending.remove(data['id'])?.complete(data);
        },
      );
      _web = web;
    }
    final loaded = Completer<void>();
    await web.setNavigationDelegate(
      NavigationDelegate(
        // Sem rede o Android mostra uma página de erro e também chama
        // onPageFinished; o erro chega antes e marca a carga como falha.
        onWebResourceError: (e) {
          if (e.isForMainFrame != false && !loaded.isCompleted) {
            loaded.completeError(e.description);
          }
        },
        onPageFinished: (_) {
          if (!loaded.isCompleted) loaded.complete();
        },
      ),
    );
    await web.loadRequest(Uri.parse('$baseUrl/robots.txt'));
    await loaded.future.timeout(const Duration(seconds: 30));
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    try {
      await (_ready ??= _init());
    } on Object catch (e) {
      _ready = null; // recarrega a página na próxima requisição
      throw http.ClientException(
        'navegador interno não abriu: $e',
        request.url,
      );
    }
    final id = _seq++;
    final reply = Completer<Map<String, dynamic>>();
    _pending[id] = reply;
    // O navegador não deixa (nem precisa) definir estes dois cabeçalhos.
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
      await _web!.runJavaScript(
        '''
fetch(${jsonEncode(request.url.toString())}, $options)
  .then(async (r) => {
    // Corpo em base64: serve para HTML, JSON e imagens (capas).
    const bytes = new Uint8Array(await r.arrayBuffer());
    let s = '';
    for (let i = 0; i < bytes.length; i += 32768) s += String.fromCharCode.apply(null, bytes.subarray(i, i + 32768));
    Shoko.postMessage(JSON.stringify({id: $id, status: r.status, body: btoa(s)}));
  })
  .catch((e) => Shoko.postMessage(JSON.stringify({id: $id, error: String(e)})));''',
      );
      data = await reply.future.timeout(const Duration(seconds: 30));
    } on Object catch (e) {
      _pending.remove(id);
      _ready = null;
      throw http.ClientException(
        'navegador interno não respondeu: $e',
        request.url,
      );
    }
    if (data['error'] != null) {
      // Falha de rede ou página de origem errada (ex.: app aberto sem
      // internet): recarrega antes da próxima requisição.
      _ready = null;
      throw http.ClientException('${data['error']}', request.url);
    }
    return http.StreamedResponse(
      Stream.value(base64Decode(data['body'] as String)),
      data['status'] as int,
      request: request,
    );
  }
}
