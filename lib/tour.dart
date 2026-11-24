import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'about_page.dart';
import 'appearance_page.dart';
import 'backup_page.dart';
import 'history_page.dart';
import 'inbox_page.dart';
import 'language_page.dart';
import 'main.dart' show db, navigatorKey;
import 'notifications_page.dart';
import 'novel_page.dart';
import 'onboarding_page.dart';
import 'privacy_page.dart';
import 'reader_page.dart';
import 'settings_page.dart';
import 'settings_pages.dart';
import 'shell.dart' show shellTab;
import 'storage_page.dart';
import 'theme.dart';
import 'translation_settings.dart';
import 'updates_page.dart';

/// Tour of the screens, for visual checking without touching the device.
/// Starts when the app is opened with the `tour` extra (adb). At each screen,
/// prints `shoko-tour: <name>` to the log and waits: whoever is outside
/// captures the image.
Future<void> runTourIfAsked() async {
  bool asked;
  try {
    asked =
        await const MethodChannel('shoko/window').invokeMethod<bool>('tour') ??
        false;
  } on Object {
    asked = false;
  }
  if (!asked) return;
  final nav = navigatorKey.currentState;
  if (nav == null) return;
  const settle = Duration(milliseconds: 1400),
      hold = Duration(milliseconds: 1600);

  Future<void> shot(String name) async {
    await Future<void>.delayed(settle);
    debugPrint('shoko-tour: $name');
    await Future<void>.delayed(hold);
  }

  Future<void> page(String name, Widget widget) async {
    nav.push(MaterialPageRoute<void>(builder: (_) => widget));
    await shot(name);
    nav.popUntil((r) => r.isFirst);
  }

  const tabs = [
    '02-inicio',
    '03-biblioteca',
    '04-explorar',
    '09-downloads',
    '10-perfil',
  ];
  for (final (i, name) in tabs.indexed) {
    shellTab.value = i;
    await shot(name);
  }
  final novels = await db.novels();
  final novel = novels.isEmpty ? null : novels.first;
  if (novel != null) {
    await page('06-obra', NovelPage(novelId: novel.id));
    await page(
      '08-leitor',
      ReaderPage(
        novelId: novel.id,
        ord: novel.pointerOrd == 0 ? 1 : novel.pointerOrd,
      ),
    );
  }
  final pages = <(String, Widget)>[
    ('01-onboarding', const OnboardingPage()),
    ('11-aparencia', const AppearancePage()),
    ('12-notificacoes', const NotificationsPage()),
    ('15-backup', const BackupPage()),
    ('17-central', const InboxPage()),
    ('25-historico', const HistoryPage()),
    ('33-atualizacoes', const UpdatesPage()),
    ('34-armazenamento', const StoragePage()),
    ('35-sobre', const AboutPage()),
    ('37-privacidade', const PrivacyPage()),
    ('39-idioma', const LanguagePage()),
    ('42-configuracoes', const SettingsPage()),
    ('44-leitor-novel', const NovelReaderSettingsPage()),
    ('45-biblioteca', const LibrarySettingsPage()),
    ('46-categorias', const CategoriesPage()),
    ('47-downloads', const DownloadSettingsPage()),
    ('49-avancado', const AdvancedPage()),
    ('50-registros', const LogsPage()),
    ('51-alterar-pin', const ChangePinPage()),
    ('52-termos', const LegalPage('Termos de uso', LegalPage.terms)),
    ('53-novidades', const WhatsNewPage()),
    ('54-traducao', const TranslationPage()),
  ];
  for (final (name, widget) in pages) {
    await page(name, widget);
  }
  // Light theme, in memory only: the saved setting doesn't change.
  final theme = appThemeId, accentLabel = accentName;
  final platform =
      WidgetsBinding.instance.platformDispatcher.platformBrightness;
  applyAppearance(theme: 'light', accentLabel: accentLabel, platform: platform);
  shellTab.value = 0;
  await shot('40-inicio-claro');
  shellTab.value = 1;
  await shot('40-biblioteca-claro');
  if (novel != null) await page('41-obra-claro', NovelPage(novelId: novel.id));
  await page('42-configuracoes-claro', const SettingsPage());
  applyAppearance(theme: theme, accentLabel: accentLabel, platform: platform);
  shellTab.value = 0;
  debugPrint('shoko-tour: FIM');
}
