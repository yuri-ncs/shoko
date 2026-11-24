import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'checker.dart' show downloadAllowed, downloadChapters;
import 'db.dart';
import 'freewebnovel.dart' show baseUrl;
import 'sources.dart' show builtinSourceId, sourceRegistry;
import 'gaps.dart';
import 'library_page.dart' show coverImage;
import 'main.dart' show db;
import 'migrate_page.dart';
import 'permission_sheet.dart';
import 'reader_page.dart';
import 'settings_pages.dart' show addShelfKey;
import 'settings_widgets.dart' show SegBar, pickOption, shokoDanger;
import 'shell.dart' show libraryChanged;
import 'shelves.dart';
import 'theme.dart';
import 'translator.dart' show autoTranslator;
import 'verify_page.dart' show openInBrowser;

/// Novel details (screen 06): cover, continue, gaps right in the list.
/// Puts novel [id] in the library, in the category from the "Ao adicionar uma
/// obra" setting (fixed, or asking each time).
///
/// If the library already has a novel with the same title (from another
/// source), warns and asks first. Returns false if the user backed out.
Future<bool> addToLibrary(BuildContext context, int id) async {
  final twin = await db.duplicateOf(id);
  if (twin != null) {
    if (!context.mounted) return false;
    final from = sourceRegistry.byId(twin.source)?.name ?? 'uma fonte removida';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Já está na biblioteca'),
        content: Text(
          '“${twin.title}” já está na sua biblioteca, vinda de $from. '
          'Adicionar esta também?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Adicionar'),
          ),
        ],
      ),
    );
    if (ok != true) return false;
  }
  var shelf = await db.getSetting(addShelfKey) ?? 'Lendo';
  if (shelf == 'ask' && context.mounted) {
    final shelves = await loadShelves(db);
    if (!context.mounted) return false;
    final i = await pickOption(context, 'Adicionar em', shelves, 0);
    shelf = shelves[i ?? 0];
  }
  await db.addToLibrary(id);
  if (shelf != 'Lendo' && shelf != 'ask') await db.setShelf([id], shelf);
  libraryChanged.value++;
  return true;
}

/// "hoje", "ontem" or "22 nov": when the chapter arrived.
String _when(DateTime at) {
  final now = DateTime.now();
  final days = DateTime(
    now.year,
    now.month,
    now.day,
  ).difference(DateTime(at.year, at.month, at.day)).inDays;
  if (days == 0) return 'hoje';
  if (days == 1) return 'ontem';
  const months = [
    'jan',
    'fev',
    'mar',
    'abr',
    'mai',
    'jun',
    'jul',
    'ago',
    'set',
    'out',
    'nov',
    'dez',
  ];
  return '${at.day} ${months[at.month - 1]}';
}

class NovelPage extends StatefulWidget {
  final int novelId;
  const NovelPage({super.key, required this.novelId});

  @override
  State<NovelPage> createState() => _NovelPageState();
}

class _NovelPageState extends State<NovelPage> {
  bool _more = false; // synopsis expanded
  NovelRow? _novel;
  List<ChapterRow> _chapters = []; // newest first, as the database returns it
  Map<int, Gap> _gaps = {}; // ord of the chapter after the gap -> gap
  bool _downloading = false, _desc = true;
  final _scroll = ScrollController();

  /// List filter: 0 all, 1 unread, 2 downloaded, 3 favorites.
  int _filter = 0;

