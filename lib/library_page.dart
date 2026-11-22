import 'dart:typed_data';

import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'battery_prompt.dart';
import 'checker.dart';
import 'db.dart';
import 'freewebnovel.dart' show httpClient;
import 'main.dart' show db;
import 'novel_page.dart';
import 'shell.dart' show libraryChanged, shellTab;
import 'updates_page.dart';
import 'theme.dart';
import 'verify_page.dart';

/// Capas de resultados de busca, só em memória. As da biblioteca ficam no banco.
final _covers = <String, Future<Uint8List?>>{};

Future<Uint8List?> loadCover(String url) async {
  if (url.isEmpty) return null;
  try {
    final r = await httpClient.get(Uri.parse(url));
    return r.statusCode == 200 ? r.bodyBytes : null;
  } on Exception {
    return null;
  }
}

Widget _image(Uint8List? bytes) => bytes == null
    ? ColoredBox(
        color: palette.surfaceHigh,
        child: Center(child: Icon(Symbols.book_5_rounded, color: shokoFaint)),
      )
    : Image.memory(
        bytes,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => ColoredBox(color: palette.surfaceHigh),
      );

/// Imagem da capa, do tamanho que o pai der. Com [saved] não usa a rede.
Widget coverImage(String url, [Uint8List? saved]) =>
    saved != null || url.isEmpty
    ? _image(saved)
    : FutureBuilder<Uint8List?>(
        future: _covers[url] ??= loadCover(url),
        builder: (_, snap) => _image(snap.data),
      );

/// Capa pequena de lista (raio 5, como no design).
Widget cover(String url, [Uint8List? saved]) => ClipRRect(
  borderRadius: BorderRadius.circular(5),
  child: SizedBox(width: 40, height: 60, child: coverImage(url, saved)),
);

