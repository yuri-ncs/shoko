import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'banner.dart';
import 'db.dart';
import 'inbox_page.dart';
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
  bool _loaded = false; // até a primeira resposta do banco, mostra o esqueleto
  int _unread = 0; // avisos não lidos na central

  bool get _offline => offline.value;

  void _onOffline() => setState(() {});

  @override
  void initState() {
    super.initState();
    _load();
    libraryChanged.addListener(_load);
    offline.addListener(_onOffline);
  }

  @override
  void dispose() {
    libraryChanged.removeListener(_load);
    offline.removeListener(_onOffline);
    super.dispose();
  }

  Future<void> _load() async {
    final novels = await db.novels();
    final unread = await db.unreadEvents();
    if (!mounted) return;
    setState(() {
      _loaded = true;
      _novels = novels;
      _unread = unread;
    });
  }

  Future<void> _push(Widget page) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => page),
    );
    libraryChanged.value++;
  }

  Widget _sectionHeader(String title, {bool more = true}) => Padding(
    padding: EdgeInsets.fromLTRB(22, 0, 10, 0),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(child: Text(title, style: sectionTitle())),
        if (!more) const SizedBox(height: 48),
        if (more)
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
              textStyle: uiText(fontSize: 13, fontWeight: FontWeight.w500),
            ),
            onPressed: () => shellTab.value = 1,
            child: Text('Ver tudo'),
          ),
      ],
    ),
  );

  Widget _continueCard(NovelRow n, {bool wide = false}) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: 'Continuar ${n.title}, capítulo ${n.pointerOrd}',
      child: Press(
        child: GestureDetector(
          onTap: () => _push(ReaderPage(novelId: n.id, ord: n.pointerOrd)),
          child: Opacity(
            opacity: _offline && !n.currentDownloaded ? .5 : 1,
            child: Container(
              width: wide ? double.infinity : 290,
              padding: EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: scheme.surfaceContainer,
                borderRadius: BorderRadius.circular(18),
                // Tema claro: cartão branco com uma sombra curta.
                boxShadow: palette.light
                    ? const [
                        BoxShadow(
                          color: Color(0x0F1F1B17),
                          blurRadius: 2,
                          offset: Offset(0, 1),
                        ),
                      ]
                    : null,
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
                              height: 1.2,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.05,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          SizedBox(height: 4),
                          Text(
                            n.title,
                            // Com a linha de progresso embaixo, o título cabe em uma linha.
                            maxLines: n.stoppedAt.isEmpty && !_offline ? 2 : 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              height: 1.2,
                            ),
                          ),
                          // Onde parou no capítulo (tela 02: "38% · …").
                          if (!_offline && n.stoppedAt.isNotEmpty) ...[
                            SizedBox(height: 4),
                            Text(
                              n.stoppedAt == 'Lido'
                                  ? 'Capítulo lido'
                                  : '${n.stoppedAt} do capítulo',
                              style: TextStyle(
                                fontSize: 12.5,
                                height: 1.2,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                          if (_offline) ...[
                            SizedBox(height: 4),
                            Row(
                              children: [
                                Icon(
                                  n.currentDownloaded
                                      ? Symbols.download_done_rounded
                                      : Symbols.cloud_off_rounded,
                                  size: 16,
                                  color: n.currentDownloaded
                                      ? shokoSuccess
                                      : scheme.onSurfaceVariant,
                                ),
                                SizedBox(width: 4),
                                Text(
                                  n.currentDownloaded
                                      ? 'Baixado'
                                      : 'Precisa de internet',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: n.currentDownloaded
                                        ? shokoSuccess
                                        : scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ],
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
                              style: TextStyle(color: accent),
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
                // Sino: abre a central; o ponto só aparece com itens não lidos.
                Stack(
                  children: [
                    IconButton(
                      icon: Icon(Symbols.notifications_rounded),
                      tooltip: _unread == 0
                          ? 'Notificações'
                          : 'Notificações, $_unread não lidas',
                      onPressed: () => _push(const InboxPage()),
                    ),
                    if (_unread > 0)
                      Positioned(
                        top: 9,
                        right: 10,
                        child: IgnorePointer(
                          child: Container(
                            // 8 de ponto mais 2 de anel na cor do fundo.
                            width: 12,
                            height: 12,
                            decoration: BoxDecoration(
                              color: accent,
                              shape: BoxShape.circle,
                              border: Border.all(color: palette.bg, width: 2),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          if (_offline)
            Container(
              margin: EdgeInsets.fromLTRB(16, 12, 16, 0),
              padding: EdgeInsets.fromLTRB(14, 10, 10, 10),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  Icon(Symbols.cloud_off_rounded, color: shokoSoft),
                  SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Sem internet',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          'Mostrando só o que está baixado',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: checkConnectivity,
                    child: Text('Tentar'),
                  ),
                ],
              ),
            ),
          SizedBox(height: 14),
          _sectionHeader('Continuar lendo', more: !_offline),
          SizedBox(height: 4),
          if (!_loaded)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: 22),
              child: Column(children: const [SkeletonRow(), SkeletonRow()]),
            )
          else if (_offline && reading.isNotEmpty)
            // Sem internet: cartões empilhados, na largura da tela.
            Padding(
              padding: EdgeInsets.symmetric(horizontal: 22),
              child: Column(
                spacing: 10,
                children: [
                  for (final n in reading) _continueCard(n, wide: true),
                ],
              ),
            )
          else if (reading.isEmpty)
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
          _sectionHeader('Novos capítulos', more: !_offline),
          if (_offline)
            Padding(
              padding: EdgeInsets.fromLTRB(22, 8, 22, 0),
              child: CustomPaint(
                painter: DashedBorder(palette.ink(.16)),
                child: Padding(
                  padding: EdgeInsets.all(18),
                  child: Text(
                    'As novidades aparecem quando você voltar a ficar online.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.5,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            )
          else if (_loaded && fresh.isEmpty)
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
          if (!_offline)
            for (final n in fresh) _newRow(n),
        ],
      ),
    );
  }
}
