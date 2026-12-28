/// Shoko's theme, from the design guide ("Shoko Guide", sections 5 and 6)
/// and from screen 11 (app theme and accent color).
library;

import 'dart:async';
import 'dart:math' show max, min;

import 'package:flutter/gestures.dart' show kPressTimeout, kTouchSlop;
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'l10n.dart';

const shokoSuccess = Color(0xFF82D2A8);

/// Text and icons over the accent color, in any theme.
const shokoOnAccent = Color(0xFF1A0F0A);

/// Colors of an app theme.
class ShokoPalette {
  final Color bg,
      surface,
      surfaceHigh,
      selected,
      fg,
      muted,
      soft,
      dim,
      faint,
      pill;
  final bool light;
  const ShokoPalette({
    required this.bg,
    required this.surface,
    required this.surfaceHigh,
    required this.selected,
    required this.fg,
    required this.muted,
    required this.soft,
    required this.dim,
    required this.faint,
    required this.pill,
    this.light = false,
  });

  /// Subtle line or fill: the text color at low opacity.
  Color ink(double alpha) => fg.withValues(alpha: alpha);
}

const _dark = ShokoPalette(
  bg: Color(0xFF141210),
  surface: Color(0xFF1F1C19),
  surfaceHigh: Color(0xFF2A2622),
  selected: Color(0xFF3A332D),
  fg: Color(0xFFF2EDE4),
  muted: Color(0xFFA8A196),
  soft: Color(0xFFCFC8BC),
  dim: Color(0xFF8F887C),
  faint: Color(0xFF6B655C),
  pill: Color(0xC72C2722),
);
// surfaceHigh and selected of AMOLED and of the light theme aren't in the
// design: derived from the neighboring surfaces.
const _amoled = ShokoPalette(
  bg: Color(0xFF000000),
  surface: Color(0xFF151413),
  surfaceHigh: Color(0xFF211F1D),
  selected: Color(0xFF2E2A26),
  fg: Color(0xFFF2EDE4),
  muted: Color(0xFF9A9387),
  soft: Color(0xFFCFC8BC),
  dim: Color(0xFF8F887C),
  faint: Color(0xFF6B655C),
  pill: Color(0xF21E1C1A),
);
const _light = ShokoPalette(
  bg: Color(0xFFF4F1EB),
  surface: Color(0xFFFFFFFF),
  surfaceHigh: Color(0xFFEBE7DF),
  selected: Color(0xFFE1DCD2),
  fg: Color(0xFF1F1B17),
  muted: Color(0xFF6E675D),
  soft: Color(0xFF4A443D),
  dim: Color(0xFF6E675D),
  faint: Color(0xFFA39C91),
  pill: Color(0xF2FFFFFF),
  light: true,
);

/// App themes (screen 11): stored id, name, short description, icon and the
/// note shown. The texts are in English: show them through [t].
const appThemes = [
  (
    'system',
    'System',
    'Automatic',
    Symbols.brightness_auto_rounded,
    'Follows the device',
  ),
  (
    'light',
    'Light',
    'Paper',
    Symbols.light_mode_rounded,
    'Best by day and under strong light',
  ),
  ('dark', 'Dark', 'Default', Symbols.dark_mode_rounded, 'The Shoko default'),
  (
    'amoled',
    'AMOLED',
    'Pure black',
    Symbols.contrast_rounded,
    'Saves battery on OLED screens',
  ),
];

const _coral = Color(0xFFF0764F);

/// Accent colors. Other than coral, the codes are the approximate conversion
/// of the guide's (the design defines them in OKLCH).
const accents = [
  ('Coral', _coral),
  ('Amber', Color(0xFFE8AA4E)),
  ('Jade', Color(0xFF54C398)),
  ('Blue', Color(0xFF5EACEB)),
  ('Lavender', Color(0xFFB191EA)),
];

const appThemeKey = 'app_theme', appAccentKey = 'app_accent';

/// Appearance in effect. One app, one theme: it's global so the screens read
/// it directly, and [appearance] tells the MaterialApp to rebuild.
ShokoPalette palette = _dark;
Color accent = _coral;
String appThemeId = 'dark', accentName = 'Coral';
final appearance = ValueNotifier<int>(0);

ShokoPalette paletteFor(String id, Brightness platform) => switch (id) {
  'light' => _light,
  'amoled' => _amoled,
  'system' => platform == Brightness.light ? _light : _dark,
  _ => _dark,
};

