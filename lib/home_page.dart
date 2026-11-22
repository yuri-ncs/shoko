import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'db.dart';
import 'library_page.dart' show coverImage;
import 'main.dart' show db;
import 'novel_page.dart';
import 'reader_page.dart';
import 'shell.dart' show libraryChanged, shellTab;
import 'theme.dart';

/// Aba Início (tela 02): continuar lendo e capítulos novos.
/// O "destaque da semana" depende de um catálogo que o app ainda não tem.
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  List<NovelRow> _novels = [];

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

  Future<void> _push(Widget page) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => page),
    );
    libraryChanged.value++;
  }

  Widget _sectionHeader(String title) => Padding(
    padding: EdgeInsets.fromLTRB(22, 0, 10, 0),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(child: Text(title, style: sectionTitle())),
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
            textStyle: TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
          ),
          onPressed: () => shellTab.value = 1,
          child: Text('Ver tudo'),
        ),
      ],
    ),
  );

  Widget _continueCard(NovelRow n) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: 'Continuar ${n.title}, capítulo ${n.pointerOrd}',
      child: GestureDetector(
        onTap: () => _push(ReaderPage(novelId: n.id, ord: n.pointerOrd)),
        child: Container(
          width: 290,
          padding: EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: SizedBox(
                  width: 64,
                  height: 92,
                  child: coverImage(n.coverUrl, n.cover),
                ),
              ),
              SizedBox(width: 14),
              Expanded(
                child: SizedBox(
                  height: 92,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'NOVEL · CAP. ${n.pointerOrd}',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.05,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      SizedBox(height: 4),
                      Text(
                        n.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          height: 1.2,
                        ),
                      ),
                      Spacer(),
                      Row(
                        children: [
                          Expanded(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(2),
                              child: LinearProgressIndicator(
                                value: n.total == 0
                                    ? 0
                                    : n.pointerOrd / n.total,
                                minHeight: 4,
                                backgroundColor: palette.ink(.12),
                                color: scheme.primary,
                              ),
                            ),
                          ),
                          SizedBox(width: 10),
                          Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: scheme.primary,
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Symbols.play_arrow_rounded,
                              fill: 1,
                              size: 22,
                              color: scheme.onPrimary,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _newRow(NovelRow n) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return InkWell(
      onTap: () => _push(NovelPage(novelId: n.id)),
      child: Container(
        margin: EdgeInsets.symmetric(horizontal: 22),
        padding: EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: palette.ink(.07))),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(5),
              child: SizedBox(
                width: 46,
                height: 66,
                child: coverImage(n.coverUrl, n.cover),
              ),
            ),
            SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    n.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                  SizedBox(height: 3),
                  Text(
                    '${n.unread} ${n.unread == 1 ? 'capítulo novo' : 'capítulos novos'} · até o cap. ${n.total}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: muted),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final reading = _novels.where((n) => n.pointerOrd > 0).toList();
    final fresh = _novels.where((n) => n.unread > 0).toList();
    return SafeArea(
      bottom: false,
      child: ListView(
        padding: EdgeInsets.only(bottom: 130),
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(22, 6, 12, 4),
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    label: 'Shoko',
                    child: ExcludeSemantics(
                      child: Text.rich(
                        TextSpan(
                          text: 'shoko',
                          children: [
                            TextSpan(
                              text: '.',
                              style: TextStyle(color: accentText),
                            ),
                          ],
                        ),
                        style: GoogleFonts.instrumentSerif(
                          fontSize: 38,
                          height: 1,
                        ),
                      ),
                    ),
                  ),
                ),
                IconButton(
                  icon: Icon(Symbols.search_rounded),
                  tooltip: 'Buscar',
                  onPressed: () => shellTab.value = 2,
                ),
              ],
            ),
          ),
          SizedBox(height: 14),
          _sectionHeader('Continuar lendo'),
          SizedBox(height: 4),
          if (reading.isEmpty)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: 22, vertical: 8),
              child: Text(
                'O que você começar a ler aparece aqui.',
                style: TextStyle(
                  fontSize: 13.5,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            )
          else
            SizedBox(
              height: 116,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: EdgeInsets.symmetric(horizontal: 22),
                itemCount: reading.length,
                separatorBuilder: (_, _) => SizedBox(width: 12),
                itemBuilder: (_, i) => _continueCard(reading[i]),
              ),
            ),
          SizedBox(height: 26),
          _sectionHeader('Novos capítulos'),
          if (fresh.isEmpty)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: 22, vertical: 8),
              child: Text(
                'Você está em dia com tudo o que acompanha.',
                style: TextStyle(
                  fontSize: 13.5,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          for (final n in fresh) _newRow(n),
        ],
      ),
    );
  }
}
