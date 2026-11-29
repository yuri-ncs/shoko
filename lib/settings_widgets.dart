import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'l10n.dart';
import 'main.dart' show db;
import 'theme.dart';

/// Red of destructive actions and errors (screens 46, 49 and 50).
Color get shokoDanger =>
    palette.light ? const Color(0xFFB3261E) : const Color(0xFFFF8A7A);

/// A screen's settings: loads the requested keys and saves on every change.
mixin Prefs<T extends StatefulWidget> on State<T> {
  final prefs = <String, String>{};
  List<String> get prefKeys;

  @override
  void initState() {
    super.initState();
    loadPrefs();
  }

  Future<void> loadPrefs() async {
    for (final k in prefKeys) {
      final v = await db.getSetting(k);
      if (v != null) prefs[k] = v;
    }
    if (mounted) setState(() {});
  }

  String pref(String key, String fallback) => prefs[key] ?? fallback;
  bool isOn(String key, {bool fallback = false}) =>
      pref(key, fallback ? '1' : '0') == '1';

  Future<void> setPref(String key, String value) async {
    setState(() => prefs[key] = value);
    await db.setSetting(key, value);
  }
}

/// Standalone segmented control (the track and the options).
class SegBar extends StatelessWidget {
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onChanged;
  final Color? track;
  final double height, fontSize;
  const SegBar(
    this.labels,
    this.selected,
    this.onChanged, {
    super.key,
    this.track,
    this.height = 34,
    this.fontSize = 12.5,
  });

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(4),
    decoration: BoxDecoration(
      color: track ?? palette.bg,
      borderRadius: BorderRadius.circular(14),
    ),
    child: LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth / labels.length;
        final still = MediaQuery.disableAnimationsOf(context);
        return SizedBox(
          height: height,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // A single pill, which slides to the chosen option.
              AnimatedPositioned(
                duration: Duration(milliseconds: still ? 150 : 500),
                curve: still ? Curves.linear : const Cubic(.3, 1.25, .5, 1),
                left: selected * w,
                top: 0,
                bottom: 0,
                width: w,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: palette.selected,
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              Row(
                children: [
                  for (final (i, label) in labels.indexed)
                    Expanded(
                      child: Semantics(
                        button: true,
                        selected: i == selected,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => onChanged(i),
                          child: Press(
                            child: Container(
                              height: height,
                              alignment: Alignment.center,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              child: AnimatedDefaultTextStyle(
                                duration: const Duration(milliseconds: 200),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontFamily: DefaultTextStyle.of(
                                    context,
                                  ).style.fontFamily,
                                  fontSize: fontSize,
                                  fontWeight: FontWeight.w600,
                                  color: i == selected
                                      ? palette.fg
                                      : palette.muted,
                                ),
                                // A large system font shrinks the word to
                                // fit instead of cutting it ("Downlo…").
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(label),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    ),
  );
}

/// Card row with icon, label and a segmented control below.
class SegRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onChanged;
  const SegRow(
    this.icon,
    this.label,
    this.labels,
    this.selected,
    this.onChanged, {
    super.key,
  });

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
    decoration: BoxDecoration(
      border: Border(bottom: BorderSide(color: palette.ink(.05))),
    ),
    child: Column(
      children: [
        Row(
          children: [
            Icon(icon, color: shokoSoft),
            const SizedBox(width: 14),
            Text(label, style: const TextStyle(fontSize: 15)),
          ],
        ),
        const SizedBox(height: 10),
        SegBar(labels, selected, onChanged),
      ],
    ),
  );
}

/// Footnote of a group of settings.
class SettingNote extends StatelessWidget {
  final String text;
  const SettingNote(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(22, 12, 22, 0),
    child: Text(
      text,
      style: TextStyle(fontSize: 12.5, height: 1.5, color: shokoDim),
    ),
  );
}

Widget _sheet(BuildContext context, String title, List<Widget> children) =>
    SafeArea(
      child: Padding(
        padding: const EdgeInsets.only(top: 10, bottom: 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: 6),
                decoration: BoxDecoration(
                  color: palette.ink(.25),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 6, 22, 8),
              child: Text(
                title,
                style: GoogleFonts.instrumentSerif(fontSize: 27, height: 1.1),
              ),
            ),
            Flexible(
              child: SingleChildScrollView(child: Column(children: children)),
            ),
          ],
        ),
      ),
    );

Widget _option(
  IconData icon,
  bool on,
  String label,
  String? sub,
  VoidCallback onTap,
) => Semantics(
  button: true,
  selected: on,
  child: InkWell(
    onTap: onTap,
    child: Container(
      constraints: const BoxConstraints(minHeight: 54),
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 6),
      child: Row(
        children: [
          Icon(
            icon,
            // A checked box is filled; the radio stays hollow.
            fill: on && icon == Symbols.check_box_rounded ? 1 : 0,
            color: on ? accent : shokoFaint,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: const TextStyle(fontSize: 15)),
                if (sub != null)
                  Text(
                    sub,
                    style: TextStyle(fontSize: 12.5, color: palette.muted),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  ),
);

/// Options sheet (single choice): returns the chosen index or null. Rows
/// with a value open this sheet; they never change the value directly on tap.
Future<int?> pickOption(
  BuildContext context,
  String title,
  List<String> options,
  int current, {
  List<String>? subs,
}) => showModalBottomSheet<int>(
  context: context,
  sheetAnimationStyle: shokoSheetMotion,
  isScrollControlled: true,
  useSafeArea: true, // a long list stops below the status bar
  backgroundColor: palette.surface,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
  ),
  builder: (ctx) => _sheet(ctx, title, [
    for (final (i, label) in options.indexed)
      _option(
        i == current
            ? Symbols.radio_button_checked_rounded
            : Symbols.radio_button_unchecked_rounded,
        i == current,
        label,
        subs?[i],
        () => Navigator.pop(ctx, i),
      ),
  ]),
);

/// Options sheet (multiple): returns the checked set, or null if dismissed
/// from outside.
Future<Set<String>?> pickMany(
  BuildContext context,
  String title,
  List<String> options,
  Set<String> current,
) {
  final chosen = {...current};
  return showModalBottomSheet<Set<String>>(
    context: context,
    sheetAnimationStyle: shokoSheetMotion,
    isScrollControlled: true,
    backgroundColor: palette.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => _sheet(ctx, title, [
        for (final label in options)
          _option(
            chosen.contains(label)
                ? Symbols.check_box_rounded
                : Symbols.check_box_outline_blank_rounded,
            chosen.contains(label),
            storedLabel(label), // a fixed shelf shows in the app language
            null,
            () => setState(
              () => chosen.contains(label)
                  ? chosen.remove(label)
                  : chosen.add(label),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 10, 22, 0),
          child: FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
              backgroundColor: accent,
              foregroundColor: shokoOnAccent,
              textStyle: uiText(fontSize: 15, fontWeight: FontWeight.w600),
            ),
            onPressed: () => Navigator.pop(ctx, chosen),
            child: Text(t('All done')),
          ),
        ),
      ]),
    ),
  );
}

/// Asks for a short name (new category, rename). Returns null if canceled.
Future<String?> askName(
  BuildContext context,
  String title, {
  String initial = '',
}) {
  final controller = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: controller,
        autofocus: true,
        maxLength: 24,
        textCapitalization: TextCapitalization.sentences,
        onSubmitted: (v) => Navigator.pop(ctx, v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: Text(t('Cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, controller.text),
          child: Text(t('Save')),
        ),
      ],
    ),
  );
}
