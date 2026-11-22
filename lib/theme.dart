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
