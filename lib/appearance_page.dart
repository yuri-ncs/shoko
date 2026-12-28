import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'l10n.dart';
import 'main.dart' show db;
import 'settings_widgets.dart' show SegBar;
import 'theme.dart';

/// Screen 11: app theme and accent color, with a live preview.
/// The icon switches instantly via an activity alias (`shoko/window` channel).
const appIconKey = 'app_icon';

/// (label, Android alias, file). The Retícula icon stays out until the artwork arrives.
const appIcons = [
  ('Editorial', 'Editorial', 'editorial'),
  ('Coral', 'Coral', 'coral'),
  ('Bookmark', 'Bookmark', 'bookmark'),
  ('書庫', 'Kanji', 'kanji'),
];

class AppearancePage extends StatefulWidget {
  const AppearancePage({super.key});

  @override
  State<AppearancePage> createState() => _AppearancePageState();
}

class _AppearancePageState extends State<AppearancePage> {
  String _icon = 'Editorial';

  @override
  void initState() {
    super.initState();
    db.getSetting(appIconKey).then((v) {
      if (v != null && mounted) setState(() => _icon = v);
    });
  }

  Future<void> _setIcon(String alias) async {
    try {
      await const MethodChannel('shoko/window').invokeMethod('icon', alias);
    } on PlatformException {
      return; // no change, nothing to save
    } on MissingPluginException {
      return;
    }
    await db.setSetting(appIconKey, alias);
    if (mounted) setState(() => _icon = alias);
  }

  Future<void> _apply({String? theme, String? accentLabel}) async {
    applyAppearance(
      theme: theme ?? appThemeId,
      accentLabel: accentLabel ?? accentName,
      platform: MediaQuery.platformBrightnessOf(context),
    );
    await db.setSetting(appThemeKey, appThemeId);
    await db.setSetting(appAccentKey, accentName);
    if (mounted) setState(() {});
  }

  Future<void> _setTextSize(double size) async {
    applyTextSize('$size');
    await db.setSetting(appTextSizeKey, '$size');
    if (mounted) setState(() {});
  }

