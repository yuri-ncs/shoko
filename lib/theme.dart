/// Tema do Shoko, a partir do guia de design ("Shoko Guia", seções 5 e 6).
library;

import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';

/// Tokens que o ColorScheme do Material não nomeia.
const shokoSuccess = Color(0xFF82D2A8);

final shokoDark = ThemeData(
  useMaterial3: true,
  colorScheme: const ColorScheme.dark(
    primary: Color(0xFFF0764F), onPrimary: Color(0xFF1A0F0A),
    surface: Color(0xFF141210), onSurface: Color(0xFFF2EDE4),
    surfaceContainer: Color(0xFF1F1C19), surfaceContainerHigh: Color(0xFF2A2622),
    secondaryContainer: Color(0xFF3A332D), onSurfaceVariant: Color(0xFFA8A196),
    error: Color(0xFFFF8A7A),
  ),
  scaffoldBackgroundColor: const Color(0xFF141210),
  textTheme: GoogleFonts.schibstedGroteskTextTheme(ThemeData.dark().textTheme),
  // Títulos de tela em Instrument Serif (guia: "título seção · 25–32").
  appBarTheme: AppBarTheme(
    backgroundColor: const Color(0xFF141210),
    surfaceTintColor: Colors.transparent,
    titleTextStyle: GoogleFonts.instrumentSerif(fontSize: 25, color: const Color(0xFFF2EDE4)),
  ),
  bottomSheetTheme: const BottomSheetThemeData(
    backgroundColor: Color(0xFF1F1C19),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
  ),
  dialogTheme: const DialogThemeData(
    backgroundColor: Color(0xFF1F1C19),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(22))),
  ),
  // Chave do design: trilho coral quando ligada, só contorno quando desligada.
  switchTheme: SwitchThemeData(
    trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? const Color(0xFFF0764F) : Colors.transparent),
    thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? const Color(0xFF1A0F0A) : const Color(0xFFA8A196)),
    trackOutlineColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? const Color(0xFFF0764F) : const Color(0x4DF2EDE4)),
  ),
  // Guia: snackbar flutuante.
  snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  // Guia: botão principal com 52 de altura, em pílula.
  filledButtonTheme: FilledButtonThemeData(
    style: FilledButton.styleFrom(minimumSize: const Size(0, 52), shape: const StadiumBorder()),
  ),
  inputDecorationTheme: const InputDecorationTheme(
    filled: true,
    fillColor: Color(0xFF2A2622),
    border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(14)), borderSide: BorderSide.none),
  ),
);

/// Fonte de leitura do guia: Literata; sem serifa, a fonte da interface.
TextStyle readerTextStyle({required bool serif}) =>
    serif ? GoogleFonts.literata() : GoogleFonts.schibstedGrotesk();

/// Cores usadas direto do design, fora do ColorScheme.
const shokoSoft = Color(0xFFCFC8BC); // texto de apoio mais claro que o muted
const shokoDim = Color(0xFF8F887C); // capítulo lido, contadores
const shokoFaint = Color(0xFF6B655C); // só ícone decorativo, nunca texto
const shokoLine = Color(0x14F2EDE4); // divisórias (onSurface a 8%)

/// Título grande das abas (display · Instrument Serif 38).
class ScreenTitle extends StatelessWidget {
  final String text;
  final List<Widget> actions;
  const ScreenTitle(this.text, {super.key, this.actions = const []});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(22, 6, 8, 0),
        child: Row(
          children: [
            Expanded(child: Text(text, style: GoogleFonts.instrumentSerif(fontSize: 38, height: 1))),
            ...actions,
          ],
        ),
      );
}

/// Título de seção (Instrument Serif 25).
TextStyle sectionTitle() => GoogleFonts.instrumentSerif(fontSize: 25, height: 1);

/// Paleta de um tema do leitor de novel (tela 08).
class ReaderPalette {
  final String label;
  final Color bg, fg, mute, line, sheet, chip, acc;
  const ReaderPalette(this.label,
      {required this.bg,
      required this.fg,
      required this.mute,
      required this.line,
      required this.sheet,
      required this.chip,
      required this.acc});
}

