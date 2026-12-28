import 'dart:convert';

import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'checker.dart';
import 'gaps.dart' show detectGapsKey;
import 'l10n.dart';
import 'main.dart' show db;
import 'manga_settings.dart';
import 'settings_widgets.dart';
import 'shell.dart' show libraryChanged;
import 'shelves.dart';
import 'theme.dart';
import 'translation_settings.dart';
import 'translator.dart';

// Keys for the new reader and library settings.
const readerFollowAppKey = 'reader_follow_app', readerMarginKey = 'reader_margin', // 0 narrow, 1 medium, 2 wide
readerJustifyKey = 'reader_justify', readerProgressKey = 'reader_progress', // on by default
readerLineKey = 'line_height', readerModeKey = 'reader_mode', // '0' scroll, '1' pages
readerHoldOriginalKey = 'reader_hold_original', // on by default
readerVolumeKeysKey = 'reader_volume_keys', // on by default; only acts in Pages
readerParagraphKey = 'reader_paragraph', // space between paragraphs: 0, 1 (default), 2
readerIndentKey = 'reader_indent', // first-line indent: 0 (default), 1, 2
readerScrollSpeedKey = 'reader_scroll_speed', // auto-scroll, index into readerScrollSpeeds
readerBrightnessKey = 'reader_brightness', // 0.01 to 1; absent: the system's own
readerWarmthKey = 'reader_warmth', // warm light, 0 (off) to 1
chaptersDescKey = 'chapters_desc'; // chapter list order; newest first by default
const libLayoutKey =
        'lib_layout', // 0 grid, 1 compact, 2 list
    libColsKey = 'lib_cols',
    libBadgeKey =
        'lib_badge', // on by default
    libTypeKey =
        'lib_type', // on by default
    libSortKey = 'lib_sort',
    addShelfKey = 'add_shelf'; // 'ask' or the category name

/// Side margins of the text in the reader, by [readerMarginKey].
const readerMargins = [18.0, 28.0, 38.0];

/// One paragraph of a chapter. The first-line indent is a gap before the
/// first word, not spaces: copying the text brings none along.
class ReaderParagraph extends StatelessWidget {
  final String text;
  final TextStyle style;
  final double indent;
  final bool justify;
  const ReaderParagraph(
    this.text, {
    super.key,
    required this.style,
    this.indent = 0,
    this.justify = false,
  });

  @override
  Widget build(BuildContext context) => Text.rich(
    TextSpan(
      children: [
        if (indent > 0) WidgetSpan(child: SizedBox(width: indent)),
        TextSpan(text: text),
      ],
    ),
    style: style,
    textAlign: justify ? TextAlign.justify : TextAlign.start,
  );
}

/// Space after each paragraph, in font sizes, by [readerParagraphKey].
const readerParagraphGaps = [.4, .9, 1.5];

/// First-line indent, in font sizes, by [readerIndentKey].
const readerIndents = [0.0, 1.2, 2.4];

/// Auto-scroll speeds, in lines of text per minute, by [readerScrollSpeedKey]:
/// the same reading pace whatever the font size or spacing.
const readerScrollSpeeds = [8, 12, 16, 20, 25, 30, 40];

/// The colors offered for the owner's reader theme, background and text alike.
/// Named, so a screen reader can say which one is chosen.
const readerColorChoices = [
  ('White', Color(0xFFFFFFFF)),
  ('Paper', Color(0xFFF6F3ED)),
  ('Sepia', Color(0xFFEFE3CB)),
  ('Mint', Color(0xFFDDEBDF)),
  ('Ice', Color(0xFFD5E0E2)),
  ('Amber', Color(0xFFFFC66D)),
  ('Gray', Color(0xFF8A8A8A)),
  ('Slate', Color(0xFF2F3B45)),
  ('Deep teal', Color(0xFF1D2A2E)),
  ('Navy', Color(0xFF1B2333)),
  ('Forest', Color(0xFF14241A)),
  ('Coffee', Color(0xFF3A2E21)),
  ('Charcoal', Color(0xFF222222)),
  ('Black', Color(0xFF000000)),
];

