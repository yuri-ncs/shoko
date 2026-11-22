import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'checker.dart' show downloadChapters;
import 'db.dart';
import 'library_page.dart' show cover;
import 'main.dart' show db;
import 'shell.dart' show libraryChanged;
import 'theme.dart';
import 'translator.dart' show autoTranslator;

/// Aba Downloads. Por enquanto: o que já está guardado por obra e um botão
/// para baixar os próximos capítulos; a fila pausável da tela 09 vem depois.
class DownloadsPage extends StatefulWidget {
  const DownloadsPage({super.key});

  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<DownloadsPage> {
  List<NovelRow> _novels = const [];
  final _busy = <int>{};

  @override
  void initState() {
    super.initState();
    _load();
    libraryChanged.addListener(_load);
  }

  @override
  void dispose() {
    libraryChanged.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final novels = await db.novels();
    if (mounted) setState(() => _novels = novels);
  }

  Future<void> _download(NovelRow n) async {
    setState(() => _busy.add(n.id));
    final count =
        await downloadChapters(db, n.id, afterOrd: n.pointerOrd, translate: await autoTranslator(db));
    await _load();
    if (!mounted) return;
    setState(() => _busy.remove(n.id));
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(count == 0 ? 'Nenhum capítulo baixado' : '$count capítulo(s) prontos para ler sem internet')));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      bottom: false,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 130),
        children: [
          const ScreenTitle('Downloads'),
          const SizedBox(height: 14),
          if (_novels.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 8),
              child: Text('Os capítulos baixados das suas obras aparecem aqui.',
                  style: TextStyle(fontSize: 13.5, color: scheme.onSurfaceVariant)),
            ),
          for (final n in _novels)
            ListTile(
              contentPadding: const EdgeInsets.only(left: 22, right: 12),
              leading: cover(n.coverUrl, n.cover),
              title: Text(n.title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
              subtitle: Text('${n.downloaded} de ${n.total} capítulos baixados',
                  style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
              trailing: _busy.contains(n.id)
                  ? const Padding(
                      padding: EdgeInsets.all(12),
                      child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)))
                  : IconButton(
                      icon: const Icon(Symbols.download_rounded),
                      tooltip: 'Baixar os próximos 20 capítulos',
                      onPressed: () => _download(n)),
            ),
        ],
      ),
    );
  }
}