/// Text size of the app's screens, over the system's. The text of a chapter
/// has its own size, in the reader.
const appTextSizeKey = 'app_text_size';
const appTextSizes = [
  ('Small', .9),
  ('Default', 1.0),
  ('Large', 1.15),
  ('Larger', 1.3),
];
double appTextSize = 1;

/// [stored] is the value of [appTextSizeKey]; null goes back to the default.
void applyTextSize(String? stored) {
  final size = double.tryParse(stored ?? '');
  appTextSize = appTextSizes.any((s) => s.$2 == size) ? size! : 1;
  appearance.value++;
}

/// Wraps the whole app: every text below follows [appTextSize].
// shortcut: with a size other than the default, Android's own scale counts as
// linear (large titles grow as much as the rest); follow its curve if titles
// come out too big.
Widget withAppTextSize(BuildContext context, Widget child) {
  final system = MediaQuery.textScalerOf(context);
  return MediaQuery(
    data: MediaQuery.of(context).copyWith(
      textScaler: appTextSize == 1
          ? system
          : TextScaler.linear(system.scale(14) / 14 * appTextSize),
    ),
    child: child,
  );
}

/// Undoes [withAppTextSize] for [child]: only the system's size counts.
Widget withoutAppTextSize(BuildContext context, Widget child) => MediaQuery(
  data: MediaQuery.of(
    context,
  ).copyWith(textScaler: MediaQueryData.fromView(View.of(context)).textScaler),
  child: child,
);

void applyAppearance({
  required String theme,
  required String accentLabel,
  required Brightness platform,
}) {
  appThemeId = appThemes.any((t) => t.$1 == theme) ? theme : 'dark';
  palette = paletteFor(appThemeId, platform);
  final found =
      accents.where((a) => a.$1 == accentLabel).firstOrNull ?? accents.first;
  accentName = found.$1;
  accent = found.$2;
  SystemChrome.setSystemUIOverlayStyle(
    (palette.light ? SystemUiOverlayStyle.dark : SystemUiOverlayStyle.light)
        .copyWith(
          statusBarColor: Colors.transparent,
          systemNavigationBarColor: palette.bg,
        ),
  );
  appearance.value++;
}

Color get shokoSoft => palette.soft; // supporting text stronger than muted
Color get shokoDim => palette.dim; // read chapter, counters
Color get shokoFaint => palette.faint; // decorative icon only, never text
Color get shokoLine => palette.ink(.08); // dividers

/// The accent used as TEXT or icon. In the light theme the full color lacks
/// contrast (2.5:1): coral becomes #B0451F, as in the guide; the others
/// darken in the same proportion (not specified in the design).
Color get accentText => !palette.light
    ? accent
    : accent == _coral
    ? const Color(0xFFB0451F)
    : Color.lerp(accent, Colors.black, .38)!;