/// The owner's reader theme: picks its background and text colors, showing
/// the text on them and warning when the pair is hard to read. Saves as it
/// goes.
Future<void> editMineColors(BuildContext context) async {
  final mine = readerThemes(
    await db.getSetting(readerMineBgKey),
    await db.getSetting(readerMineFgKey),
  ).last;
  var bg = mine.bg, fg = mine.fg;
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    sheetAnimationStyle: shokoSheetMotion,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: palette.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheet) {
        final ratio = contrastRatio(bg, fg);
        Widget swatches(Color chosen, String key, void Function(Color) pick) =>
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final (name, color) in readerColorChoices)
                  Semantics(
                    button: true,
                    selected: color == chosen,
                    label: t(name),
                    child: GestureDetector(
                      onTap: () {
                        setSheet(() => pick(color));
                        db.setSetting(key, '${color.toARGB32()}');
                      },
                      child: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: color == chosen ? accent : palette.ink(.2),
                            width: color == chosen ? 3 : 1,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            22,
            18,
            22,
            24 + MediaQuery.paddingOf(ctx).bottom,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(t('Your colors'), style: sectionTitle()),
              const SizedBox(height: 14),
              ExcludeSemantics(
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: bg,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: palette.ink(.12)),
                  ),
                  child: Text(
                    t(
                      'The water had gone down during the night, and for the first time in weeks Ilse could see the marble floor of the North Wing.',
                    ),
                    style: readerTextStyle(
                      '1',
                    ).copyWith(fontSize: 16, height: 1.6, color: fg),
                  ),
                ),
              ),
              if (ratio < 4.5) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    Icon(Symbols.warning_rounded, size: 18, color: shokoDanger),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        t('Low contrast: hard to read'),
                        style: TextStyle(fontSize: 13, color: shokoDanger),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 18),
              Kicker(t('BACKGROUND')),
              const SizedBox(height: 10),
              swatches(bg, readerMineBgKey, (c) => bg = c),
              const SizedBox(height: 18),
              Kicker(t('TEXT')),
              const SizedBox(height: 10),
              swatches(fg, readerMineFgKey, (c) => fg = c),
            ],
          ),
        );
      },
    ),
  );
}

const librarySorts = [
  'Last read',
  'Unread first',
  'Title (A–Z)',
  'Recently added',
  'Progress',
  'Recently updated',
];

Widget _page(String title, List<Widget> children) => Scaffold(
  body: SafeArea(
    child: ListView(
      padding: const EdgeInsets.only(bottom: 44),
      children: [PageHeader(title, size: 32), ...children],
    ),
  ),
);

/// How chapters made of pictures are read.
class MangaReaderSettingsPage extends StatefulWidget {
  const MangaReaderSettingsPage({super.key});

  @override
  State<MangaReaderSettingsPage> createState() => _MangaReaderSettingsState();
}

class _MangaReaderSettingsState extends State<MangaReaderSettingsPage>
    with Prefs {
  @override
  List<String> get prefKeys => mangaReaderKeys;

  @override
  Widget build(BuildContext context) {
    final paged = isOn(mangaModeKey);
    return _page(t('Manga reader'), [
      GroupTitle(t('MODE')),
      GroupCard(
        children: [
          SegRow(
            Symbols.view_day_rounded,
            t('Reading mode'),
            [t('Strip'), t('Pages')],
            paged ? 1 : 0,
            (i) => setPref(mangaModeKey, '$i'),
          ),
          if (paged) ...[
            SegRow(
              Symbols.swap_horiz_rounded,
              t('Direction'),
              [t('Right to left'), t('Left to right')],
              isOn(mangaRtlKey, fallback: true) ? 0 : 1,
              (i) => setPref(mangaRtlKey, i == 0 ? '1' : '0'),
            ),
            SettingRow(
              Symbols.chrome_reader_mode_rounded,
              t('Two-page spreads'),
              subtitle: t('Use two pages in landscape or on tablets.'),
              toggle: isOn(mangaSpreadsKey),
              onToggle: (v) => setPref(mangaSpreadsKey, v ? '1' : '0'),
            ),
            SettingRow(
              Symbols.touch_app_rounded,
              t('Tap the sides to turn pages'),
              toggle: isOn(mangaTapsKey, fallback: true),
              onToggle: (v) => setPref(mangaTapsKey, v ? '1' : '0'),
            ),
          ],
        ],
      ),
      SettingNote(
        paged
            ? t(
                'Pinch to zoom and drag to look around. Tap the middle to hide or show the bars.',
              )
            : t(
                'The pages one under the other, for webtoons and long chapters. Pinch to zoom.',
              ),
      ),
      GroupTitle(t('IMAGE ADJUSTMENTS')),
      MangaImageControls(
        settings: MangaImageSettings.fromPrefs(prefs),
        onChanged: (key, value, persist) {
          if (persist) {
            setPref(key, value);
          } else {
            setState(() => prefs[key] = value);
          }
        },
      ),
    ]);
  }
}

