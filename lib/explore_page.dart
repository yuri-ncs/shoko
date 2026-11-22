import 'dart:convert';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'freewebnovel.dart';
import 'source.dart';
import 'sources.dart';
import 'library_page.dart' show coverImage;
import 'main.dart' show db;
import 'models.dart';
import 'permission_sheet.dart';
import 'shell.dart' show libraryChanged, shellTab;
import 'settings_pages.dart';
import 'settings_widgets.dart';
import 'shelves.dart';
import 'theme.dart';
import 'verify_page.dart';

const _recentKey = 'recent_searches';

/// Aba Explorar (telas 04 e 05): busca por nome ou link e buscas recentes.
/// Catálogo, gêneros, populares e filtros dependem de fontes que o app ainda não tem.
class ExplorePage extends StatefulWidget {
  const ExplorePage({super.key});

  @override
  State<ExplorePage> createState() => _ExplorePageState();
}

class _ExplorePageState extends State<ExplorePage> {
  final _text = TextEditingController();
  bool _busy = false;
  String _query = '';
  List<SearchResult>? _results;
  List<String> _recent = [];

  @override
  void initState() {
    super.initState();
    _loadRecent();
  }

  @override
  void dispose() {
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
  }) async {
    setState(() => _busy = true);
    try {
      await action();
    } on Exception catch (e) {
      if (e is! FetchException && e is! ParseException) rethrow;
      if (!mounted) return;
      if (e is FetchException &&
          e.blocked &&
          !retried &&
          await verifySite(context)) {
        return _run(action, retried: true);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Não deu para carregar.'),
          action: SnackBarAction(
            label: 'Tentar de novo',
            onPressed: () => _run(action),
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
        final results = await sourceRegistry
            .byId(builtinSourceId)!
            .search(input);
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

  void _add(String slug, {String source = builtinSourceId}) => _run(() async {
    final src = sourceRegistry.byId(source);
    if (src == null) throw SourceMissing(source);
    final info = await src.novel(slug);
    final chapters = await src.chapters(slug);
    final id = await db.addNovel(
      info,
      chapters,
      DateTime.now(),
      source: source,
    );
    final image = await src.cover(info.coverUrl);
    if (image != null) await db.saveCover(id, image);
    // "Ao adicionar uma obra": categoria fixa ou perguntar a cada vez.
    var shelf = await db.getSetting(addShelfKey) ?? 'Lendo';
    if (shelf == 'ask' && mounted) {
      final shelves = await loadShelves(db);
      if (!mounted) return;
      final i = await pickOption(context, 'Adicionar em', shelves, 0);
      shelf = shelves[i ?? 0];
    }
    if (shelf != 'Lendo' && shelf != 'ask') await db.setShelf([id], shelf);
    libraryChanged.value++;
    if (!mounted) return;
    _clear();
    shellTab.value = 1;
    await maybeAskNotifications(context);
  });

  Widget _result(SearchResult r) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: _busy ? null : () => _add(r.slug),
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
                child: coverImage(r.coverUrl),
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
                      'freewebnovel',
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
            SizedBox(
              width: 40,
              height: 40,
              child: Icon(
                Symbols.bookmark_add_rounded,
                color: scheme.onSurfaceVariant,
                semanticLabel: 'Adicionar à biblioteca',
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
    final results = _results;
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
                ] else ...[
                  Padding(
                    padding: EdgeInsets.fromLTRB(22, 16, 22, 4),
                    child: Text(
                      '${results.length} ${results.length == 1 ? 'resultado' : 'resultados'}',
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
                  for (final r in results) _result(r),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
