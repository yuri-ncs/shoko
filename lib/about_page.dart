import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'settings_page.dart';
import 'theme.dart';

/// Screen 35: version and licenses. The other rows in the design (what's new,
/// suggestion, rate, terms, privacy, report) have no destination yet.
class AboutPage extends StatefulWidget {
  const AboutPage({super.key});

  @override
  State<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends State<AboutPage> {
  String _version = '';

  @override
  void initState() {
    super.initState();
    PackageInfo.fromPlatform().then((info) {
      if (mounted) {
        setState(
          () => _version = 'Versão ${info.version} (build ${info.buildNumber})',
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.only(bottom: 40),
        children: [
          const PageHeader('Sobre'),
          const SizedBox(height: 22),
          Center(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(17),
              child: Image.asset(
                'assets/icon/shoko-editorial-1024.png',
                width: 76,
                height: 76,
                semanticLabel: 'Ícone do Shoko',
              ),
            ),
          ),
          const SizedBox(height: 10),
          Center(
            child: Semantics(
              label: 'Shoko',
              child: ExcludeSemantics(
                child: Text.rich(
                  TextSpan(
                    text: 'shoko',
                    children: [
                      TextSpan(
                        text: '.',
                        style: TextStyle(color: accentText),
                      ),
                    ],
                  ),
                  style: GoogleFonts.instrumentSerif(fontSize: 34, height: 1),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Center(
            child: Text(
              _version,
              style: TextStyle(fontSize: 13, color: palette.muted),
            ),
          ),
          const GroupTitle('O APP'),
          GroupCard(
            children: [
              SettingRow(
                Symbols.new_releases_rounded,
                'Novidades desta versão',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(builder: (_) => const WhatsNewPage()),
                ),
              ),
            ],
          ),
          const GroupTitle('LEGAL'),
          GroupCard(
            children: [
              SettingRow(
                Symbols.gavel_rounded,
                'Termos de uso',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        const LegalPage('Termos de uso', LegalPage.terms),
                  ),
                ),
              ),
              SettingRow(
                Symbols.shield_rounded,
                'Política de privacidade',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        const LegalPage('Privacidade', LegalPage.privacy),
                  ),
                ),
              ),
              SettingRow(
                Symbols.code_rounded,
                'Licenças de código aberto',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(builder: (_) => const LicensesPage()),
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 18, 22, 0),
            child: Text(
              'O Shoko não hospeda obras de terceiros.\n© 2026 Shoko',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, height: 1.5, color: shokoDim),
            ),
          ),
        ],
      ),
    ),
  );
}
