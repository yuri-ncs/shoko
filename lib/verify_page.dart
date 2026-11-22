import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'freewebnovel.dart';
import 'main.dart' show db;
import 'session.dart';

/// Abre a verificação e devolve true se o dono a concluiu.
/// [origin] é o site a verificar; sem ele, o da fonte de fábrica.
Future<bool> verifySite(BuildContext context, {String? origin}) async =>
    await Navigator.push(
      context,
      MaterialPageRoute<bool>(builder: (_) => VerifyPage(origin: origin)),
    ) ==
    true;

/// O site abre num WebView visível para o dono resolver o desafio. Os cookies
/// ficam no WebView do aparelho, o mesmo que o BrowserClient usa.
class VerifyPage extends StatefulWidget {
  final String? origin;
  const VerifyPage({super.key, this.origin});

  @override
  State<VerifyPage> createState() => _VerifyPageState();
}

class _VerifyPageState extends State<VerifyPage> {
  WebViewController? _web;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    final customUa = await customUserAgent(db);
    final web = WebViewController();
    await web.setJavaScriptMode(JavaScriptMode.unrestricted);
    if (customUa.isNotEmpty) await web.setUserAgent(customUa);
    await web.loadRequest(Uri.parse(widget.origin ?? baseUrl));
    if (mounted) setState(() => _web = web);
  }

  @override
  Widget build(BuildContext context) {
    final web = _web;
    return Scaffold(
      appBar: AppBar(
        title: Text('Verificação do site'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text('Concluir'),
          ),
        ],
      ),
      body: web == null
          ? Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Padding(
                  padding: EdgeInsets.all(12),
                  child: Text(
                    'O site pediu uma verificação de navegador. Aguarde a página carregar, '
                    'resolva o desafio se aparecer, e toque em Concluir.',
                  ),
                ),
                Expanded(child: WebViewWidget(controller: web)),
              ],
            ),
    );
  }
}

/// Abre [url] no navegador de dentro do app: a página original da obra ou do
/// capítulo, com os mesmos cookies das fontes. Serve para conferir quando uma
/// fonte falha e para ver o que o site mostra de verdade.
Future<void> openInBrowser(BuildContext context, String url) => Navigator.push(
  context,
  MaterialPageRoute<void>(builder: (_) => _BrowserPage(url)),
);

class _BrowserPage extends StatefulWidget {
  final String url;
  const _BrowserPage(this.url);

  @override
  State<_BrowserPage> createState() => _BrowserState();
}

class _BrowserState extends State<_BrowserPage> {
  WebViewController? _web;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    final customUa = await customUserAgent(db);
    final web = WebViewController();
    await web.setJavaScriptMode(JavaScriptMode.unrestricted);
    if (customUa.isNotEmpty) await web.setUserAgent(customUa);
    await web.loadRequest(Uri.parse(widget.url));
    if (mounted) setState(() => _web = web);
  }

  @override
  Widget build(BuildContext context) {
    final web = _web;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          Uri.tryParse(widget.url)?.host ?? 'Navegador',
          style: const TextStyle(fontSize: 16),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Recarregar',
            onPressed: () => web?.reload(),
          ),
        ],
      ),
      body: web == null
          ? const Center(child: CircularProgressIndicator())
          : WebViewWidget(controller: web),
    );
  }
}
