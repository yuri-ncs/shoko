import 'dart:convert';

import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'checker.dart';
import 'gaps.dart' show detectGapsKey;
import 'main.dart' show db;
import 'settings_widgets.dart';
import 'shell.dart' show libraryChanged;
import 'shelves.dart';
import 'theme.dart';
import 'translation_settings.dart';
import 'translator.dart';

// Chaves dos ajustes novos do leitor e da biblioteca.
const readerFollowAppKey = 'reader_follow_app',
    readerMarginKey =
        'reader_margin', // 0 estreita, 1 média, 2 larga
    readerJustifyKey = 'reader_justify',
    readerProgressKey =
        'reader_progress', // ligado por padrão
    readerLineKey = 'line_height',
    readerModeKey =
        'reader_mode', // '0' rolagem, '1' páginas
    readerHoldOriginalKey = 'reader_hold_original'; // ligado por padrão
const libLayoutKey =
        'lib_layout', // 0 grade, 1 compacta, 2 lista
    libColsKey = 'lib_cols',
    libBadgeKey =
        'lib_badge', // ligado por padrão
    libTypeKey =
        'lib_type', // ligado por padrão
    libSortKey = 'lib_sort',
    addShelfKey = 'add_shelf'; // 'ask' ou o nome da categoria

/// Margens laterais do texto no leitor, por [readerMarginKey].
const readerMargins = [18.0, 28.0, 38.0];

const librarySorts = [
  'Última leitura',
  'Não lidos primeiro',
  'Título (A–Z)',
  'Adicionados recentemente',
  'Progresso',
];

Widget _page(String title, List<Widget> children) => Scaffold(
  body: SafeArea(
    child: ListView(
      padding: const EdgeInsets.only(bottom: 44),
      children: [PageHeader(title, size: 32), ...children],
    ),
  ),
);

/// Tela 44: padrões do leitor de novel, com prévia ao vivo.
class NovelReaderSettingsPage extends StatefulWidget {
  const NovelReaderSettingsPage({super.key});

  @override
  State<NovelReaderSettingsPage> createState() => _NovelReaderSettingsState();
}

