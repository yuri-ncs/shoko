import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'main.dart' show db;
import 'theme.dart';

/// Vermelho das ações destrutivas e dos erros (telas 46, 49 e 50).
Color get shokoDanger =>
    palette.light ? const Color(0xFFB3261E) : const Color(0xFFFF8A7A);

/// Ajustes de uma tela: carrega as chaves pedidas e grava a cada mudança.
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

/// Controle segmentado solto (o trilho e as opções).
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
              // Uma pílula só, que desliza até a opção escolhida.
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
                                child: Text(label),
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

/// Linha de cartão com ícone, rótulo e um controle segmentado embaixo.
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

/// Nota de rodapé de um grupo de ajustes.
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
            // Caixa marcada é preenchida; o rádio continua vazado.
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

/// Folha de opções (escolha única): devolve o índice escolhido ou null.
/// Linhas com valor abrem esta folha; nunca trocam o valor direto ao tocar.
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

/// Folha de opções (várias): devolve o conjunto marcado, ou null se fechada por fora.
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
            label,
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
              textStyle: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
            ),
            onPressed: () => Navigator.pop(ctx, chosen),
            child: const Text('Concluído'),
          ),
        ),
      ]),
    ),
  );
}

/// Pede um nome curto (categoria nova, renomear). Devolve null se cancelado.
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
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, controller.text),
          child: const Text('Salvar'),
        ),
      ],
    ),
  );
}