  Widget _preview() {
    final p = palette;
    return Container(
      margin: const EdgeInsets.fromLTRB(18, 16, 18, 0),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(24),
      ),
      child: ExcludeSemantics(
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text.rich(
                  TextSpan(
                    text: 'shoko',
                    children: [
                      TextSpan(
                        text: '.',
                        style: TextStyle(color: accentText),
                      ),
                    ],
                  ),
                  style: GoogleFonts.instrumentSerif(fontSize: 26, height: 1),
                ),
                Text(
                  t('preview'),
                  style: TextStyle(
                    fontSize: 10.5,
                    fontFamily: 'monospace',
                    color: p.muted,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: p.bg,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 64,
                    decoration: BoxDecoration(
                      color: p.selected,
                      borderRadius: BorderRadius.circular(5),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          t('NOVEL · CH. 128'),
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1,
                            color: p.muted,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          t('Novel title'),
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 9),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(2),
                          child: LinearProgressIndicator(
                            value: .33,
                            minHeight: 4,
                            backgroundColor: p.ink(.1),
                            color: accent,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: accent,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Symbols.play_arrow_rounded,
                      fill: 1,
                      size: 20,
                      color: shokoOnAccent,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: p.pill,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: p.ink(.1)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (i, icon) in const [
                    Symbols.home_rounded,
                    Symbols.book_5_rounded,
                    Symbols.explore_rounded,
                    Symbols.download_rounded,
                    Symbols.person_rounded,
                  ].indexed)
                    Container(
                      height: 36,
                      constraints: const BoxConstraints(minWidth: 36),
                      margin: EdgeInsets.only(left: i == 0 ? 0 : 2),
                      padding: i == 0
                          ? const EdgeInsets.only(left: 9, right: 12)
                          : EdgeInsets.zero,
                      decoration: BoxDecoration(
                        color: i == 0 ? accent : Colors.transparent,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            icon,
                            size: 19,
                            fill: 0,
                            color: i == 0 ? shokoOnAccent : p.muted,
                          ),
                          if (i == 0) ...[
                            const SizedBox(width: 4),
                            Text(
                              t('Home'),
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: shokoOnAccent,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _themeTile((String, String, String, IconData, String) e) {
    final (id, labelKey, subKey, icon, _) = e;
    final label = t(labelKey), sub = t(subKey);
    final own = paletteFor(id, MediaQuery.platformBrightnessOf(context));
    final on = id == appThemeId;
    return Semantics(
      button: true,
      selected: on,
      label: t('{name} theme, {sub}', {'name': label, 'sub': sub}),
      child: Press(
        child: GestureDetector(
          onTap: () => _apply(theme: id),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: palette.surface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: on ? accent : Colors.transparent,
                width: 2,
              ),
            ),
            child: ExcludeSemantics(
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: own.bg,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: palette.ink(.1)),
                    ),
                    child: Icon(icon, size: 20, color: own.fg),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          label,
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          sub,
                          style: TextStyle(fontSize: 12, color: palette.muted),
                        ),
                      ],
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

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final note = t(appThemes.firstWhere((e) => e.$1 == appThemeId).$5);
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 40),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 6, 22, 0),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Symbols.arrow_back_rounded),
                    tooltip: t('Back'),
                    onPressed: () => Navigator.pop(context),
                  ),
                  Text(
                    t('Appearance'),
                    style: GoogleFonts.instrumentSerif(
                      fontSize: 34,
                      height: 1.1,
                    ),
                  ),
                ],
              ),
            ),
            _preview(),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 26, 22, 10),
              child: Kicker(t('APP THEME')),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: GridView.count(
                crossAxisCount: 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                // Taller when the text is larger, so the two lines fit.
                childAspectRatio:
                    2.6 /
                    (MediaQuery.textScalerOf(context).scale(14) / 14 / 1.15)
                        .clamp(1, 2),
                children: appThemes.map(_themeTile).toList(),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 10, 22, 0),
              child: Text(
                appThemeId == 'system'
                    ? p.light
                          ? t('{note} — now: light', {'note': note})
                          : t('{note} — now: dark', {'note': note})
                    : note,
                style: TextStyle(fontSize: 12.5, color: p.muted),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 28, 22, 12),
              child: Kicker(t('TEXT SIZE')),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: SegBar(
                [for (final (label, _) in appTextSizes) t(label)],
                appTextSizes.indexWhere((s) => s.$2 == appTextSize),
                (i) => _setTextSize(appTextSizes[i].$2),
                track: p.surface,
                height: 40,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 10, 22, 0),
              child: Text(
                t('The text of the chapters has its own size, in the reader.'),
                style: TextStyle(fontSize: 12.5, height: 1.45, color: p.muted),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 28, 22, 14),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Kicker(t('ACCENT COLOR')),
                  Text(
                    storedLabel(accentName),
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  for (final (label, color) in accents)
                    Semantics(
                      button: true,
                      selected: label == accentName,
                      label: t('{name} accent', {'name': storedLabel(label)}),
                      child: Press(
                        child: GestureDetector(
                          onTap: () => _apply(accentLabel: label),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              color: color,
                              shape: BoxShape.circle,
                              // Selected gets a double ring: background, then the color itself.
                              boxShadow: label == accentName
                                  ? [
                                      BoxShadow(color: color, spreadRadius: 5),
                                      BoxShadow(color: p.bg, spreadRadius: 3),
                                    ]
                                  : const [],
                            ),
                            child: label == accentName
                                ? const Icon(
                                    Symbols.check_rounded,
                                    color: shokoOnAccent,
                                  )
                                : null,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 30, 22, 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Kicker(t('APP ICON')),
                  Text(
                    t(appIcons.firstWhere((i) => i.$2 == _icon).$1),
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 21),
              child: Row(
                spacing: 17,
                children: [
                  for (final (label, alias, file) in appIcons)
                    Semantics(
                      button: true,
                      selected: alias == _icon,
                      label: t('{name} icon', {'name': t(label)}),
                      child: Press(
                        child: GestureDetector(
                          onTap: () => _setIcon(alias),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            width: 56,
                            height: 56,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(13),
                              boxShadow: alias == _icon
                                  ? [
                                      BoxShadow(color: accent, spreadRadius: 5),
                                      BoxShadow(color: p.bg, spreadRadius: 3),
                                    ]
                                  : const [],
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(13),
                              child: Image.asset(
                                'assets/icon/shoko-$file-1024.png',
                                cacheWidth: 168,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 10, 22, 0),
              child: Text(
                t('Changes the home screen icon right away.'),
                style: TextStyle(fontSize: 12.5, height: 1.45, color: p.muted),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
