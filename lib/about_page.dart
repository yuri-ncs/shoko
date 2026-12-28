import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'app_update.dart';
import 'app_update_dialog.dart';
import 'checker.dart' show scheduleAppUpdates;
import 'main.dart' show db;
import 'l10n.dart';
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
  bool _auto = true;

  @override
  void initState() {
    super.initState();
    db.getSetting(autoUpdateKey).then((value) {
      if (mounted) setState(() => _auto = value != '0');
    });
    PackageInfo.fromPlatform().then((info) {
      if (mounted) {
        setState(
          () => _version = t('Version {version} (build {build})', {
            'version': info.version,
            'build': info.buildNumber,
          }),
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
          PageHeader(t('About')),
          const SizedBox(height: 22),
          Center(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(17),
              child: Image.asset(
                'assets/icon/shoko-editorial-1024.png',
                width: 76,
                height: 76,
                semanticLabel: t('Shoko icon'),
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
          GroupTitle(t('THE APP')),
          GroupCard(
            children: [
              ValueListenableBuilder<bool>(
                valueListenable: checkingAppUpdate,
                builder: (context, busy, _) => SettingRow(
                  Symbols.system_update_rounded,
                  busy ? t('Checking GitHub…') : t('Check for app updates'),
                  onTap: busy ? null : () => checkAppUpdate(context, db),
                ),
              ),
              SettingRow(
                Symbols.schedule_rounded,
                t('Automatic updates over Wi-Fi'),
                subtitle: t(
                  'Check GitHub daily and download updates over Wi-Fi. You decide when to install.',
                ),
                toggle: _auto,
                onToggle: (enabled) async {
                  await db.setSetting(autoUpdateKey, enabled ? '1' : '0');
                  if (mounted) setState(() => _auto = enabled);
                  await scheduleAppUpdates(db);
                },
              ),
              SettingRow(
                Symbols.new_releases_rounded,
                t("What's new in this version"),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(builder: (_) => const WhatsNewPage()),
                ),
              ),
            ],
          ),
          GroupTitle(t('LEGAL')),
          GroupCard(
            children: [
              SettingRow(
                Symbols.gavel_rounded,
                t('Terms of use'),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        LegalPage(t('Terms of use'), LegalPage.terms),
                  ),
                ),
              ),
              SettingRow(
                Symbols.shield_rounded,
                t('Privacy policy'),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => LegalPage(t('Privacy'), LegalPage.privacy),
                  ),
                ),
              ),
              SettingRow(
                Symbols.code_rounded,
                t('Open-source licenses'),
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
              t('Shoko does not host third-party works.\n© 2026 Shoko'),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, height: 1.5, color: shokoDim),
            ),
          ),
        ],
      ),
    ),
  );
}