/// Screen 44: novel reader defaults, with a live preview.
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
    readerVolumeKeysKey,
    translateToKey,
    autoTranslateKey,
    translatorKey,
    readerMineBgKey,
    readerMineFgKey,
    readerParagraphKey,
    readerIndentKey,
    autoAdvanceKey,
  ];

  @override
  Widget build(BuildContext context) {
    final follow = isOn(readerFollowAppKey);
    final themes = readerThemes(prefs[readerMineBgKey], prefs[readerMineFgKey]);
    var theme = themes.indexWhere(
      (p) => p.label == pref(readerThemeKey, 'Dark'),
    );
    if (theme < 0) theme = 2;
    final shown = follow ? (palette.light ? 0 : 2) : theme;
    final gap = (int.tryParse(pref(readerParagraphKey, '1')) ?? 1).clamp(0, 2);
    final indent = (int.tryParse(pref(readerIndentKey, '0')) ?? 0).clamp(0, 2);
    final font = readerFontIds
        .indexOf(pref(readerSerifKey, '1'))
        .clamp(0, readerFontIds.length - 1);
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
    final pv = themes[shown];
    final style = readerTextStyle(
      readerFontIds[font],
    ).copyWith(fontSize: size, height: readerLineHeights[line], color: pv.fg);
    return _page(t('Novel reader'), [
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
          child: withoutAppTextSize(
            context,
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: size * readerParagraphGaps[gap],
              children: [
                for (final text in [
                  t(
                    'The water had gone down during the night, and for the first time in weeks Ilse could see the marble floor of the North Wing.',
                  ),
                  t('Someone had left a lamp burning by the stairs.'),
                ])
                  ReaderParagraph(
                    text,
                    style: style,
                    indent: size * readerIndents[indent],
                    justify: justify,
                  ),
              ],
            ),
          ),
        ),
      ),
      GroupTitle(t('THEME')),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          spacing: 10,
          children: [
            for (final (i, p) in themes.indexed)
              Expanded(
                child: Semantics(
                  button: true,
                  selected: i == theme,
                  label: t('{name} theme', {'name': p.name}),
                  child: Press(
                    child: GestureDetector(
                      // Tapping "Mine" once more opens its colors.
                      onTap: () => p.label == mineTheme && i == theme
                          ? _editMine()
                          : setPref(readerThemeKey, p.label),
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
                                  p.name,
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
          if (themes[theme].label == mineTheme && !follow)
            SettingRow(
              Symbols.palette_rounded,
              t('Your colors'),
              onTap: _editMine,
            ),
          SettingRow(
            Symbols.contrast_rounded,
            t('Follow the app theme'),
            subtitle: t('Ignores the theme above'),
            toggle: follow,
            onToggle: (v) => setPref(readerFollowAppKey, v ? '1' : '0'),
          ),
        ],
      ),
      GroupTitle(t('TEXT')),
      GroupCard(
        children: [
          SettingRow(
            Symbols.text_fields_rounded,
            t('Font'),
            value: readerFontNames[font],
            onTap: () async {
              final i = await pickOption(
                context,
                t('Font'),
                readerFontNames,
                font,
              );
              if (i != null) setPref(readerSerifKey, readerFontIds[i]);
            },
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
                Expanded(
                  child: Text(t('Size'), style: TextStyle(fontSize: 15)),
                ),
                Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: palette.ink(.2)),
                  ),
                  child: Row(
                    children: [
                      _step(
                        t('Make the text smaller'),
                        13,
                        size > 14,
                        size - 1,
                      ),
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
                      _step(t('Make the text larger'), 19, size < 26, size + 1),
                    ],
                  ),
                ),
              ],
            ),
          ),
          SegRow(
            Symbols.format_line_spacing_rounded,
            t('Spacing'),
            [t('Tight'), t('Normal'), t('Loose')],
            line,
            (i) => setPref(readerLineKey, '${readerLineHeights[i]}'),
          ),
          SegRow(
            Symbols.format_paragraph_rounded,
            t('Space between paragraphs'),
            [t('Tight'), t('Normal'), t('Loose')],
            gap,
            (i) => setPref(readerParagraphKey, '$i'),
          ),
          SegRow(
            Symbols.format_indent_increase_rounded,
            t('First-line indent'),
            [t('Off'), t('Short'), t('Long')],
            indent,
            (i) => setPref(readerIndentKey, '$i'),
          ),
          SegRow(
            Symbols.width_normal_rounded,
            t('Margins'),
            [t('Narrow'), t('Medium'), t('Wide')],
            margin,
            (i) => setPref(readerMarginKey, '$i'),
          ),
          SettingRow(
            Symbols.format_align_justify_rounded,
            t('Justify text'),
            toggle: justify,
            onToggle: (v) => setPref(readerJustifyKey, v ? '1' : '0'),
          ),
        ],
      ),
      GroupTitle(t('READING')),
      GroupCard(
        children: [
          SegRow(
            Symbols.swipe_vertical_rounded,
            t('Mode'),
            [t('Scroll'), t('Pages')],
            isOn(readerModeKey) ? 1 : 0,
            (i) => setPref(readerModeKey, '$i'),
          ),
          SettingRow(
            Symbols.fast_forward_rounded,
            t('Advance automatically at the end'),
            subtitle: t('Pulling up past the end opens the next chapter'),
            toggle: isOn(autoAdvanceKey, fallback: true),
            onToggle: (v) => setPref(autoAdvanceKey, v ? '1' : '0'),
          ),
          SettingRow(
            Symbols.light_mode_rounded,
            t('Keep screen on'),
            toggle: isOn(keepScreenOnKey, fallback: true),
            onToggle: (v) => setPref(keepScreenOnKey, v ? '1' : '0'),
          ),
          SettingRow(
            Symbols.percent_rounded,
            t('Show progress'),
            toggle: isOn(readerProgressKey, fallback: true),
            onToggle: (v) => setPref(readerProgressKey, v ? '1' : '0'),
          ),
          SettingRow(
            Symbols.volume_up_rounded,
            t('Volume buttons turn pages'),
            subtitle: t('In Pages mode'),
            toggle: isOn(readerVolumeKeysKey, fallback: true),
            onToggle: (v) => setPref(readerVolumeKeysKey, v ? '1' : '0'),
          ),
        ],
      ),
      SettingNote(
        t(
          'In Pages, tapping the right side of the text moves one screen forward; the left side, back. Tapping the middle hides or shows the bars.',
        ),
      ),
      GroupTitle(t('TRANSLATION')),
      GroupCard(
        children: [
          SettingRow(
            Symbols.g_translate_rounded,
            t('Translator'),
            value: switch (translator) {
              'device' => t('On device'),
              'ai' => t('By AI'),
              _ => t('Off'),
            },
            onTap: () async {
              await showTranslationSettings(context);
              await loadPrefs();
            },
          ),
          SettingRow(
            Symbols.touch_app_rounded,
            t('Hold to see the original'),
            toggle: isOn(readerHoldOriginalKey, fallback: true),
            onToggle: (v) => setPref(readerHoldOriginalKey, v ? '1' : '0'),
          ),
        ],
      ),
      SettingNote(
        t(
          'Translates from English to {language}. The original is kept; you can switch in the reader.',
          {'language': t(languageName(pref(translateToKey, 'pt')))},
        ),
      ),
    ]);
  }

  Future<void> _editMine() async {
    await editMineColors(context);
    await loadPrefs();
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

/// Screen 45: automatic updates and library display.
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

  /// Background check settings: saves and reschedules.
  Future<void> _check(String key, String value) async {
    await setPref(key, value);
    await scheduleDaily(db, changed: true);
  }

  /// Display settings: saves and notifies the Library.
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
    final addTo = pref(addShelfKey, readingShelf);
    final shown = cols + (layout == 1 ? 1 : 0);
    return _page(t('Library'), [
      GroupTitle(t('UPDATING')),
      GroupCard(
        children: [
          SegRow(
            Symbols.update_rounded,
            t('Automatically'),
            [t('No'), '1 h', '3 h', '12 h', '24 h'],
            every,
            (i) => _check(checkEveryKey, _every[i]),
          ),
          SettingRow(
            Symbols.wifi_rounded,
            t('Only on Wi-Fi'),
            toggle: isOn(checkWifiKey),
            onToggle: (v) => _check(checkWifiKey, v ? '1' : '0'),
          ),
          SettingRow(
            Symbols.bookmark_rounded,
            t('Only the Reading category'),
            toggle: isOn(checkReadingOnlyKey),
            onToggle: (v) => setPref(checkReadingOnlyKey, v ? '1' : '0'),
          ),
          SettingRow(
            Symbols.done_all_rounded,
            t('Skip finished novels'),
            toggle: isOn(checkSkipDoneKey, fallback: true),
            onToggle: (v) => setPref(checkSkipDoneKey, v ? '1' : '0'),
          ),
          SettingRow(
            Symbols.report_rounded,
            t('Detect missing chapters'),
            subtitle: t('Warns when the numbering skips'),
            toggle: isOn(detectGapsKey),
            onToggle: (v) => setPref(detectGapsKey, v ? '1' : '0'),
          ),
        ],
      ),
      GroupTitle(t('DISPLAY')),
      GroupCard(
        children: [
          SegRow(
            Symbols.grid_view_rounded,
            t('Layout'),
            [t('Grid'), t('Compact'), t('List')],
            layout,
            (i) => _show(libLayoutKey, '$i'),
          ),
          if (layout < 2) ...[
            SegRow(
              Symbols.view_column_rounded,
              t('Columns'),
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
            t('Unread counter'),
            toggle: isOn(libBadgeKey, fallback: true),
            onToggle: (v) => _show(libBadgeKey, v ? '1' : '0'),
          ),
          SettingRow(
            Symbols.sell_rounded,
            t('Show type on the cover'),
            subtitle: 'NOVEL…',
            toggle: isOn(libTypeKey, fallback: true),
            onToggle: (v) => _show(libTypeKey, v ? '1' : '0'),
          ),
          SettingRow(
            Symbols.sort_rounded,
            t('Sort by'),
            value: t(librarySorts[sort]),
            onTap: () async {
              final i = await pickOption(context, t('Sort by'), [
                for (final s in librarySorts) t(s),
              ], sort);
              if (i != null) await _show(libSortKey, '$i');
            },
          ),
        ],
      ),
      GroupTitle(t('CATEGORIES')),
      GroupCard(
        children: [
          SettingRow(
            Symbols.add_box_rounded,
            t('When adding a novel'),
            value: addTo == 'ask' ? t('Always ask') : storedLabel(addTo),
            onTap: () async {
              final options = [t('Always ask'), ..._shelves];
              final i = await pickOption(context, t('When adding a novel'), [
                for (final o in options) storedLabel(o),
              ], addTo == 'ask' ? 0 : options.indexOf(addTo));
              if (i != null) {
                await setPref(addShelfKey, i == 0 ? 'ask' : options[i]);
              }
            },
          ),
          SettingRow(
            Symbols.label_rounded,
            t('Manage categories'),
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

/// Screen 46: create, reorder, rename and delete categories.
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
    final name = await askName(context, t('New category'));
    if (name == null) return;
    if (!await addShelf(db, name) && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(t('Name empty or already in use'))),
      );
    }
    libraryChanged.value++;
    await _load();
  }

  Future<void> _rename(String old) async {
    final name = (await askName(context, t('Rename'), initial: old))?.trim();
    if (name == null || name.isEmpty || name == old) return;
    if ([
      ...defaultShelves,
      ..._custom,
    ].any((s) => s.toLowerCase() == name.toLowerCase())) {
      return;
    }
    await db.renameShelf(old, name);
    libraryChanged.value++;
    await _load();
  }

  /// Deleting the category doesn't delete the novels: they go back to "Reading".
  Future<void> _delete(String name) async {
    await db.renameShelf(name, null);
    libraryChanged.value++;
    await _load();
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
                label: t('Drag {name}', {'name': storedLabel(name)}),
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
                        storedLabel(name),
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
                        semanticLabel: t('hidden'),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  count == 1 ? t('1 novel') : t('{n} novels', {'n': count}),
                  style: TextStyle(fontSize: 12.5, color: palette.muted),
                ),
              ],
            ),
          ),
          if (index == null)
            Text(t('fixed'), style: TextStyle(fontSize: 11.5, color: shokoDim))
          else ...[
            IconButton(
              icon: Icon(Symbols.edit_rounded, size: 20, color: palette.muted),
              tooltip: t('Rename {name}', {'name': storedLabel(name)}),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 40, height: 40),
              onPressed: () => _rename(name),
            ),
            IconButton(
              icon: Icon(Symbols.delete_rounded, size: 20, color: shokoDanger),
              tooltip: t('Delete {name}', {'name': storedLabel(name)}),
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
  Widget build(BuildContext context) => _page(t('Categories'), [
    GroupTitle(t('YOUR CATEGORIES'), trailing: t('drag to reorder')),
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
                  t('New category'),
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
    SettingNote(
      t(
        "Reading, Planned and Finished are fixed. Deleting a category doesn't delete its novels — they go back to “Reading”. Categories with a padlock only show up after the PIN.",
      ),
    ),
  ]);
}

/// Screen 47: network and automatic downloads.
/// Concurrent, quality, folder and format are manga things: novels store only text.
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
    return _page(t('Downloads'), [
      GroupTitle(t('GENERAL')),
      GroupCard(
        children: [
          SettingRow(
            Symbols.wifi_rounded,
            t('Only on Wi-Fi'),
            toggle: isOn(wifiOnlyKey),
            onToggle: (v) => setPref(wifiOnlyKey, v ? '1' : '0'),
          ),
        ],
      ),
      GroupTitle(t('AUTOMATIC')),
      GroupCard(
        children: [
          SegRow(
            Symbols.fast_forward_rounded,
            t('Download next'),
            [t('No'), '2', '5', '10'],
            next,
            (i) => setPref(downloadNextKey, _next[i]),
          ),
          SettingRow(
            Symbols.new_releases_rounded,
            t('Download new chapters from'),
            value: chosen.isEmpty
                ? t('None')
                : chosen.length == _shelves.length
                ? t('All categories')
                : _shelves.where(chosen.contains).map(storedLabel).join(', '),
            onTap: () async {
              final picked = await pickMany(
                context,
                t('Download new chapters from'),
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
            t('Delete after reading'),
            subtitle: t('Keeps the last 3'),
            toggle: isOn(autoDeleteReadKey),
            onToggle: (v) => setPref(autoDeleteReadKey, v ? '1' : '0'),
          ),
        ],
      ),
      SettingNote(
        t(
          'When a new chapter comes out, Shoko downloads the next ones from where you stopped.',
        ),
      ),
    ]);
  }
}