ThemeData buildShokoTheme() {
  final p = palette;
  final base = p.light ? ThemeData.light() : ThemeData.dark();
  final error = p.light ? const Color(0xFFB3261E) : const Color(0xFFFF8A7A);
  final scheme = p.light
      ? ColorScheme.light(
          primary: accent,
          onPrimary: shokoOnAccent,
          surface: p.bg,
          onSurface: p.fg,
          surfaceContainer: p.surface,
          surfaceContainerHigh: p.surfaceHigh,
          secondaryContainer: p.selected,
          onSurfaceVariant: p.muted,
          error: error,
        )
      : ColorScheme.dark(
          primary: accent,
          onPrimary: shokoOnAccent,
          surface: p.bg,
          onSurface: p.fg,
          surfaceContainer: p.surface,
          surfaceContainerHigh: p.surfaceHigh,
          secondaryContainer: p.selected,
          onSurfaceVariant: p.muted,
          error: error,
        );
  return ThemeData(
    // Tap on a row: gray highlight that fades in 250 ms, no ripple (motion
    // review).
    splashFactory: NoSplash.splashFactory,
    highlightColor: const Color(0x1F7F7F7F),
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: p.bg,
    textTheme: GoogleFonts.schibstedGroteskTextTheme(
      base.textTheme,
    ).apply(bodyColor: p.fg, displayColor: p.fg),
    iconTheme: IconThemeData(color: p.fg),
    // Screen titles in Instrument Serif (guide: "section title · 25–32").
    appBarTheme: AppBarTheme(
      backgroundColor: p.bg,
      foregroundColor: p.fg,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: GoogleFonts.instrumentSerif(fontSize: 25, color: p.fg),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: p.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: p.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(22)),
      ),
    ),
    // The design's switch: track in the accent color when on, outline only
    // when off.
    switchTheme: SwitchThemeData(
      // Tight 52x32 switch, as in the design (without Material's 48px slack).
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? accent : Colors.transparent,
      ),
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? shokoOnAccent : p.muted,
      ),
      trackOutlineColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? accent : p.ink(.3),
      ),
    ),
    // Guide: floating snackbar.
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: p.surfaceHigh,
      contentTextStyle: TextStyle(fontSize: 13.5, height: 1.35, color: p.fg),
      actionTextColor: accentText,
      insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 100),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(16)),
      ),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: accent),
    // Guide: primary button 52 tall, pill-shaped.
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: accent,
        foregroundColor: shokoOnAccent,
        minimumSize: const Size(0, 52),
        shape: const StadiumBorder(),
        backgroundBuilder: _pressFx,
        foregroundBuilder: _pressFx,
        textStyle: uiText(fontSize: 15, fontWeight: FontWeight.w600),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(foregroundBuilder: _pressFx),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        backgroundBuilder: _pressFx,
        foregroundBuilder: _pressFx,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundBuilder: _pressFx,
        foregroundColor: accentText,
        textStyle: uiText(fontSize: 13.5, fontWeight: FontWeight.w600),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.surfaceHigh,
      border: const OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(14)),
        borderSide: BorderSide.none,
      ),
    ),
  );
}

/// The guide's reading font: Literata; without serif, the interface font.
/// Reader fonts, by the value stored in [readerSerifKey]: '1' and '0' are the
/// original serif / sans serif pair, the others came later.
const readerFontIds = ['1', '0', '2', '3'];
const readerFontNames = [
  'Literata',
  'Schibsted Grotesk',
  'Atkinson',
  'Crimson',
];

TextStyle readerTextStyle(String? id) => switch (id) {
  '0' => GoogleFonts.schibstedGrotesk(),
  '2' => GoogleFonts.atkinsonHyperlegible(),
  '3' => GoogleFonts.crimsonText(),
  _ => GoogleFonts.literata(),
};

/// Large title of the tabs (display · Instrument Serif 38).
class ScreenTitle extends StatelessWidget {
  final String text;
  final List<Widget> actions;
  const ScreenTitle(this.text, {super.key, this.actions = const []});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(22, 6, 8, 0),
    child: Row(
      children: [
        Expanded(
          child: Text(
            text,
            style: GoogleFonts.instrumentSerif(fontSize: 38, height: 1),
          ),
        ),
        ...actions,
      ],
    ),
  );
}

/// Section title (Instrument Serif 25).
TextStyle sectionTitle() =>
    GoogleFonts.instrumentSerif(fontSize: 25, height: 1);

/// Palette of a novel reader theme (screen 08).
class ReaderPalette {
  /// Stored in the settings ('Light', 'Sepia', 'Dark'): an identifier; show
  /// [name] instead.
  final String label;

  /// The theme's name in the app language.
  String get name => t(label);
  final Color bg, fg, mute, line, sheet, chip;

  /// This theme's accent when the chosen color is Coral (the design's value).
  final Color coralAcc;

  /// Accent inside the reader: follows the color chosen in Appearance. In the
  /// light themes it is darkened so text and icons have contrast.
  Color get acc => accent == _coral
      ? coralAcc
      : bg.computeLuminance() > .5
      ? Color.lerp(accent, Colors.black, .38)!
      : accent;
  const ReaderPalette(
    this.label, {
    required this.bg,
    required this.fg,
    required this.mute,
    required this.line,
    required this.sheet,
    required this.chip,
    required Color acc,
  }) : coralAcc = acc;

  /// The owner's theme ("Mine"): a background and a text color, the rest
  /// worked out from them as the fixed themes are.
  factory ReaderPalette.mine(Color bg, Color fg) {
    final dark = bg.computeLuminance() < .5;
    return ReaderPalette(
      mineTheme,
      bg: bg,
      fg: fg,
      mute: Color.lerp(fg, bg, .4)!,
      line: fg.withValues(alpha: .14),
      sheet: Color.lerp(bg, Colors.white, dark ? .05 : .45)!,
      chip: fg.withValues(alpha: .08),
      acc: dark ? const Color(0xFFF0764F) : const Color(0xFFB0451F),
    );
  }

