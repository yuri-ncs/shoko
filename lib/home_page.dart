import 'package:material_ui/material_ui.dart';

import 'db.dart';
import 'library_page.dart' show cover;
import 'main.dart' show db;
import 'reader_page.dart';
import 'shell.dart' show libraryChanged;
import 'theme.dart';

/// Aba Início. Por enquanto só "Continuar lendo"; o restante da tela 02 do
/// design (destaques, novidades, sino) entra numa próxima leva.
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  List<NovelRow> _reading = const [];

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
    if (mounted) setState(() => _reading = novels.where((n) => n.pointerOrd > 0).toList());
  }

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return SafeArea(
      bottom: false,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 130),
        children: [
          const ScreenTitle('Início'),
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 26, 22, 8),
            child: Text('Continuar lendo', style: sectionTitle()),
          ),
          if (_reading.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 8),
              child: Text('O que você começar a ler aparece aqui.',
                  style: TextStyle(fontSize: 13.5, color: muted)),
            ),
          for (final n in _reading)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 22),
              leading: cover(n.coverUrl, n.cover),
              title: Text(n.title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
              subtitle: Text('NOVEL · CAP. ${n.pointerOrd}',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1.3, color: muted)),
              onTap: () async {
                await Navigator.push(context,
                    MaterialPageRoute<void>(builder: (_) => ReaderPage(novelId: n.id, ord: n.pointerOrd)));
                libraryChanged.value++;
              },
            ),
        ],
      ),
    );
  }
}
