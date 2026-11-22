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

/// A origem de [url], ou null se não tiver (`about:`, `data:`, lixo).
String? _originOf(String url) {
  try {
    return Uri.parse(url).origin;
  } on Object {
    return null;
  }
}

/// Página invisível aberta num site, com um canal para o JavaScript de lá
/// responder ao app. É a base do [BrowserClient] e das fontes de script.
class HiddenPage {
  final Uri url;

  /// Vazio = User-Agent padrão do WebView do aparelho.
  final String userAgent;

  /// Se dado, a página só navega dentro destas origens.
  final List<String>? origins;

  /// JavaScript rodado uma vez a cada carga da página.
  final String setup;
  HiddenPage(this.url, this.userAgent, {this.origins, this.setup = ''});

  WebViewController? _web;
  Future<void>? _ready;
  int _seq = 0;
  final _pending = <int, Completer<Map<String, dynamic>>>{};

  /// Abre (ou reabre, no mesmo WebView) a página. Falha se ela não carregar
  /// de verdade.
  Future<void> _init() async {
    var web = _web;
    if (web == null) {
      web = WebViewController();
      await web.setJavaScriptMode(JavaScriptMode.unrestricted);
      if (userAgent.isNotEmpty) await web.setUserAgent(userAgent);
      await web.addJavaScriptChannel(
        'Shoko',
        onMessageReceived: (m) {
          // A página pode mandar qualquer coisa pelo canal; só vale resposta
          // no formato combinado.
          try {
            final data = jsonDecode(m.message) as Map<String, dynamic>;
            _pending.remove(data['id'])?.complete(data);
          } on Object {
            // mensagem alheia: ignora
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
        // Sem rede o Android mostra uma página de erro e também chama
        // onPageFinished; o erro chega antes e marca a carga como falha.
        onWebResourceError: (e) {
          if (e.isForMainFrame != false && !loaded.isCompleted) {
            loaded.completeError(e.description);
          }
        },
        // A cada carga (inclusive um recarregamento feito pelo site ou pela
        // verificação do Cloudflare) o preparo roda de novo, antes de
        // qualquer chamada: o WebView executa na ordem em que recebe.
        onPageFinished: (_) {
          if (setup.isNotEmpty) web!.runJavaScript(setup).ignore();
          if (!loaded.isCompleted) loaded.complete();
        },
      ),
    );
    await web.loadRequest(url);
    await loaded.future.timeout(const Duration(seconds: 30));
  }

  /// Recarrega a página antes da próxima chamada.
  void reset() => _ready = null;

  /// Roda [js] (que recebe o número da chamada) e espera a página mandar
  /// `Shoko.postMessage(JSON.stringify({id, ...}))` com esse número.
  Future<Map<String, dynamic>> eval(
    String Function(int id) js, {
    Duration? timeout,
  }) async {
    try {
      await (_ready ??= _init());
    } on Object catch (e) {
      reset();
      throw http.ClientException('navegador interno não abriu: $e', url);
    }
    final id = _seq++;
    final reply = Completer<Map<String, dynamic>>();
    _pending[id] = reply;
    // O prazo cobre também a entrega do comando: com a página presa num
    // laço, o WebView nem chega a aceitá-lo.
    Future<Map<String, dynamic>> run() async {
      await _web!.runJavaScript(js(id));
      return reply.future;
    }

    try {
      return await (timeout == null ? run() : run().timeout(timeout));
    } on Object catch (e) {
      _pending.remove(id);
      reset();
      throw http.ClientException('navegador interno não respondeu: $e', url);
    }
  }
}

/// JavaScript que busca [url] e responde `{id, status, body}` com o corpo em
/// base64 (serve para HTML, JSON e imagens), ou `{id, error}`.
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

/// Cliente HTTP que faz cada requisição com `fetch()` dentro de um WebView
/// invisível aberto no próprio site. Quem fala com o site é um navegador de
/// verdade, com os cookies dele (os mesmos da tela de verificação).
class BrowserClient extends http.BaseClient {
  /// Vazio = User-Agent padrão do WebView do aparelho.
  final String customUserAgent;
  BrowserClient(this.customUserAgent)
    : _page = HiddenPage(Uri.parse('$baseUrl/robots.txt'), customUserAgent);

  final HiddenPage _page;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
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
      data = await _page.eval(
        (id) => fetchJs(id, request.url.toString(), options),
        timeout: const Duration(seconds: 30),
      );
    } on http.ClientException catch (e) {
      throw http.ClientException(e.message, request.url);
    }
    if (data['error'] != null) {
      // Falha de rede ou página de origem errada (ex.: app aberto sem
      // internet): recarrega antes da próxima requisição.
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