  /// This theme under the warm light, from 0 (off) to 1: less blue and a
  /// little less green in every color. Done to the colors, not with a layer on
  /// top: black stays black, and nothing is redrawn twice while scrolling.
  ReaderPalette warmed(double warmth) {
    if (warmth <= 0) return this;
    Color warm(Color c) => Color.from(
      alpha: c.a,
      red: c.r,
      green: c.g * (1 - .12 * warmth),
      blue: c.b * (1 - .5 * warmth),
    );
    return ReaderPalette(
      label,
      bg: warm(bg),
      fg: warm(fg),
      mute: warm(mute),
      line: warm(line),
      sheet: warm(sheet),
      chip: warm(chip),
      acc: warm(coralAcc),
    );
  }
}

/// The stored name of the owner's theme ([ReaderPalette.mine]).
const mineTheme = 'Mine';

/// The reader themes to choose from: the fixed ones, then the owner's, made
/// from [readerMineBgKey] and [readerMineFgKey] as stored (null: defaults).
List<ReaderPalette> readerThemes(String? bg, String? fg) => [
  ...readerPalettes,
  ReaderPalette.mine(
    Color(int.tryParse(bg ?? '') ?? 0xFF1D2A2E),
    Color(int.tryParse(fg ?? '') ?? 0xFFD5E0E2),
  ),
];

/// How far apart two colors are to the eye, from 1 (the same) to 21 (black
/// on white). Text needs 4.5 to be read with ease (WCAG AA).
double contrastRatio(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (max(x, y) + .05) / (min(x, y) + .05);
}

const readerPalettes = [
  ReaderPalette(
    'Light',
    bg: Color(0xFFF6F3ED),
    fg: Color(0xFF1F1B17),
    mute: Color(0xFF6E675D),
    line: Color(0x241F1B17),
    sheet: Color(0xFFFFFFFF),
    chip: Color(0x121F1B17),
    acc: Color(0xFFB0451F),
  ),
  ReaderPalette(
    'Sepia',
    bg: Color(0xFFEFE3CB),
    fg: Color(0xFF3A2E21),
    mute: Color(0xFF76664F),
    line: Color(0x2E3A2E21),
    sheet: Color(0xFFF7EEDB),
    chip: Color(0x143A2E21),
    acc: Color(0xFFA3401B),
  ),
  ReaderPalette(
    'Dark',
    bg: Color(0xFF141210),
    fg: Color(0xFFE6DFD3),
    mute: Color(0xFF9A9387),
    line: Color(0x1FF2EDE4),
    sheet: Color(0xFF1F1C19),
    chip: Color(0x12F2EDE4),
    acc: Color(0xFFF0764F),
  ),
  // Pure black: on an AMOLED screen the background is pixels turned off.
  ReaderPalette(
    'Black',
    bg: Color(0xFF000000),
    fg: Color(0xFFD6D0C6),
    mute: Color(0xFF8C867C),
    line: Color(0x1FF2EDE4),
    sheet: Color(0xFF141311),
    chip: Color(0x14F2EDE4),
    acc: Color(0xFFF0764F),
  ),
];

/// The reader's line spacings: tight, medium, loose.
const readerLineHeights = [1.5, 1.7, 1.95];

/// Settings stored in `settings` and read by more than one screen.
const keepScreenOnKey = 'keep_screen_on'; // '0' turns it off; on by default
const autoDeleteReadKey = 'auto_delete_read'; // '1' turns it on
const readerThemeKey = 'reader_theme',
    readerSerifKey = 'reader_serif',
    readerFontKey = 'font_size',
        // The colors of the owner's theme, as ARGB numbers.
        readerMineBgKey =
        'reader_mine_bg',
    readerMineFgKey = 'reader_mine_fg';

/// Small uppercase label (kicker · 11/700 +.12em).
class Kicker extends StatelessWidget {
  final String text;
  const Kicker(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w700,
      letterSpacing: 1.32,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    ),
  );
}

