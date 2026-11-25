import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'l10n.dart';
import 'main.dart' show db;
import 'session.dart';

/// Opens the verification of the site at [origin] and returns true if the
/// user completed it. Without a site (a source that is gone) there is nothing
/// to verify.
Future<bool> verifySite(BuildContext context, {String? origin}) async =>
    origin != null &&
    await Navigator.push(
          context,
          MaterialPageRoute<bool>(builder: (_) => VerifyPage(origin: origin)),
        ) ==
        true;

/// The site opens in a visible WebView for the user to solve the challenge.
/// Cookies stay in the device's WebView, the same one the sources run in.
class VerifyPage extends StatefulWidget {
  final String origin;
  const VerifyPage({super.key, required this.origin});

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
    await web.loadRequest(Uri.parse(widget.origin));
    if (mounted) setState(() => _web = web);
  }

  @override
  Widget build(BuildContext context) {
    final web = _web;
    return Scaffold(
      appBar: AppBar(
        title: Text(t('Site verification')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(t('Done')),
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
                    t(
                      'The site asked for a browser verification. Wait for the page to load, solve the challenge if one shows up, and tap Done.',
                    ),
                  ),
                ),
                Expanded(child: WebViewWidget(controller: web)),
              ],
            ),
    );
  }
}

/// Opens [url] in the in-app browser: the original page of the novel or
/// chapter, with the same cookies as the sources. Useful for checking when a
/// source fails and for seeing what the site actually shows.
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
          Uri.tryParse(widget.url)?.host ?? t('Browser'),
          style: const TextStyle(fontSize: 16),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: t('Reload'),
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
