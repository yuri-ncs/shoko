import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'main.dart' show db;
import 'theme.dart';

/// Screen 11: app theme and accent color, with a live preview.
/// The icon switches instantly via an activity alias (`shoko/window` channel).
const appIconKey = 'app_icon';

/// (label, Android alias, file). Retícula stays out until the artwork arrives.
const appIcons = [
  ('Editorial', 'Editorial', 'editorial'),
  ('Coral', 'Coral', 'coral'),
  ('Marcador', 'Marcador', 'marcador'),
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
                  'prévia',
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
                          'NOVEL · CAP. 128',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1,
                            color: p.muted,
                          ),
                        ),
                        const SizedBox(height: 3),
                        const Text(
                          'Título da obra',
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
                            const Text(
                              'Início',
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

  Widget _themeTile((String, String, String, IconData, String) t) {
    final (id, label, sub, icon, _) = t;
    final own = paletteFor(id, MediaQuery.platformBrightnessOf(context));
    final on = id == appThemeId;
    return Semantics(
      button: true,
      selected: on,
      label: 'Tema $label, $sub',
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
    final note = appThemes.firstWhere((t) => t.$1 == appThemeId).$5;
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
                    tooltip: 'Voltar',
                    onPressed: () => Navigator.pop(context),
                  ),
                  Text(
                    'Aparência',
                    style: GoogleFonts.instrumentSerif(
                      fontSize: 34,
                      height: 1.1,
                    ),
                  ),
                ],
              ),
            ),
            _preview(),
            const Padding(
              padding: EdgeInsets.fromLTRB(22, 26, 22, 10),
              child: Kicker('TEMA DO APP'),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: GridView.count(
                crossAxisCount: 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 2.6,
                children: appThemes.map(_themeTile).toList(),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 10, 22, 0),
              child: Text(
                appThemeId == 'system'
                    ? '$note — agora: ${p.light ? 'claro' : 'escuro'}'
                    : note,
                style: TextStyle(fontSize: 12.5, color: p.muted),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 28, 22, 14),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Kicker('COR DE DESTAQUE'),
                  Text(
                    accentName,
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
                      label: 'Destaque $label',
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
                  const Kicker('ÍCONE DO APP'),
                  Text(
                    appIcons.firstWhere((i) => i.$2 == _icon).$1,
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
                      label: 'Ícone $label',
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
                'Troca o ícone da tela inicial na hora.',
                style: TextStyle(fontSize: 12.5, height: 1.45, color: p.muted),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