/// Text style for buttons. A bare `TextStyle` in a button's `textStyle`
/// doesn't inherit the theme's font and falls back to the system font; this
/// one brings Schibsted Grotesk along.
TextStyle uiText({
  double? fontSize,
  FontWeight? fontWeight,
  double? height,
  double? letterSpacing,
  Color? color,
}) => GoogleFonts.schibstedGrotesk(
  fontSize: fontSize,
  fontWeight: fontWeight,
  height: height,
  letterSpacing: letterSpacing,
  color: color,
);

// ---------------------------------------------------------------- motion

/// The design's spring: overshoots a little and comes back (tap, switch).
const shokoSpring = Cubic(.3, 1.35, .5, 1);

/// Sheets: rise in 500 ms decelerating; go down fast.
const shokoSheetMotion = AnimationStyle(
  duration: Duration(milliseconds: 500),
  reverseDuration: Duration(milliseconds: 220),
  curve: Cubic(.32, .72, 0, 1),
  reverseCurve: Curves.easeIn,
);

/// The same touch response as [Press], for the Material buttons.
Widget _pressFx(BuildContext context, Set<WidgetState> states, Widget? child) {
  final down =
      states.contains(WidgetState.pressed) &&
      !MediaQuery.disableAnimationsOf(context);
  return AnimatedScale(
    scale: down ? .96 : 1,
    duration: Duration(milliseconds: down ? 80 : 450),
    curve: down ? Curves.easeOut : shokoSpring,
    child: AnimatedOpacity(
      opacity: down ? .8 : 1,
      duration: Duration(milliseconds: down ? 80 : 300),
      child: child,
    ),
  );
}

/// Touch response: sinks to 96% and 80% opacity in 80 ms; on release, comes
/// back on the spring. It only watches the pointer — the tap still belongs
/// to the child. A touch that turns into a scroll doesn't sink anything: the
/// response waits [kPressTimeout] and gives up once the finger moves (on a
/// list, the item under the finger used to sink and spring back during the
/// scroll, drawn into an offscreen pass on every frame, about 3 ms each on a
/// phone).
class Press extends StatefulWidget {
  final Widget child;
  const Press({super.key, required this.child});

  @override
  State<Press> createState() => _PressState();
}

class _PressState extends State<Press> {
  bool _down = false;
  Timer? _wait; // until the touch counts as a press
  Offset? _from;

  void _set(bool down) {
    if (mounted && down != _down) setState(() => _down = down);
  }

  void _onDown(PointerDownEvent e) {
    _from = e.position;
    _wait?.cancel();
    _wait = Timer(kPressTimeout, () => _set(true));
  }

  void _onMove(PointerMoveEvent e) {
    final from = _from;
    if (from != null && (e.position - from).distance > kTouchSlop) _release();
  }

  void _onUp(PointerUpEvent e) {
    // A quick tap, released before the wait: a brief dip all the same.
    if (_wait?.isActive ?? false) {
      _release();
      _set(true);
      _wait = Timer(const Duration(milliseconds: 80), () => _set(false));
      return;
    }
    _release();
  }

  void _release() {
    _wait?.cancel();
    _wait = null;
    _from = null;
    _set(false);
  }

  @override
  void dispose() {
    _wait?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return Listener(
      onPointerDown: _onDown,
      onPointerMove: _onMove,
      onPointerUp: _onUp,
      onPointerCancel: (_) => _release(),
      child: AnimatedScale(
        scale: _down && !still ? .96 : 1,
        duration: Duration(milliseconds: _down ? 80 : 450),
        curve: _down ? Curves.easeOut : shokoSpring,
        child: AnimatedOpacity(
          opacity: _down ? .8 : 1,
          duration: Duration(milliseconds: _down ? 80 : 300),
          child: widget.child,
        ),
      ),
    );
  }
}