const readerPalettes = [
  ReaderPalette('Claro',
      bg: Color(0xFFF6F3ED), fg: Color(0xFF1F1B17), mute: Color(0xFF6E675D), line: Color(0x241F1B17),
      sheet: Color(0xFFFFFFFF), chip: Color(0x121F1B17), acc: Color(0xFFB0451F)),
  ReaderPalette('Sépia',
      bg: Color(0xFFEFE3CB), fg: Color(0xFF3A2E21), mute: Color(0xFF76664F), line: Color(0x2E3A2E21),
      sheet: Color(0xFFF7EEDB), chip: Color(0x143A2E21), acc: Color(0xFFA3401B)),
  ReaderPalette('Escuro',
      bg: Color(0xFF141210), fg: Color(0xFFE6DFD3), mute: Color(0xFF9A9387), line: Color(0x1FF2EDE4),
      sheet: Color(0xFF1F1C19), chip: Color(0x12F2EDE4), acc: Color(0xFFF0764F)),
];

/// Espaçamentos de linha do leitor: apertado, médio, folgado.
const readerLineHeights = [1.5, 1.7, 1.95];

/// Ajustes guardados em `settings` e lidos por mais de uma tela.
const keepScreenOnKey = 'keep_screen_on'; // '0' desliga; ligado por padrão
const autoDeleteReadKey = 'auto_delete_read'; // '1' liga
const readerThemeKey = 'reader_theme', readerSerifKey = 'reader_serif', readerFontKey = 'font_size';

/// Rótulo pequeno em maiúsculas (kicker · 11/700 +.12em).
class Kicker extends StatelessWidget {
  final String text;
  const Kicker(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Text(text,
      style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.32,
          color: Theme.of(context).colorScheme.onSurfaceVariant));
}

/// Cartão que agrupa linhas de ajuste (raio 20, sobre `surfaceContainer`).
class GroupCard extends StatelessWidget {
  final List<Widget> children;
  const GroupCard({super.key, required this.children});

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.symmetric(horizontal: 16),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainer, borderRadius: BorderRadius.circular(20)),
        child: Column(children: children),
      );
}

/// Linha de ajuste: ícone, rótulo e, à direita, um valor com seta ou uma chave.
class SettingRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? subtitle, value;
  final VoidCallback? onTap;
  final bool? toggle;
  final ValueChanged<bool>? onToggle;
  const SettingRow(this.icon, this.label,
      {super.key, this.subtitle, this.value, this.onTap, this.toggle, this.onToggle});

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return InkWell(
      onTap: toggle == null ? onTap : () => onToggle?.call(!toggle!),
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0x0DF2EDE4)))),
        child: Row(
          children: [
            Icon(icon, color: shokoSoft),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: const TextStyle(fontSize: 15)),
                  if (subtitle != null) Text(subtitle!, style: TextStyle(fontSize: 12.5, color: muted)),
                ],
              ),
            ),
            if (toggle != null)
              Switch(value: toggle!, onChanged: onToggle)
            else ...[
              if (value != null)
                Flexible(
                  child: Text(value!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13.5, color: muted)),
                ),
              const Icon(Icons.chevron_right_rounded, size: 20, color: shokoFaint),
            ],
          ],
        ),
      ),
    );
  }
}

const autoAdvanceKey = 'auto_advance'; // '0' desliga o avanço ao arrastar no fim

/// Borda tracejada arredondada (lacunas, estados vazios): cor nunca sozinha.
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
    final path = Path()..addRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)));
    for (final metric in path.computeMetrics()) {
      for (var d = 0.0; d < metric.length; d += 10) {
        canvas.drawPath(metric.extractPath(d, d + 6), paint);
      }
    }
  }

  @override
  bool shouldRepaint(DashedBorder old) => old.color != color || old.radius != radius;
}

/// Barras de esqueleto no lugar do texto enquanto carrega (guia: nunca
/// spinner em tela cheia). Pulsa em 1,4 s; parado com movimento reduzido.
class Skeleton extends StatefulWidget {
  final Color color;
  final int lines;
  const Skeleton({super.key, required this.color, this.lines = 9});

  @override
  State<Skeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<Skeleton> with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));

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
        label: 'Carregando',
        child: FadeTransition(
          opacity: Tween(begin: .45, end: 1.0).animate(_pulse),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < widget.lines; i++)
                FractionallySizedBox(
                  // Larguras variadas, como linhas de um parágrafo.
                  widthFactor: const [1.0, .94, .98, .72, 1.0, .9, .96, .6, .85][i % 9],
                  child: Container(
                    height: 14,
                    margin: const EdgeInsets.only(bottom: 14),
                    decoration: BoxDecoration(color: widget.color, borderRadius: BorderRadius.circular(7)),
                  ),
                ),
            ],
          ),
        ),
      );
}