class _NovelReaderSettingsState extends State<NovelReaderSettingsPage>
    with Prefs {
  @override
  List<String> get prefKeys => const [
    readerThemeKey,
    readerFollowAppKey,
    readerSerifKey,
    readerFontKey,
    readerLineKey,
    readerMarginKey,
    readerJustifyKey,
    keepScreenOnKey,
    readerProgressKey,
    readerModeKey,
    readerHoldOriginalKey,
    autoTranslateKey,
    translatorKey,
  ];

  @override
  Widget build(BuildContext context) {
    final follow = isOn(readerFollowAppKey);
    var theme = readerPalettes.indexWhere(
      (p) => p.label == pref(readerThemeKey, 'Escuro'),
    );
    if (theme < 0) theme = 2;
    final shown = follow ? (palette.light ? 0 : 2) : theme;
    final serif = isOn(readerSerifKey, fallback: true);
    final size = (double.tryParse(pref(readerFontKey, '18')) ?? 18).clamp(
      14.0,
      26.0,
    );
    final lineValue = double.tryParse(pref(readerLineKey, '')) ?? 1.7;
    final line = [0, 1, 2].reduce(
      (a, b) =>
          (readerLineHeights[a] - lineValue).abs() <=
              (readerLineHeights[b] - lineValue).abs()
          ? a
          : b,
    );
    final margin = (int.tryParse(pref(readerMarginKey, '1')) ?? 1).clamp(0, 2);
    final justify = isOn(readerJustifyKey);
    final translator = pref(translatorKey, 'off');
    final pv = readerPalettes[shown];
    return _page('Leitor de novel', [
      AnimatedContainer(
        duration: const Duration(milliseconds: 300),
        margin: const EdgeInsets.fromLTRB(16, 14, 16, 0),
        padding: EdgeInsets.symmetric(
          vertical: 16,
          horizontal: const [12.0, 22.0, 34.0][margin],
        ),
        decoration: BoxDecoration(
          color: pv.bg,
          borderRadius: BorderRadius.circular(18),
        ),
        child: ExcludeSemantics(
          child: Text(
            'A água tinha baixado durante a noite, e pela primeira vez em semanas Ilse conseguiu ver o piso de mármore da Ala Norte.',
            textAlign: justify ? TextAlign.justify : TextAlign.start,
            style: readerTextStyle(serif: serif).copyWith(
              fontSize: size,
              height: readerLineHeights[line],
              color: pv.fg,
            ),
          ),
        ),
      ),
      const GroupTitle('TEMA'),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          spacing: 10,
          children: [
            for (final (i, p) in readerPalettes.indexed)
              Expanded(
                child: Semantics(
                  button: true,
                  selected: i == theme,
                  label: 'Tema ${p.label}',
                  child: Press(
                    child: GestureDetector(
                      onTap: () => setPref(readerThemeKey, p.label),
                      child: AnimatedOpacity(
                        duration: const Duration(milliseconds: 200),
                        opacity: 1,
                        child: Container(
                          height: 60,
                          decoration: BoxDecoration(
                            color: p.bg,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: i == theme ? accent : palette.ink(.15),
                              width: i == theme ? 2 : 1,
                            ),
                          ),
                          child: ExcludeSemantics(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  'Aa',
                                  style: GoogleFonts.instrumentSerif(
                                    fontSize: 22,
                                    height: 1,
                                    color: p.fg,
                                  ),
                                ),
                                Text(
                                  p.label,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: p.fg,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
      const SizedBox(height: 10),
      GroupCard(
        children: [
          SettingRow(
            Symbols.contrast_rounded,
            'Seguir o tema do app',
            subtitle: 'Ignora o tema acima',
            toggle: follow,
            onToggle: (v) => setPref(readerFollowAppKey, v ? '1' : '0'),
          ),
        ],
      ),
      const GroupTitle('TEXTO'),
      GroupCard(
        children: [
          SegRow(
            Symbols.text_fields_rounded,
            'Fonte',
            const ['Serifada', 'Sem serifa'],
            serif ? 0 : 1,
            (i) => setPref(readerSerifKey, i == 0 ? '1' : '0'),
          ),
          Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.fromLTRB(16, 8, 14, 8),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: palette.ink(.05))),
            ),
            child: Row(
              children: [
                Icon(Symbols.format_size_rounded, color: shokoSoft),
                const SizedBox(width: 14),
                const Expanded(
                  child: Text('Tamanho', style: TextStyle(fontSize: 15)),
                ),
                Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: palette.ink(.2)),
                  ),
                  child: Row(
                    children: [
                      _step('Diminuir a letra', 13, size > 14, size - 2),
                      SizedBox(
                        width: 28,
                        child: Text(
                          '${size.round()}',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      _step('Aumentar a letra', 19, size < 26, size + 2),
                    ],
                  ),
                ),
              ],
            ),
          ),
          SegRow(
            Symbols.format_line_spacing_rounded,
            'Espaçamento',
            const ['Compacto', 'Normal', 'Amplo'],
            line,
            (i) => setPref(readerLineKey, '${readerLineHeights[i]}'),
          ),
          SegRow(
            Symbols.width_normal_rounded,
            'Margens',
            const ['Estreita', 'Média', 'Larga'],
            margin,
            (i) => setPref(readerMarginKey, '$i'),
          ),
          SettingRow(
            Symbols.format_align_justify_rounded,
            'Justificar texto',
            toggle: justify,
            onToggle: (v) => setPref(readerJustifyKey, v ? '1' : '0'),
          ),
        ],
      ),
      const GroupTitle('LEITURA'),
      GroupCard(
        children: [
          SegRow(
            Symbols.swipe_vertical_rounded,
            'Modo',
            const ['Rolagem', 'Páginas'],
            isOn(readerModeKey) ? 1 : 0,
            (i) => setPref(readerModeKey, '$i'),
          ),
          SettingRow(
            Symbols.light_mode_rounded,
            'Manter tela ligada',
            toggle: isOn(keepScreenOnKey, fallback: true),
            onToggle: (v) => setPref(keepScreenOnKey, v ? '1' : '0'),
          ),
          SettingRow(
            Symbols.percent_rounded,
            'Mostrar progresso',
            toggle: isOn(readerProgressKey, fallback: true),
            onToggle: (v) => setPref(readerProgressKey, v ? '1' : '0'),
          ),
        ],
      ),
      const SettingNote(
        'Em Páginas, tocar no lado direito do texto avança uma tela; no esquerdo, volta.',
      ),
      const GroupTitle('TRADUÇÃO'),
      GroupCard(
        children: [
          SettingRow(
            Symbols.g_translate_rounded,
            'Tradutor',
            value:
                const {'device': 'No aparelho', 'ai': 'Por IA'}[translator] ??
                'Desligado',
            onTap: () async {
              await showTranslationSettings(context);
              await loadPrefs();
            },
          ),
          SettingRow(
            Symbols.touch_app_rounded,
            'Segurar para ver o original',
            toggle: isOn(readerHoldOriginalKey, fallback: true),
            onToggle: (v) => setPref(readerHoldOriginalKey, v ? '1' : '0'),
          ),
        ],
      ),
      const SettingNote(
        'Traduz do inglês para o português. O original fica guardado; no leitor dá para alternar.',
      ),
    ]);
  }

  Widget _step(String tip, double glyph, bool enabled, double next) =>
      Semantics(
        button: true,
        label: tip,
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: enabled
              ? () => setPref(readerFontKey, '${next.round()}')
              : null,
          child: SizedBox(
            width: 44,
            height: 38,
            child: Center(
              child: ExcludeSemantics(
                child: Text(
                  'A',
                  style: TextStyle(
                    fontSize: glyph,
                    fontWeight: FontWeight.w600,
                    color: enabled ? null : shokoFaint,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}

/// Tela 45: atualização automática e exibição da biblioteca.
class LibrarySettingsPage extends StatefulWidget {
  const LibrarySettingsPage({super.key});

  @override
  State<LibrarySettingsPage> createState() => _LibrarySettingsState();
}

class _LibrarySettingsState extends State<LibrarySettingsPage> with Prefs {
  static const _every = ['0', '1', '3', '12', '24'];
  static const _cells = [
    Color(0xFF8A4A3C),
    Color(0xFF3F6E8C),
    Color(0xFF8C7340),
    Color(0xFF4A7A5E),
  ];
  List<String> _shelves = defaultShelves;

  @override
  List<String> get prefKeys => const [
    checkEveryKey,
    detectGapsKey,
    checkWifiKey,
    checkReadingOnlyKey,
    checkSkipDoneKey,
    libLayoutKey,
    libColsKey,
    libBadgeKey,
    libTypeKey,
    libSortKey,
    addShelfKey,
  ];

  @override
  void initState() {
    super.initState();
    loadShelves(db).then((s) {
      if (mounted) setState(() => _shelves = s);
    });
  }

  /// Ajustes da checagem em segundo plano: grava e reagenda.
  Future<void> _check(String key, String value) async {
    await setPref(key, value);
    await scheduleDaily(db, changed: true);
  }

  /// Ajustes de exibição: grava e avisa a Biblioteca.
  Future<void> _show(String key, String value) async {
    await setPref(key, value);
    libraryChanged.value++;
  }

  @override
  Widget build(BuildContext context) {
    final every = _every
        .indexOf(pref(checkEveryKey, '$defaultCheckHours'))
        .clamp(0, _every.length - 1);
    final layout = (int.tryParse(pref(libLayoutKey, '0')) ?? 0).clamp(0, 2);
    final cols = (int.tryParse(pref(libColsKey, '3')) ?? 3).clamp(2, 4);
    final sort = (int.tryParse(pref(libSortKey, '0')) ?? 0).clamp(
      0,
      librarySorts.length - 1,
    );
    final addTo = pref(addShelfKey, 'Lendo');
    final shown = cols + (layout == 1 ? 1 : 0);
    return _page('Biblioteca', [
      const GroupTitle('ATUALIZAÇÃO'),
      GroupCard(
        children: [
          SegRow(
            Symbols.update_rounded,
            'Automática',
            const ['Não', '1 h', '3 h', '12 h', '24 h'],
            every,
            (i) => _check(checkEveryKey, _every[i]),
          ),
          SettingRow(
            Symbols.wifi_rounded,
            'Só no Wi-Fi',
            toggle: isOn(checkWifiKey),
            onToggle: (v) => _check(checkWifiKey, v ? '1' : '0'),
          ),
          SettingRow(
            Symbols.bookmark_rounded,
            'Só a categoria Lendo',
            toggle: isOn(checkReadingOnlyKey),
            onToggle: (v) => setPref(checkReadingOnlyKey, v ? '1' : '0'),
          ),
          SettingRow(
            Symbols.done_all_rounded,
            'Pular obras concluídas',
            toggle: isOn(checkSkipDoneKey, fallback: true),
            onToggle: (v) => setPref(checkSkipDoneKey, v ? '1' : '0'),
          ),
          SettingRow(
            Symbols.report_rounded,
            'Detectar capítulos faltando',
            subtitle: 'Avisa quando a numeração pula',
            toggle: isOn(detectGapsKey),
            onToggle: (v) => setPref(detectGapsKey, v ? '1' : '0'),
          ),
        ],
      ),
      const GroupTitle('EXIBIÇÃO'),
      GroupCard(
        children: [
          SegRow(
            Symbols.grid_view_rounded,
            'Layout',
            const ['Grade', 'Compacta', 'Lista'],
            layout,
            (i) => _show(libLayoutKey, '$i'),
          ),
          if (layout < 2) ...[
            SegRow(
              Symbols.view_column_rounded,
              'Colunas',
              const ['2', '3', '4'],
              cols - 2,
              (i) => _show(libColsKey, '${i + 2}'),
            ),
            _preview(
              GridView.count(
                crossAxisCount: shown,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 6,
                crossAxisSpacing: 6,
                childAspectRatio: 2 / 3,
                children: [
                  for (var i = 0; i < shown * 2; i++)
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: _cells[i % 4],
                        borderRadius: BorderRadius.circular(5),
                      ),
                    ),
                ],
              ),
            ),
          ] else
            _preview(
              Column(
                spacing: 8,
                children: [
                  for (var i = 0; i < 3; i++)
                    Row(
                      children: [
                        Container(
                          width: 28,
                          height: 40,
                          decoration: BoxDecoration(
                            color: _cells[i],
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Container(
                            height: 9,
                            decoration: BoxDecoration(
                              color: palette.ink(.14),
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          SettingRow(
            Symbols.counter_1_rounded,
            'Contador de não lidos',
            toggle: isOn(libBadgeKey, fallback: true),
            onToggle: (v) => _show(libBadgeKey, v ? '1' : '0'),
          ),
          SettingRow(
            Symbols.sell_rounded,
            'Mostrar tipo na capa',
            subtitle: 'NOVEL…',
            toggle: isOn(libTypeKey, fallback: true),
            onToggle: (v) => _show(libTypeKey, v ? '1' : '0'),
          ),
          SettingRow(
            Symbols.sort_rounded,
            'Ordenar por',
            value: librarySorts[sort],
            onTap: () async {
              final i = await pickOption(
                context,
                'Ordenar por',
                librarySorts,
                sort,
              );
              if (i != null) await _show(libSortKey, '$i');
            },
          ),
        ],
      ),
      const GroupTitle('CATEGORIAS'),
      GroupCard(
        children: [
          SettingRow(
            Symbols.add_box_rounded,
            'Ao adicionar uma obra',
            value: addTo == 'ask' ? 'Perguntar sempre' : addTo,
            onTap: () async {
              final options = ['Perguntar sempre', ..._shelves];
              final i = await pickOption(
                context,
                'Ao adicionar uma obra',
                options,
                addTo == 'ask' ? 0 : options.indexOf(addTo),
              );
              if (i != null) {
                await setPref(addShelfKey, i == 0 ? 'ask' : options[i]);
              }
            },
          ),
          SettingRow(
            Symbols.label_rounded,
            'Gerenciar categorias',
            onTap: () async {
              await Navigator.push(
                context,
                MaterialPageRoute<void>(builder: (_) => const CategoriesPage()),
              );
              final shelves = await loadShelves(db);
              if (mounted) setState(() => _shelves = shelves);
            },
          ),
        ],
      ),
    ]);
  }

  Widget _preview(Widget child) => Container(
    padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
    decoration: BoxDecoration(
      border: Border(bottom: BorderSide(color: palette.ink(.05))),
    ),
    child: ExcludeSemantics(child: child),
  );
}

/// Tela 46: criar, reordenar, renomear e apagar categorias.
class CategoriesPage extends StatefulWidget {
  const CategoriesPage({super.key});

  @override
  State<CategoriesPage> createState() => _CategoriesState();
}

class _CategoriesState extends State<CategoriesPage> {
  List<String> _custom = [];
  Map<String, int> _counts = {};
  Set<String> _hidden = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final all = await loadShelves(db);
    final counts = await db.shelfCounts();
    final hidden = await loadHiddenShelves(db);
    if (!mounted) return;
    setState(() {
      _custom = all.skip(defaultShelves.length).toList();
      _counts = counts;
      _hidden = hidden;
    });
  }

  Future<void> _save(List<String> names) async {
    await saveCustomShelves(db, names);
    libraryChanged.value++;
    await _load();
  }

  Future<void> _add() async {
    final name = await askName(context, 'Nova categoria');
    if (name == null) return;
    if (!await addShelf(db, name) && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Nome vazio ou já usado')));
    }
    libraryChanged.value++;
    await _load();
  }

  Future<void> _rename(String old) async {
    final name = (await askName(context, 'Renomear', initial: old))?.trim();
    if (name == null || name.isEmpty || name == old) return;
    if ([
      ...defaultShelves,
      ..._custom,
    ].any((s) => s.toLowerCase() == name.toLowerCase())) {
      return;
    }
    await db.moveShelf(old, name);
    if (_hidden.contains(old)) {
      await setShelfHidden(db, old, false);
      await setShelfHidden(db, name, true);
    }
    await _save([for (final s in _custom) s == old ? name : s]);
  }

  /// Apagar a categoria não apaga as obras: elas voltam para "Lendo".
  Future<void> _delete(String name) async {
    await db.moveShelf(name, defaultShelves.first);
    await setShelfHidden(db, name, false);
    await _save(_custom.where((s) => s != name).toList());
  }

  Widget _row(String name, {int? index}) {
    final count = _counts[name] ?? 0;
    return Container(
      key: ValueKey(name),
      constraints: const BoxConstraints(minHeight: 56),
      padding: const EdgeInsets.fromLTRB(8, 8, 14, 8),
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border(bottom: BorderSide(color: palette.ink(.05))),
      ),
      child: Row(
        children: [
          if (index == null)
            Icon(Symbols.drag_indicator_rounded, size: 20, color: shokoFaint)
          else
            ReorderableDragStartListener(
              index: index,
              child: Semantics(
                label: 'Arrastar $name',
                child: Icon(
                  Symbols.drag_indicator_rounded,
                  size: 20,
                  color: shokoFaint,
                ),
              ),
            ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 15),
                      ),
                    ),
                    if (_hidden.contains(name)) ...[
                      const SizedBox(width: 6),
                      Icon(
                        Symbols.lock_rounded,
                        size: 15,
                        color: accent,
                        semanticLabel: 'oculta',
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  '$count ${count == 1 ? 'obra' : 'obras'}',
                  style: TextStyle(fontSize: 12.5, color: palette.muted),
                ),
              ],
            ),
          ),
          if (index == null)
            Text('fixa', style: TextStyle(fontSize: 11.5, color: shokoDim))
          else ...[
            IconButton(
              icon: Icon(Symbols.edit_rounded, size: 20, color: palette.muted),
              tooltip: 'Renomear $name',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 40, height: 40),
              onPressed: () => _rename(name),
            ),
            IconButton(
              icon: Icon(Symbols.delete_rounded, size: 20, color: shokoDanger),
              tooltip: 'Apagar $name',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 40, height: 40),
              onPressed: () => _delete(name),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => _page('Categorias', [
    const GroupTitle('SUAS CATEGORIAS', trailing: 'arraste para reordenar'),
    GroupCard(
      children: [
        for (final s in defaultShelves) _row(s),
        ReorderableListView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          onReorderItem: (from, to) {
            final list = [..._custom];
            list.insert(to, list.removeAt(from));
            setState(() => _custom = list);
            _save(list);
          },
          children: [for (final (i, s) in _custom.indexed) _row(s, index: i)],
        ),
        InkWell(
          onTap: _add,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Icon(Symbols.add_circle_rounded, color: accentText),
                const SizedBox(width: 12),
                Text(
                  'Nova categoria',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: accentText,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
    const SettingNote(
      'Lendo, Planejo e Concluídos são fixas. Apagar uma categoria não apaga as obras — elas voltam para “Lendo”. Categorias com cadeado só aparecem depois do PIN.',
    ),
  ]);
}

/// Tela 47: rede e downloads automáticos.
/// Simultâneos, qualidade, pasta e formato são de mangá: novels guardam só texto.
class DownloadSettingsPage extends StatefulWidget {
  const DownloadSettingsPage({super.key});

  @override
  State<DownloadSettingsPage> createState() => _DownloadSettingsState();
}

class _DownloadSettingsState extends State<DownloadSettingsPage> with Prefs {
  static const _next = ['0', '2', '5', '10'];
  List<String> _shelves = defaultShelves;

  @override
  List<String> get prefKeys => const [
    wifiOnlyKey,
    downloadNextKey,
    downloadShelvesKey,
    autoDeleteReadKey,
  ];

  @override
  void initState() {
    super.initState();
    loadShelves(db).then((s) {
      if (mounted) setState(() => _shelves = s);
    });
  }

  @override
  Widget build(BuildContext context) {
    final next = _next
        .indexOf(pref(downloadNextKey, '10'))
        .clamp(0, _next.length - 1);
    final raw = prefs[downloadShelvesKey];
    final chosen = raw == null
        ? _shelves.toSet()
        : (jsonDecode(raw) as List).cast<String>().toSet();
    return _page('Downloads', [
      const GroupTitle('GERAL'),
      GroupCard(
        children: [
          SettingRow(
            Symbols.wifi_rounded,
            'Só no Wi-Fi',
            toggle: isOn(wifiOnlyKey),
            onToggle: (v) => setPref(wifiOnlyKey, v ? '1' : '0'),
          ),
        ],
      ),
      const GroupTitle('AUTOMÁTICO'),
      GroupCard(
        children: [
          SegRow(
            Symbols.fast_forward_rounded,
            'Baixar próximos',
            const ['Não', '2', '5', '10'],
            next,
            (i) => setPref(downloadNextKey, _next[i]),
          ),
          SettingRow(
            Symbols.new_releases_rounded,
            'Baixar capítulos novos de',
            value: chosen.isEmpty
                ? 'Nenhuma'
                : chosen.length == _shelves.length
                ? 'Todas'
                : _shelves.where(chosen.contains).join(', '),
            onTap: () async {
              final picked = await pickMany(
                context,
                'Baixar capítulos novos de',
                _shelves,
                chosen,
              );
              if (picked != null) {
                await setPref(downloadShelvesKey, jsonEncode(picked.toList()));
              }
            },
          ),
          SettingRow(
            Symbols.auto_delete_rounded,
            'Apagar depois de ler',
            subtitle: 'Libera espaço ao abrir o capítulo seguinte',
            toggle: isOn(autoDeleteReadKey),
            onToggle: (v) => setPref(autoDeleteReadKey, v ? '1' : '0'),
          ),
        ],
      ),
      const SettingNote(
        'Quando sai capítulo novo, o Shoko já baixa os próximos a partir de onde você parou.',
      ),
    ]);
  }
}
