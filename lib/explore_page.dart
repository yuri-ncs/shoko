import 'dart:convert';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'freewebnovel.dart';
import 'source.dart';
import 'sources.dart';
import 'library_page.dart' show coverImage;
import 'main.dart' show db;
import 'models.dart';
import 'novel_page.dart';
import 'permission_sheet.dart';
import 'settings_widgets.dart' show SegBar;
import 'shell.dart' show libraryChanged, shellTab;
import 'sources_page.dart';
import 'theme.dart';
import 'verify_page.dart';

const _recentKey = 'recent_searches';

/// Aba Explorar (telas 04 e 05): busca por nome ou link e buscas recentes.
/// A busca roda em todas as fontes ligadas e mostra os resultados por fonte.
/// Catálogo, gêneros, populares e filtros não existem: o app não tem catálogo próprio.
class ExplorePage extends StatefulWidget {
  const ExplorePage({super.key});

  @override
  State<ExplorePage> createState() => _ExplorePageState();
}

class _ExplorePageState extends State<ExplorePage> {
  final _text = TextEditingController();
  bool _busy = false;
  String _query = '';
  List<SourceResults>? _results; // um grupo por fonte ligada
  List<String> _recent = [];

  /// Listas das fontes (populares, recentes): carregadas quando a aba abre.
  String _kind = 'popular';
  final _listed = <String, List<SourceResults>>{};
  final _listing = <String>{};

  @override
  void initState() {
    super.initState();
    _loadRecent();
    shellTab.addListener(_onTab);
    _onTab();
  }

  /// Só busca as listas quando o Explorar está na frente: nada de requisição
  /// na abertura do app para uma aba que talvez nem seja vista.
  void _onTab() {
    if (shellTab.value == 2) _loadList(_kind);
  }

  Future<void> _loadList(String kind, {bool again = false}) async {
    if (_listing.contains(kind) || (_listed.containsKey(kind) && !again)) {
      return;
    }
    _listing.add(kind);
    if (mounted) setState(() {});
    final groups = <SourceResults>[];
    for (final source in sourceRegistry.enabled) {
      if (source is! ListingSource) continue;
      try {
        final list = await (source as ListingSource).list(kind);
        if (list != null) groups.add(SourceResults(source, results: list));
      } on Object catch (e) {
        groups.add(
          SourceResults(
            source,
            error: e is FetchException ? e.message : '$e',
            blocked: e is FetchException && e.blocked,
          ),
        );
      }
    }
    _listing.remove(kind);
    if (mounted) setState(() => _listed[kind] = groups);
  }

  @override
  void dispose() {
    shellTab.removeListener(_onTab);
    _text.dispose();
    super.dispose();
  }

  Future<void> _loadRecent() async {
    try {
      final list = (jsonDecode(await db.getSetting(_recentKey) ?? '[]') as List)
          .cast<String>();
      if (mounted) setState(() => _recent = list);
    } on Object {
      // ajuste corrompido: começa vazio
    }
  }

  Future<void> _remember(String query) async {
    final list = [query, ..._recent.where((r) => r != query)].take(6).toList();
    await db.setSetting(_recentKey, jsonEncode(list));
    if (mounted) setState(() => _recent = list);
  }