/// Aba Biblioteca (tela 03): grade de capas com não lidos e progresso.
class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key});

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  List<NovelRow>? _novels;
  bool _grid = true;
  final _coverTried =
      <int>{}; // uma tentativa de baixar a capa por abertura do app

  @override
  void initState() {
    super.initState();
    _load();
    libraryChanged.addListener(_load);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => maybeShowBatteryPrompt(context, db),
    );
  }

  @override
  void dispose() {
    libraryChanged.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    var novels = await db.novels();
    if (mounted) setState(() => _novels = novels);
    // Novels sem capa guardada (adicionadas antes, ou cuja capa falhou): baixa uma vez.
    var saved = false;
    for (final n in novels.where(
      (n) => n.cover == null && n.coverUrl.isNotEmpty,
    )) {
      if (!_coverTried.add(n.id)) continue;
      final image = await loadCover(n.coverUrl);
      if (image == null) continue;
      await db.saveCover(n.id, image);
      saved = true;
    }
    if (saved) {
      novels = await db.novels();
      if (mounted) setState(() => _novels = novels);
    }
  }

  Future<void> _refresh() async {
    final result = await checkAll(
      db,
      onNew: (n, c) => notifyIfAllowed(db, n, c),
    );
    await _load();
    if (result.failed > 0 && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Não foi possível checar ${result.failed} novel(s)'),
          action: result.blocked
              ? SnackBarAction(
                  label: 'Verificar',
                  onPressed: () async {
                    if (await verifySite(context)) await _refresh();
                  },
                )
              : null,
        ),
      );
    }
  }

  Future<void> _remove(NovelRow n) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remover ${n.title}?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Remover'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await db.deleteNovel(n.id);
      libraryChanged.value++;
    }
  }

  Future<void> _open(NovelRow n) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => NovelPage(novelId: n.id)),
    );
    await _load();
  }

  Widget _card(NovelRow n) {
    final scheme = Theme.of(context).colorScheme;
    final stale = staleLabel(n.checkedAt, DateTime.now());
    return Semantics(
      button: true,
      label:
          '${n.title}${n.unread > 0 ? ', ${n.unread} capítulos não lidos' : ''}',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _open(n),
        onLongPress: () => _remove(n),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 2 / 3,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    coverImage(n.coverUrl, n.cover),
                    if (n.unread > 0)
                      Positioned(
                        top: 6,
                        right: 6,
                        child: Container(
                          constraints: BoxConstraints(minWidth: 22),
                          height: 22,
                          padding: EdgeInsets.symmetric(horizontal: 6),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: scheme.primary,
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: Text(
                            '${n.unread}',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: scheme.onPrimary,
                            ),
                          ),
                        ),
                      ),
                    Positioned(
                      left: 6,
                      bottom: 9,
                      child: Container(
                        padding: EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: Color(0xD1141210),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          'NOVEL',
                          style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: .76,
                            color: Color(0xFFF2EDE4),
                          ),
                        ),
                      ),
                    ),
                    // Progresso de leitura.
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: 3,
                      child: ColoredBox(
                        color: Color(0x73000000),
                        child: FractionallySizedBox(
                          alignment: Alignment.centerLeft,
                          widthFactor: n.total == 0
                              ? 0
                              : (n.pointerOrd / n.total).clamp(0, 1).toDouble(),
                          child: ColoredBox(color: scheme.primary),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SizedBox(height: 7),
            Text(
              n.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                height: 1.25,
              ),
            ),
            if (stale != null)
              Text(
                stale,
                style: TextStyle(fontSize: 11.5, color: scheme.error),
              ),
          ],
        ),
      ),
    );
  }

  Widget _row(NovelRow n) {
    final scheme = Theme.of(context).colorScheme;
    final stale = staleLabel(n.checkedAt, DateTime.now());
    return ListTile(
      contentPadding: EdgeInsets.symmetric(horizontal: 22),
      leading: cover(n.coverUrl, n.cover),
      title: Text(
        n.title,
        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        stale ?? 'Cap. ${n.pointerOrd} de ${n.total}',
        style: TextStyle(
          fontSize: 12.5,
          color: stale == null ? scheme.onSurfaceVariant : scheme.error,
        ),
      ),
      trailing: n.unread > 0 ? Badge(label: Text('${n.unread}')) : null,
      onTap: () => _open(n),
      onLongPress: () => _remove(n),
    );
  }

  /// Tela 20: estante vazia no primeiro uso, com o caminho para adicionar.
  Widget _empty() {
    final scheme = Theme.of(context).colorScheme;
    Widget ghost(double angle, Alignment align) => Align(
      alignment: align,
      child: Transform.rotate(
        angle: angle,
        child: CustomPaint(
          painter: DashedBorder(palette.ink(.22), radius: 8),
          child: SizedBox(width: 66, height: 96),
        ),
      ),
    );
    return Column(
      children: [
        SizedBox(height: 56),
        SizedBox(
          width: 150,
          height: 130,
          child: Stack(
            children: [
              ghost(-.17, Alignment(-.75, .5)),
              ghost(.17, Alignment(.75, .5)),
              Align(
                alignment: Alignment(0, -.6),
                child: CustomPaint(
                  painter: DashedBorder(
                    scheme.primary.withValues(alpha: .6),
                    radius: 8,
                  ),
                  child: Container(
                    width: 66,
                    height: 100,
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainer,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(Symbols.add_rounded, color: accentText),
                  ),
                ),
              ),
            ],
          ),
        ),
        SizedBox(height: 14),
        Text(
          'Sua estante está vazia',
          style: GoogleFonts.instrumentSerif(fontSize: 30, height: 1.05),
        ),
        SizedBox(height: 14),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 34),
          child: Text(
            'Adicione obras pela busca, com o título ou o link da página.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              height: 1.5,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
        SizedBox(height: 28),
        GroupCard(
          children: [
            InkWell(
              onTap: () => shellTab.value = 2,
              child: Container(
                constraints: BoxConstraints(minHeight: 58),
                padding: EdgeInsets.fromLTRB(16, 8, 14, 8),
                child: Row(
                  children: [
                    Icon(Symbols.explore_rounded, color: accentText),
                    SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Buscar uma obra',
                            style: TextStyle(fontSize: 15),
                          ),
                          Text(
                            'Na aba Explorar',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      Symbols.chevron_right_rounded,
                      size: 20,
                      color: shokoFaint,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final novels = _novels;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final unread = novels?.fold<int>(0, (a, n) => a + n.unread) ?? 0;
    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ScreenTitle(
            'Biblioteca',
            actions: [
              IconButton(
                icon: Icon(Symbols.update_rounded),
                tooltip: 'Atualizações',
                onPressed: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute<void>(builder: (_) => UpdatesPage()),
                  );
                  await _load();
                },
              ),
              IconButton(
                icon: Icon(
                  _grid ? Symbols.view_list_rounded : Symbols.grid_view_rounded,
                ),
                tooltip: _grid ? 'Ver em lista' : 'Ver em grade',
                onPressed: () => setState(() => _grid = !_grid),
              ),
            ],
          ),
          if (novels != null && novels.isNotEmpty)
            Padding(
              padding: EdgeInsets.fromLTRB(22, 14, 22, 12),
              child: Text(
                '${novels.length} ${novels.length == 1 ? 'obra' : 'obras'} · $unread capítulos novos',
                style: TextStyle(fontSize: 12.5, color: muted),
              ),
            ),
          Expanded(
            child: novels == null
                ? SizedBox.shrink()
                : RefreshIndicator(
                    onRefresh: _refresh,
                    child: novels.isEmpty
                        // ListView para o gesto de puxar funcionar mesmo vazio.
                        ? ListView(
                            padding: EdgeInsets.only(bottom: 130),
                            children: [_empty()],
                          )
                        : _grid
                        ? GridView.count(
                            crossAxisCount: 3,
                            mainAxisSpacing: 18,
                            crossAxisSpacing: 12,
                            // Capa 2:3 mais duas linhas de título e o aviso de checagem.
                            childAspectRatio: .5,
                            padding: EdgeInsets.fromLTRB(22, 0, 22, 130),
                            children: novels.map(_card).toList(),
                          )
                        : ListView(
                            padding: EdgeInsets.only(bottom: 130),
                            children: novels.map(_row).toList(),
                          ),
                  ),
          ),
        ],
      ),
    );
  }
}