/// The design's 52x32 switch: the thumb grows and slides on the spring; the
/// color fills in. [off] changes the color of the outline and of the thumb
/// when off (reader sheets).
class ShokoSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Color? off;
  const ShokoSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.off,
  });

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    final knob = value ? 24.0 : 16.0;
    return Semantics(
      toggled: value,
      enabled: onChanged != null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onChanged == null ? null : () => onChanged!(!value),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          width: 52,
          height: 32,
          decoration: BoxDecoration(
            color: value ? accent : Colors.transparent,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              width: 2,
              color: value ? accent : (off ?? palette.ink(.3)),
            ),
          ),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              AnimatedPositioned(
                duration: Duration(milliseconds: still ? 150 : 450),
                curve: still ? Curves.linear : shokoSpring,
                left: value ? 22 : 5,
                top: (28 - knob) / 2,
                width: knob,
                height: knob,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  decoration: BoxDecoration(
                    color: value ? shokoOnAccent : (off ?? palette.muted),
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Card that groups setting rows (radius 20, over `surfaceContainer`).
class GroupCard extends StatelessWidget {
  final List<Widget> children;
  const GroupCard({super.key, required this.children});

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.symmetric(horizontal: 16),
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainer,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Column(children: children),
  );
}

/// Setting row: icon, label and, on the right, a value with an arrow or a
/// switch.
class SettingRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? subtitle, value;
  final VoidCallback? onTap;
  final bool? toggle;
  final ValueChanged<bool>? onToggle;
  const SettingRow(
    this.icon,
    this.label, {
    super.key,
    this.subtitle,
    this.value,
    this.onTap,
    this.toggle,
    this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return InkWell(
      onTap: toggle == null ? onTap : () => onToggle?.call(!toggle!),
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.fromLTRB(16, 8, 14, 8),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: palette.ink(.05))),
        ),
        child: Row(
          children: [
            Icon(icon, color: shokoSoft),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(label, style: const TextStyle(fontSize: 15)),
                  if (subtitle != null)
                    Text(
                      subtitle!,
                      style: TextStyle(fontSize: 12.5, color: muted),
                    ),
                ],
              ),
            ),
            if (toggle != null)
              ShokoSwitch(value: toggle!, onChanged: onToggle)
            else ...[
              if (value != null)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 150),
                  child: Text(
                    value!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13.5, color: muted),
                  ),
                ),
              const SizedBox(width: 6),
              Icon(Symbols.chevron_right_rounded, size: 20, color: shokoFaint),
            ],
          ],
        ),
      ),
    );
  }
}

const autoAdvanceKey =
    'auto_advance'; // '0' turns off advancing by dragging at the end

/// Rounded dashed border (gaps, empty states): never color alone.
class DashedBorder extends CustomPainter {
  final Color color;
  final double radius;
  const DashedBorder(this.color, {this.radius = 16});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)),
      );
    for (final metric in path.computeMetrics()) {
      for (var d = 0.0; d < metric.length; d += 10) {
        canvas.drawPath(metric.extractPath(d, d + 6), paint);
      }
    }
  }

  @override
  bool shouldRepaint(DashedBorder old) =>
      old.color != color || old.radius != radius;
}

/// Skeleton bars in place of the text while loading (guide: never a
/// full-screen spinner). Pulses in 1.4 s; still with reduced motion.
class Skeleton extends StatefulWidget {
  final Color color;
  final int lines;
  const Skeleton({super.key, required this.color, this.lines = 9});