  /// Roda [action] com indicador de progresso; em falha, oferece repetir.
  Future<void> _run(
    Future<void> Function() action, {
    bool retried = false,
    String source = builtinSourceId,
  }) async {
    setState(() => _busy = true);
    try {
      await action();
    } on Exception catch (e) {
      if (e is! FetchException && e is! ParseException && e is! SourceMissing) {
        rethrow;
      }
      if (!mounted) return;
      if (e is FetchException &&
          e.blocked &&
          !retried &&
          await verifySite(context, origin: sourceOrigin(source))) {
        return _run(action, retried: true, source: source);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Não deu para carregar.'),
          action: SnackBarAction(
            label: 'Tentar de novo',
            onPressed: () => _run(action, source: source),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _submit([String? text]) {
    final input = (text ?? _text.text).trim();
    if (input.isEmpty || _busy) return;
    _text.text = input;
    FocusScope.of(context).unfocus();
    final slug = slugFromInput(input);
    if (slug != null) {
      _add(slug);
    } else {
      _run(() async {
        // Fonte que falha vira uma linha de erro no grupo dela; não lança.
        final results = await searchAll(input);
        for (final g in results.where((g) => g.error != null)) {
          await db.addLog('ERRO', g.source.name, 'busca: ${g.error}');
        }
        await _remember(input);
        if (mounted) {
          setState(() {
            _query = input;
            _results = results;
          });
        }
      });
    }
  }

  void _clear() {
    _text.clear();
    setState(() => _results = null);
  }

  /// Busca a obra na fonte e a guarda; como prévia, se [inLibrary] for false.
  /// Obra que já existe (na biblioteca ou em prévia) é reaproveitada.
  Future<int> _fetch(
    String slug,
    String source, {
    required bool inLibrary,
  }) async {
    final src = sourceRegistry.byId(source);
    if (src == null) throw SourceMissing(source);
    final info = await src.novel(slug);
    final chapters = await src.chapters(slug);
    final id = await db.addNovel(
      info,
      chapters,
      DateTime.now(),
      source: source,
      inLibrary: inLibrary,
    );
    final image = await src.cover(info.coverUrl);
    if (image != null) await db.saveCover(id, image);
    return id;
  }

  /// Tocar num resultado só abre a obra: dá para ver e ler sem ela entrar na
  /// biblioteca. Quem adiciona é o marcador, aqui ou na página dela.
  void _open(String slug, {String source = builtinSourceId}) => _run(() async {
    final id = await _fetch(slug, source, inLibrary: false);
    if (!mounted) return;
    setState(() => _busy = false);
    await Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => NovelPage(novelId: id)),
    );
    // Fechou sem adicionar: a prévia some, com o que foi lido nela.
    final novel = await db.novel(id);
    if (novel != null && !novel.inLibrary) await db.deleteNovel(id);
    libraryChanged.value++;
  }, source: source);

  void _add(String slug, {String source = builtinSourceId}) => _run(() async {
    // Entra como prévia e só vira obra da biblioteca se o dono confirmar
    // (pode haver uma igual, de outra fonte).
    final id = await _fetch(slug, source, inLibrary: false);
    if (!mounted) return;
    if (!await addToLibrary(context, id)) {
      final novel = await db.novel(id);
      if (novel != null && !novel.inLibrary) await db.deleteNovel(id);
      return;
    }
    if (!mounted) return;
    _clear();
    shellTab.value = 1;
    await maybeAskNotifications(context);
  }, source: source);

  /// Linha no lugar dos resultados de uma fonte que falhou.
  Widget _failure(SourceResults g) => Padding(
    padding: EdgeInsets.fromLTRB(22, 10, 10, 2),
    child: Row(
      children: [
        Icon(Symbols.error_rounded, size: 20, color: accentText),
        SizedBox(width: 10),
        Expanded(
          child: Text(
            g.blocked
                ? '${g.source.name} pediu verificação de navegador'
                : '${g.source.name} não respondeu',
            style: TextStyle(fontSize: 13.5, color: shokoSoft),
          ),
        ),
        if (g.blocked)
          TextButton(
            onPressed: () async {
              if (await verifySite(
                context,
                origin: sourceOrigin(g.source.id),
              )) {
                _submit(_query);
              }
            },
            child: Text('Verificar'),
          )
        else
          SizedBox(height: 40),
      ],
    ),
  );

  Widget _result(SearchResult r, String sourceName) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: _busy ? null : () => _open(r.slug, source: r.sourceId),
      child: Container(
        margin: EdgeInsets.symmetric(horizontal: 22),
        padding: EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: palette.ink(.07))),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: SizedBox(
                width: 56,
                height: 80,
                child: coverImage(r.coverUrl, null, r.sourceId),
              ),
            ),
            SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    r.title,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      height: 1.25,
                    ),
                  ),
                  SizedBox(height: 6),
                  Container(
                    padding: EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      sourceName,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: shokoSoft,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              constraints: BoxConstraints.tightFor(width: 40, height: 40),
              padding: EdgeInsets.zero,
              tooltip: 'Adicionar à biblioteca',
              icon: Icon(
                Symbols.bookmark_add_rounded,
                color: scheme.onSurfaceVariant,
              ),
              onPressed: _busy ? null : () => _add(r.slug, source: r.sourceId),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final results = _results;
    final total = results?.fold<int>(0, (a, g) => a + g.results.length) ?? 0;
    final failed = results?.any((g) => g.error != null) ?? false;
    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ScreenTitle('Explorar'),
          Padding(
            padding: EdgeInsets.fromLTRB(18, 14, 18, 0),
            child: TextField(
              controller: _text,
              enabled: !_busy,
              textInputAction: TextInputAction.search,
              onSubmitted: _submit,
              style: TextStyle(fontSize: 15),
              decoration: InputDecoration(
                hintText: 'Título ou link da obra…',
                hintStyle: TextStyle(color: shokoDim),
                fillColor: scheme.surfaceContainer,
                contentPadding: EdgeInsets.symmetric(vertical: 15),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.all(Radius.circular(26)),
                  borderSide: BorderSide.none,
                ),
                prefixIcon: Icon(
                  Symbols.search_rounded,
                  color: scheme.onSurfaceVariant,
                ),
                suffixIcon: results == null
                    ? null
                    : IconButton(
                        icon: Icon(
                          Symbols.close_rounded,
                          size: 20,
                          color: scheme.onSurfaceVariant,
                        ),
                        tooltip: 'Limpar busca',
                        onPressed: _clear,
                      ),
              ),
            ),
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.only(bottom: 130),
              children: [
                // Esqueleto no formato dos resultados enquanto a busca roda.
                if (_busy)
                  for (var i = 0; i < 4; i++) const SkeletonRow()
                else if (results == null) ...[
                  if (_recent.isNotEmpty) ...[
                    Padding(
                      padding: EdgeInsets.fromLTRB(22, 22, 22, 10),
                      child: Kicker('BUSCAS RECENTES'),
                    ),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: EdgeInsets.symmetric(horizontal: 22),
                      child: Row(
                        children: [
                          for (final r in _recent)
                            Padding(
                              padding: EdgeInsets.only(right: 8),
                              child: ActionChip(
                                avatar: Icon(
                                  Symbols.history_rounded,
                                  size: 17,
                                  color: scheme.onSurfaceVariant,
                                ),
                                label: Text(
                                  r,
                                  style: TextStyle(fontSize: 13.5),
                                ),
                                shape: StadiumBorder(
                                  side: BorderSide(color: palette.ink(.18)),
                                ),
                                backgroundColor: Colors.transparent,
                                onPressed: () => _submit(r),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                  Padding(
                    padding: EdgeInsets.fromLTRB(22, 26, 22, 0),
                    child: Text(
                      'Busque uma obra pelo título, ou cole o link da página dela para adicionar direto.',
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  // Para descobrir sem saber o nome: o que as fontes listam.
                  Padding(
                    padding: EdgeInsets.fromLTRB(22, 26, 22, 4),
                    child: SegBar(
                      [for (final label in sourceLists.values) label],
                      sourceLists.keys.toList().indexOf(_kind),
                      (i) {
                        setState(() => _kind = sourceLists.keys.elementAt(i));
                        _loadList(_kind);
                      },
                    ),
                  ),
                  if (_listing.contains(_kind) || !_listed.containsKey(_kind))
                    for (var i = 0; i < 4; i++) const SkeletonRow()
                  else if (_listed[_kind]!.isEmpty)
                    Padding(
                      padding: EdgeInsets.fromLTRB(22, 16, 22, 0),
                      child: Text(
                        'Nenhuma fonte ligada oferece esta lista.',
                        style: TextStyle(fontSize: 13.5, color: shokoSoft),
                      ),
                    )
                  else
                    for (final g in _listed[_kind]!) ...[
                      if (_listed[_kind]!.length > 1)
                        GroupTitle(g.source.name.toUpperCase()),
                      if (g.error != null)
                        Padding(
                          padding: EdgeInsets.fromLTRB(22, 12, 10, 0),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${g.source.name} não respondeu',
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    color: shokoSoft,
                                  ),
                                ),
                              ),
                              TextButton(
                                onPressed: () => _loadList(_kind, again: true),
                                child: Text('Tentar de novo'),
                              ),
                            ],
                          ),
                        ),
                      for (final r in g.results.take(15))
                        _result(r, g.source.name),
                    ],
                ] else ...[
                  Padding(
                    padding: EdgeInsets.fromLTRB(22, 16, 22, 4),
                    child: Text(
                      '$total ${total == 1 ? 'resultado' : 'resultados'}'
                      '${results.length > 1 ? ' em ${results.length} fontes' : ''}',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  if (results.isEmpty)
                    Padding(
                      padding: EdgeInsets.fromLTRB(40, 50, 40, 0),
                      child: Column(
                        children: [
                          Text(
                            'Nenhuma fonte ligada para buscar.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 14,
                              height: 1.5,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          TextButton(
                            onPressed: () => Navigator.push(
                              context,
                              MaterialPageRoute<void>(
                                builder: (_) => const SourcesPage(),
                              ),
                            ),
                            child: Text('Abrir Fontes'),
                          ),
                        ],
                      ),
                    )
                  else if (total == 0 && !failed)
                    Padding(
                      padding: EdgeInsets.fromLTRB(40, 50, 40, 0),
                      child: Column(
                        children: [
                          Text(
                            'Nenhum resultado para “$_query”.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 14,
                              height: 1.5,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          TextButton(
                            onPressed: _clear,
                            child: Text('Limpar busca'),
                          ),
                        ],
                      ),
                    ),
                  for (final g in results) ...[
                    // Com uma fonte só, o selo em cada resultado já diz de onde veio.
                    if (results.length > 1)
                      GroupTitle(
                        g.source.name.toUpperCase(),
                        trailing: g.error != null
                            ? null
                            : '${g.results.length}',
                      ),
                    if (g.error != null) _failure(g),
                    for (final r in g.results) _result(r, g.source.name),
                  ],
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
