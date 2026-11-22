import 'package:material_ui/material_ui.dart';

import 'checker.dart' show requestNotificationPermission;
import 'freewebnovel.dart';
import 'library_page.dart' show cover, loadCover;
import 'main.dart' show db;
import 'models.dart';
import 'theme.dart';
import 'verify_page.dart';

class AddPage extends StatefulWidget {
  /// Quando embutida numa aba: chamado ao adicionar, em vez de fechar a tela.
  final VoidCallback? onAdded;
  const AddPage({super.key, this.onAdded});

  @override
  State<AddPage> createState() => _AddPageState();
}

class _AddPageState extends State<AddPage> {
  final _text = TextEditingController();
  bool _busy = false;
  List<SearchResult>? _results;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  /// Roda [action] com indicador de progresso; em falha, oferece repetir.
  Future<void> _run(Future<void> Function() action, {bool retried = false}) async {
    setState(() => _busy = true);
    try {
      await action();
    } on Exception catch (e) {
      if (e is! FetchException && e is! ParseException) rethrow;
      if (!mounted) return;
      if (e is FetchException && e.blocked && !retried && await verifySite(context)) {
        return _run(action, retried: true);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: const Text('Não deu para carregar.'),
        action: SnackBarAction(label: 'Tentar de novo', onPressed: () => _run(action)),
      ));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _submit() {
    final input = _text.text.trim();
    if (input.isEmpty || _busy) return;
    final slug = slugFromInput(input);
    if (slug != null) {
      _add(slug);
    } else {
      _run(() async {
        final results = await search(input);
        if (mounted) setState(() => _results = results);
      });
    }
  }

  void _add(String slug) => _run(() async {
        final info = await fetchNovel(slug);
        final chapters = await fetchAllChapters(slug);
        final id = await db.addNovel(info, chapters, DateTime.now());
        final image = await loadCover(info.coverUrl);
        if (image != null) await db.saveCover(id, image);
        await requestNotificationPermission();
        if (!mounted) return;
        final onAdded = widget.onAdded;
        if (onAdded == null) {
          Navigator.pop(context, true);
        } else {
          _text.clear();
          setState(() => _results = null);
          onAdded();
        }
      });

  @override
  Widget build(BuildContext context) {
    final results = _results;
    return Scaffold(
      appBar: widget.onAdded == null ? AppBar(title: const Text('Adicionar novel')) : null,
      body: SafeArea(
       child: Column(
        children: [
          if (widget.onAdded != null) const ScreenTitle('Explorar'),
          Padding(
            padding: const EdgeInsets.all(16),
            child: TextField(
              controller: _text,
              enabled: !_busy,
              autofocus: widget.onAdded == null,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                labelText: 'Nome ou link da novel',
                suffixIcon: IconButton(icon: const Icon(Icons.search), tooltip: 'Buscar', onPressed: _submit),
              ),
            ),
          ),
          if (_busy) const LinearProgressIndicator(),
          if (results != null && results.isEmpty && !_busy)
            const Padding(padding: EdgeInsets.all(32), child: Text('Nada encontrado')),
          if (results != null)
            Expanded(
              child: ListView(
                children: [
                  for (final r in results)
                    ListTile(
                      leading: cover(r.coverUrl),
                      title: Text(r.title),
                      enabled: !_busy,
                      onTap: () => _add(r.slug),
                    ),
                ],
              ),
            ),
        ],
       ),
      ),
    );
  }
}