  @override
  State<Skeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<Skeleton>
    with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _pulse.stop();
    } else if (!_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: t('Loading'),
    child: FadeTransition(
      opacity: Tween(begin: .45, end: 1.0).animate(_pulse),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < widget.lines; i++)
            FractionallySizedBox(
              // Varied widths, like the lines of a paragraph.
              widthFactor: const [
                1.0,
                .94,
                .98,
                .72,
                1.0,
                .9,
                .96,
                .6,
                .85,
              ][i % 9],
              child: Container(
                height: 14,
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  color: widget.color,
                  borderRadius: BorderRadius.circular(7),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

const notificationsEnabledKey =
    'notif_enabled'; // '0' turns notifications off; on by default
const lastBackupKey = 'last_backup'; // milliseconds since the epoch

/// Header of the inner screens: back and a serif title.
class PageHeader extends StatelessWidget {
  final String title;
  final List<Widget> actions;
  final double size;
  const PageHeader(
    this.title, {
    super.key,
    this.actions = const [],
    this.size = 32,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(6, 6, 8, 0),
    child: Row(
      children: [
        IconButton(
          icon: const Icon(Symbols.arrow_back_rounded),
          tooltip: t('Back'),
          onPressed: () => Navigator.pop(context),
        ),
        Expanded(
          child: Text(
            title,
            style: GoogleFonts.instrumentSerif(fontSize: size, height: 1.1),
          ),
        ),
        ...actions,
      ],
    ),
  );
}

/// Group title with the default margin (kicker above a [GroupCard]).
class GroupTitle extends StatelessWidget {
  final String text;
  final String? trailing;
  const GroupTitle(this.text, {super.key, this.trailing});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(22, 24, 22, 8),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Kicker(text),
        if (trailing != null)
          Text(trailing!, style: TextStyle(fontSize: 12, color: shokoDim)),
      ],
    ),
  );
}

/// Skeleton row shaped like a list result: cover and two bars.
class SkeletonRow extends StatelessWidget {
  const SkeletonRow({super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
    child: Row(
      children: [
        Container(
          width: 56,
          height: 80,
          decoration: BoxDecoration(
            color: palette.ink(.08),
            borderRadius: BorderRadius.circular(6),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(child: Skeleton(color: palette.ink(.08), lines: 2)),
      ],
    ),
  );
}

/// Lists end in a glow instead of Android 12's stretch. Flutter draws the
/// stretch with a shader over the whole list: on the phone, a ~30 ms frame
/// each time a fling reached the top or the bottom; the glow measured none.
class GlowScroll extends MaterialScrollBehavior {
  const GlowScroll();

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => GlowingOverscrollIndicator(
    axisDirection: details.direction,
    color: accent,
    child: child,
  );
}

/// A round button in the bottom right corner that brings a long list back to
/// its top. It shows once [child]'s list is two screens down, and only
/// follows the page's own vertical list (not a row of covers inside it).
class BackToTop extends StatefulWidget {
  final Widget child;

  /// Space under the button; by default 24 above the screen's bottom inset.
  /// The shell's tabs put it above the island.
  final double? bottom;
  const BackToTop({super.key, required this.child, this.bottom});

  @override
  State<BackToTop> createState() => _BackToTopState();
}

class _BackToTopState extends State<BackToTop> {
  BuildContext? _list;
  bool _shown = false;

  bool _update(int depth, ScrollMetrics m, BuildContext? list) {
    if (depth != 0 || m.axis != Axis.vertical) return false;
    _list = list;
    final shown = m.pixels > m.viewportDimension * 2;
    if (shown != _shown) setState(() => _shown = shown);
    return false;
  }

  void _toTop() {
    // The list may have been replaced (another shelf, a new search) since.
    final list = _list;
    final position = list != null && list.mounted
        ? Scrollable.maybeOf(list)?.position
        : null;
    if (position == null) return setState(() => _shown = false);
    position.animateTo(
      0,
      duration: Duration(
        milliseconds: MediaQuery.disableAnimationsOf(context) ? 1 : 450,
      ),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return NotificationListener<ScrollMetricsNotification>(
      // A list that is built again (filter, shelf) starts at its top.
      onNotification: (n) => _update(n.depth, n.metrics, n.context),
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) => _update(n.depth, n.metrics, n.context),
        child: Stack(
          children: [
            widget.child,
            Positioned(
              right: 16,
              bottom:
                  widget.bottom ?? 24 + MediaQuery.paddingOf(context).bottom,
              child: IgnorePointer(
                ignoring: !_shown,
                // It grows in and out; no fade: an opacity on the way
                // drew the button offscreen, a 30 ms frame on a phone
                // each time it came or went.
                child: AnimatedScale(
                  scale: _shown ? 1 : 0,
                  duration: Duration(milliseconds: still ? 0 : 350),
                  curve: _shown ? shokoSpring : Curves.easeIn,
                  child: Semantics(
                    button: true,
                    label: t('Back to top'),
                    excludeSemantics: true,
                    child: Press(
                      child: GestureDetector(
                        onTap: _toTop,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: palette.light
                                    ? const Color(0x401F1B17)
                                    : const Color(0x99000000),
                                blurRadius: 24,
                                offset: const Offset(0, 10),
                                spreadRadius: -8,
                              ),
                            ],
                          ),
                          // Solid, not glass: a blur here cost two
                          // offscreen passes on every frame while it shows
                          // (measured on a phone), and on 48 px it barely
                          // showed.
                          child: Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              color: palette.pill.withValues(alpha: 1),
                              shape: BoxShape.circle,
                              border: Border.all(color: palette.ink(.09)),
                            ),
                            child: Icon(
                              Symbols.arrow_upward_rounded,
                              size: 22,
                              color: palette.fg,
                            ),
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
    );
  }
}