  /// Chapters checked in the selection (by number) and the last one tapped,
  /// which is where a range selection starts from.
  final _picked = <int>{};
  int? _anchor;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final novel = await db.novel(widget.novelId);
    final chapters = await db.chapters(widget.novelId);
    final detect = await db.getSetting(detectGapsKey) == '1';
    if (!mounted) return;
    setState(() {
      _novel = novel;
      _chapters = chapters;
      // Detection reads in reading order.
      _gaps = detect
          ? {
              for (final g in findGaps(
                chapters.reversed.map((c) => (c.ord, c.title)),
              ))
                g.beforeOrd: g,
            }
          : {};
    });
  }

  Future<void> _read(int ord) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ReaderPage(novelId: widget.novelId, ord: ord),
      ),
    );
    await _load();
  }

  /// Downloads the next 20 chapters starting from the reading point.
  Future<void> _download() async {
    final novel = _novel;
    if (novel == null || _downloading) return;
    if (sourceRegistry.byId(novel.source) == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Obra sem fonte: não há de onde baixar')),
      );
      return;
    }
    setState(() => _downloading = true);
    final allowed = await downloadAllowed(db);
    final n = await downloadChapters(
      db,
      novel.id,
      afterOrd: novel.pointerOrd,
      translate: await autoTranslator(db),
    );
    await _load();
    if (!mounted) return;
    setState(() => _downloading = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            if (allowed && n > 0) ...[
              Icon(
                Symbols.download_done_rounded,
                fill: 1,
                size: 20,
                color: shokoSuccess,
              ),
              SizedBox(width: 10),
            ],
            Expanded(
              child: Text(
                !allowed
                    ? 'Sem Wi-Fi: o ajuste "Baixar só no Wi-Fi" está ligado'
                    : n == 0
                    ? 'Nenhum capítulo baixado'
                    : '${novel.title} · $n ${n == 1 ? 'capítulo baixado' : 'capítulos baixados'}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The preview becomes a library novel, in the "Ao adicionar uma obra" category.
  Future<void> _addToLibrary() async {
    final novel = _novel;
    if (novel == null || novel.inLibrary) return;
    if (!await addToLibrary(context, novel.id)) return;
    await _load();
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('Adicionada à biblioteca')));
    await maybeAskNotifications(context);
  }

  Future<void> _remove() async {
    final novel = _novel;
    if (novel == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remover ${novel.title}?'),
        content: Text(
          'O progresso e os capítulos baixados desta obra serão apagados.',
        ),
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
    if (ok != true) return;
    await db.deleteNovel(novel.id);
    libraryChanged.value++;
    if (mounted) Navigator.pop(context);
  }

  bool _shown(NovelRow novel, ChapterRow c) => switch (_filter) {
    1 => !novel.isRead(c.ord),
    2 => c.downloaded,
    3 => c.bookmarked,
    _ => true,
  };

  /// Long press: checks the chapter; with selection open, checks from the last
  /// one tapped to this one (a whole range at once).
  void _pick(int ord, {bool range = false}) => setState(() {
    final from = _anchor;
    if (range && from != null && from != ord) {
      final lo = from < ord ? from : ord, hi = from < ord ? ord : from;
      final novel = _novel!;
      _picked.addAll([
        for (final c in _chapters)
          if (c.ord >= lo && c.ord <= hi && _shown(novel, c)) c.ord,
      ]);
    } else if (!_picked.remove(ord)) {
      _picked.add(ord);
    }
    _anchor = ord;
    if (_picked.isEmpty) _anchor = null;
  });

  void _clearPicked() => setState(() {
    _picked.clear();
    _anchor = null;
  });

  void _say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  /// "Lido até aqui": the reading point moves to the checked chapter; earlier
  /// ones count as read, later ones go back to unread.
  Future<void> _readUpTo() async {
    await db.setPointer(widget.novelId, _picked.single);
    _clearPicked();
    await _load();
  }

  Future<void> _bookmarkPicked() async {
    final ords = _picked.toList();
    // All favorites already = the tap removes; otherwise, favorites the rest.
    final all = _chapters
        .where((c) => _picked.contains(c.ord))
        .every((c) => c.bookmarked);
    await db.setBookmarked(widget.novelId, ords, !all);
    _clearPicked();
    await _load();
  }

  Future<void> _downloadPicked() async {
    final novel = _novel;
    if (novel == null || _downloading) return;
    if (sourceRegistry.byId(novel.source) == null) {
      return _say('Obra sem fonte: não há de onde baixar');
    }
    final ords = _picked.toSet();
    _clearPicked();
    setState(() => _downloading = true);
    final allowed = await downloadAllowed(db);
    final n = await downloadChapters(
      db,
      novel.id,
      afterOrd: 0,
      ords: ords,
      translate: await autoTranslator(db),
    );
    await _load();
    if (!mounted) return;
    setState(() => _downloading = false);
    _say(
      !allowed
          ? 'Downloads só no Wi-Fi (ajuste em Configurações → Downloads)'
          : '$n ${n == 1 ? 'capítulo baixado' : 'capítulos baixados'}',
    );
  }

  Future<void> _deletePicked() async {
    final n = await db.clearContentOf(widget.novelId, _picked.toList());
    _clearPicked();
    await _load();
    _say(
      n == 0
          ? 'Nenhum dos escolhidos estava baixado'
          : '$n ${n == 1 ? 'download apagado' : 'downloads apagados'}',
    );
  }

  Widget _pickAction(
    IconData icon,
    String label,
    VoidCallback? onTap, {
    Color? color,
  }) => Opacity(
    opacity: onTap == null ? .35 : 1,
    child: InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: SizedBox(
        width: 76,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: color ?? palette.fg),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: color ?? palette.fg,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  /// Selection action bar, in the same design as the library's (screen 24).
  Widget _pickBar() => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      child: Container(
        padding: const EdgeInsets.fromLTRB(6, 6, 6, 8),
        decoration: BoxDecoration(
          color: palette.pill.withValues(alpha: .96),
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: palette.ink(.09)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                IconButton(
                  icon: const Icon(Symbols.close_rounded, size: 20),
                  tooltip: 'Sair da seleção',
                  onPressed: _clearPicked,
                ),
                Expanded(
                  child: Text(
                    _picked.length == 1
                        ? 'Cap. ${_picked.single} · segure outro para marcar o intervalo'
                        : '${_picked.length} capítulos',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: shokoSoft),
                  ),
                ),
              ],
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _pickAction(
                  Symbols.done_all_rounded,
                  'Lido até aqui',
                  _picked.length == 1 ? _readUpTo : null,
                ),
                _pickAction(
                  Symbols.download_rounded,
                  'Baixar',
                  _downloading ? null : _downloadPicked,
                ),
                _pickAction(
                  Symbols.star_rounded,
                  'Favoritar',
                  _bookmarkPicked,
                  color: accentText,
                ),
                _pickAction(
                  Symbols.delete_rounded,
                  'Apagar',
                  _deletePicked,
                  color: shokoDanger,
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );

  static String _range(Gap g) =>
      g.count == 1 ? 'Cap. ${g.from}' : 'Caps. ${g.from}–${g.to}';

  Widget _round(IconData icon, String tooltip, VoidCallback onTap) => Tooltip(
    message: tooltip,
    child: Material(
      color: Color(0x80141210),
      shape: CircleBorder(),
      child: InkWell(
        customBorder: CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: 42,
          height: 42,
          child: Icon(icon, color: Color(0xFFF2EDE4)),
        ),
      ),
    ),
  );

  Widget _stat(String value, String label) => Expanded(
    child: Column(
      children: [
        Text(
          value,
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        SizedBox(height: 2),
        Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    ),
  );

  Widget _header(NovelRow novel) {
    final scheme = Theme.of(context).colorScheme;
    final current = _chapters
        .where((c) => c.ord == novel.pointerOrd)
        .firstOrNull;
    final missing = _gaps.values.fold<int>(0, (a, g) => a + g.count);
    // No source = the novel's source was removed: no checking or downloading.
    final source = sourceRegistry.byId(novel.source);
    // Old freewebnovel novels have no stored address: build it from the slug.
    final link = novel.url.isNotEmpty
        ? novel.url
        : novel.source == builtinSourceId
        ? '$baseUrl/novel/${novel.slug}'
        : '';
    final divider = BorderSide(color: shokoLine);
    return Stack(
      children: [
        // Background: the cover itself, blurred, darkening to the screen color.
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: 340,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                child: coverImage(novel.coverUrl, novel.cover),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x4D141210), scheme.surface],
                    stops: [0, .94],
                  ),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(14, 6, 14, 0),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _round(
                      Symbols.arrow_back_rounded,
                      'Voltar',
                      () => Navigator.pop(context),
                    ),
                    Row(
                      spacing: 8,
                      children: [
                        if (link.isNotEmpty)
                          _round(
                            Symbols.share_rounded,
                            'Copiar link da obra',
                            () async {
                              await Clipboard.setData(
                                ClipboardData(text: link),
                              );
                              if (!mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('Link copiado')),
                              );
                            },
                          ),
                        if (link.isNotEmpty)
                          _round(
                            Symbols.open_in_browser_rounded,
                            'Abrir no navegador',
                            () => openInBrowser(context, link),
                          ),
                        // A preview has nothing to remove: it's gone when the page closes.
                        if (novel.inLibrary)
                          _round(
                            Symbols.delete_rounded,
                            'Remover da biblioteca',
                            _remove,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(22, 26, 22, 0),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Container(
                      width: 118,
                      height: 174,
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: palette.ink(.1)),
                        boxShadow: [
                          BoxShadow(
                            color: Color(0xBF000000),
                            blurRadius: 40,
                            offset: Offset(0, 18),
                            spreadRadius: -12,
                          ),
                        ],
                      ),
                      child: coverImage(novel.coverUrl, novel.cover),
                    ),
                    SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'NOVEL${const {'ongoing': ' · EM ANDAMENTO', 'completed': ' · COMPLETO'}[novel.status.toLowerCase()] ?? ''}',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.05,
                              color: shokoSoft,
                            ),
                          ),
                          SizedBox(height: 7),
                          Text(
                            novel.title,
                            style: GoogleFonts.instrumentSerif(
                              fontSize: 33,
                              height: .98,
                            ),
                          ),
                          if (novel.author.isNotEmpty) ...[
                            SizedBox(height: 7),
                            Text(
                              novel.author,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                margin: EdgeInsets.fromLTRB(22, 20, 22, 0),
                padding: EdgeInsets.symmetric(vertical: 12),
                decoration: BoxDecoration(
                  border: Border(top: divider, bottom: divider),
                ),
                child: Row(
                  children: [
                    _stat('${novel.total}', 'capítulos'),
                    Container(width: 1, height: 34, color: shokoLine),
                    _stat('${novel.unread}', 'não lidos'),
                    Container(width: 1, height: 34, color: shokoLine),
                    _stat('${novel.downloaded}', 'baixados'),
                  ],
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(22, 18, 22, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          minimumSize: Size(0, 54),
                          textStyle: uiText(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        icon: Icon(
                          Symbols.play_arrow_rounded,
                          fill: 1,
                          size: 24,
                        ),
                        label: Text(
                          current == null
                              ? 'Começar'
                              : 'Continuar · cap. ${current.ord}',
                          overflow: TextOverflow.ellipsis,
                        ),
                        onPressed: _chapters.isEmpty
                            ? null
                            : () => _read(current?.ord ?? 1),
                      ),
                    ),
                    SizedBox(width: 10),
                    // Bookmark (screen 06): filled = it's in the library.
                    Tooltip(
                      message: novel.inLibrary
                          ? 'Na biblioteca'
                          : 'Adicionar à biblioteca',
                      child: Press(
                        child: Material(
                          color: scheme.surfaceContainer,
                          shape: CircleBorder(),
                          child: InkWell(
                            customBorder: CircleBorder(),
                            onTap: novel.inLibrary ? _remove : _addToLibrary,
                            child: SizedBox(
                              width: 54,
                              height: 54,
                              child: Icon(
                                Symbols.bookmark_rounded,
                                fill: novel.inLibrary ? 1 : 0,
                                color: novel.inLibrary
                                    ? accent
                                    : scheme.onSurface,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    SizedBox(width: 10),
                    Tooltip(
                      message: 'Baixar os próximos 20 capítulos',
                      child: Material(
                        color: scheme.surfaceContainer,
                        shape: CircleBorder(),
                        child: InkWell(
                          customBorder: CircleBorder(),
                          onTap: _download,
                          child: SizedBox(
                            width: 54,
                            height: 54,
                            child: _downloading
                                ? Padding(
                                    padding: EdgeInsets.all(17),
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : Icon(Symbols.download_rounded),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              // Synopsis: three lines, with "Ler mais" to open the rest.
              if (novel.synopsis.isNotEmpty)
                Padding(
                  padding: EdgeInsets.fromLTRB(22, 16, 22, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        novel.synopsis,
                        maxLines: _more ? null : 3,
                        overflow: _more ? null : TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14.5,
                          height: 1.55,
                          color: shokoSoft,
                        ),
                      ),
                      Press(
                        child: InkWell(
                          onTap: () => setState(() => _more = !_more),
                          child: Padding(
                            padding: EdgeInsets.only(top: 6, bottom: 2),
                            child: Text(
                              _more ? 'Ler menos' : 'Ler mais',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: accentText,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              Container(
                margin: EdgeInsets.fromLTRB(22, 18, 22, 0),
                padding: EdgeInsets.fromLTRB(14, 10, 12, 10),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainer,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  crossAxisAlignment: source == null
                      ? CrossAxisAlignment.start
                      : CrossAxisAlignment.center,
                  children: [
                    Icon(
                      source == null
                          ? Symbols.link_off_rounded
                          : Symbols.public_rounded,
                      color: source == null
                          ? accentText
                          : scheme.onSurfaceVariant,
                    ),
                    SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Fonte',
                            style: TextStyle(
                              fontSize: 12,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          Text(
                            source?.name ?? 'Sem fonte',
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (source == null)
                            Padding(
                              padding: EdgeInsets.only(top: 4, right: 4),
                              child: Text(
                                'A fonte desta obra foi removida ou desligada por travar o app. O que já foi baixado continua abrindo; ela volta a atualizar e baixar quando a fonte voltar em Configurações → Fontes.',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  height: 1.45,
                                  color: shokoSoft,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (novel.inLibrary)
                      IconButton(
                        icon: Icon(Symbols.swap_horiz_rounded),
                        tooltip: 'Trocar de fonte',
                        onPressed: () async {
                          await Navigator.push(
                            context,
                            MaterialPageRoute<void>(
                              builder: (_) => MigratePage(novelId: novel.id),
                            ),
                          );
                          await _load();
                        },
                      ),
                  ],
                ),
              ),
              if (missing > 0)
                Container(
                  margin: EdgeInsets.fromLTRB(16, 18, 16, 0),
                  padding: EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: .12),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    children: [
                      Icon(Symbols.report_rounded, color: accentText),
                      SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '$missing ${missing == 1 ? 'capítulo faltando' : 'capítulos faltando'}',
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              '${_gaps.values.take(3).map(_range).join(', ')}'
                              '${_gaps.length > 3 ? '…' : ''} · detectado ao atualizar',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: shokoSoft,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              Padding(
                padding: EdgeInsets.fromLTRB(22, 24, 12, 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '${novel.total} ${novel.total == 1 ? 'capítulo' : 'capítulos'}',
                      style: sectionTitle(),
                    ),
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        foregroundColor: shokoSoft,
                        textStyle: uiText(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      iconAlignment: IconAlignment.end,
                      icon: Icon(
                        _desc
                            ? Symbols.arrow_downward_rounded
                            : Symbols.arrow_upward_rounded,
                        size: 16,
                      ),
                      label: Text(_desc ? 'Mais recentes' : 'Mais antigos'),
                      onPressed: () => setState(() => _desc = !_desc),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(22, 0, 22, 8),
                child: SegBar(
                  const ['Todos', 'Não lidos', 'Baixados', 'Favoritos'],
                  _filter,
                  (i) => setState(() => _filter = i),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _gapRow(Gap g) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: CustomPaint(
        painter: DashedBorder(scheme.primary.withValues(alpha: .5)),
        child: Padding(
          padding: EdgeInsets.fromLTRB(14, 10, 10, 10),
          child: Row(
            children: [
              Icon(Symbols.report_rounded, size: 20, color: accentText),
              SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${_range(g)} faltando',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: accentText,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Nenhuma fonte tem ainda',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _chapterRow(NovelRow novel, ChapterRow c) {
    final scheme = Theme.of(context).colorScheme;
    final read = novel.isRead(c.ord);
    final picked = _picked.contains(c.ord);
    return InkWell(
      onTap: () => _picked.isEmpty ? _read(c.ord) : _pick(c.ord),
      onLongPress: () => _pick(c.ord, range: _picked.isNotEmpty),
      child: Container(
        padding: EdgeInsets.fromLTRB(22, 12, 16, 12),
        decoration: BoxDecoration(
          color: picked ? accent.withValues(alpha: .13) : null,
          border: Border(bottom: BorderSide(color: palette.ink(.06))),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        'Cap. ${c.ord}',
                        style: TextStyle(
                          fontSize: 15,
                          // Unread = full color and bold; read = dimmed.
                          fontWeight: FontWeight.w600,
                          color: read ? shokoDim : scheme.onSurface,
                        ),
                      ),
                      if (c.bookmarked) ...[
                        SizedBox(width: 6),
                        Icon(
                          Symbols.star_rounded,
                          fill: 1,
                          size: 16,
                          color: accentText,
                          semanticLabel: 'Favorito',
                        ),
                      ],
                      // NOVO: arrived in a check and hasn't been read yet.
                      if (c.addedAt != null && !read) ...[
                        SizedBox(width: 8),
                        Container(
                          padding: EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: .14),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            'NOVO',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              letterSpacing: .8,
                              color: accentText,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  SizedBox(height: 3),
                  Text(
                    // Release date, when the source gives it; otherwise, the date
                    // the chapter arrived in the app.
                    (c.publishedAt ?? c.addedAt) == null
                        ? c.title
                        : '${c.title} · ${_when((c.publishedAt ?? c.addedAt)!)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(
              width: 44,
              height: 44,
              child: read
                  ? Icon(
                      Symbols.check_rounded,
                      color: shokoFaint,
                      semanticLabel: 'Lido',
                    )
                  : c.downloaded
                  ? Icon(
                      Symbols.download_done_rounded,
                      color: accentText,
                      semanticLabel: 'Baixado',
                    )
                  : Icon(
                      Symbols.download_rounded,
                      color: scheme.onSurfaceVariant,
                      semanticLabel: 'Não baixado',
                    ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final novel = _novel;
    if (novel == null) return Scaffold(body: SizedBox.shrink());
    // Rows in the chosen order; the gap sits between the two chapters around it.
    final rows = <Widget>[];
    for (final c in _desc ? _chapters : _chapters.reversed) {
      if (!_shown(novel, c)) continue;
      // With a filter, the list already has holes on purpose: gaps don't apply.
      final gap = _filter == 0 ? _gaps[c.ord] : null;
      if (gap != null && !_desc) rows.add(_gapRow(gap));
      rows.add(_chapterRow(novel, c));
      if (gap != null && _desc) rows.add(_gapRow(gap));
    }
    if (rows.isEmpty && _chapters.isNotEmpty) {
      rows.add(
        Padding(
          padding: EdgeInsets.fromLTRB(40, 36, 40, 0),
          child: Text(
            'Nenhum capítulo neste filtro.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, color: shokoSoft),
          ),
        ),
      );
    }
    return PopScope(
      // Back with selection open only closes the selection.
      canPop: _picked.isEmpty,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _clearPicked();
      },
      child: Scaffold(
        bottomNavigationBar: _picked.isEmpty ? null : _pickBar(),
        // Visible, draggable scrollbar: with hundreds of chapters, scrolling by
        // finger doesn't cut it.
        body: RawScrollbar(
          controller: _scroll,
          interactive: true,
          thumbVisibility: true,
          thickness: 6,
          minThumbLength: 64,
          crossAxisMargin: 3,
          mainAxisMargin: 8,
          radius: Radius.circular(3),
          thumbColor: palette.ink(.38),
          child: ListView.builder(
            controller: _scroll,
            padding: EdgeInsets.only(bottom: 40),
            itemCount: rows.length + 1,
            itemBuilder: (_, i) => i == 0 ? _header(novel) : rows[i - 1],
          ),
        ),
      ),
    );
  }
}
