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
