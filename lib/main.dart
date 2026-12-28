import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'app_update_dialog.dart';
import 'checker.dart';
import 'backup_page.dart';
import 'appearance_page.dart' show appIconKey;
import 'banner.dart';
import 'db.dart';
import 'l10n.dart';
import 'lock.dart';
import 'shell.dart';
import 'shortcuts.dart';
import 'sources.dart';
import 'shelves.dart';
import 'novel_page.dart';
import 'onboarding_page.dart';
import 'page_images.dart' show pageImages;
import 'settings_page.dart';
import 'reader_page.dart';
import 'theme.dart';
import 'tour.dart';

late final Db db;
final navigatorKey = GlobalKey<NavigatorState>();

/// Opens the novel's screen; if it no longer exists (old notification), does
/// nothing. Opens the novel tapped in the notification; with [read] ("Read
/// now"), goes straight to the chapter where you stopped, or to the next
/// one if it has already been read.
Future<void> openNovel(int novelId, [bool read = false]) async {
  final novel = await db.novel(novelId);
  if (novel == null) return;
  final ord = novel.pointerOrd == 0
      ? 1
      : novel.pointerDone && novel.pointerOrd < novel.total
      ? novel.pointerOrd + 1
      : novel.pointerOrd;
  navigatorKey.currentState?.push(
    MaterialPageRoute<void>(
      builder: (_) => read
          ? ReaderPage(novelId: novelId, ord: ord)
          : NovelPage(novelId: novelId),
    ),
  );
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  db = await Db.open();
  applyLanguage(await db.getSetting(appLanguageKey));
  await db.purgePreviews();
  await loadSources(db);
  applyAppearance(
    theme: await db.getSetting(appThemeKey) ?? 'dark',
    accentLabel: await db.getSetting(appAccentKey) ?? 'Coral',
    platform: WidgetsBinding.instance.platformDispatcher.platformBrightness,
  );
  applyTextSize(await db.getSetting(appTextSizeKey));
  await initNotifications(openNovel, _openAppUpdate);
  final launch = await launchTarget(onAppUpdate: () => _updateRequested = true);
  anonymous.value = await db.getSetting(alwaysAnonymousKey) == '1';
  watchConnectivity();
  await applyWindowSecure();
  // Database version 16 renamed the chosen launcher icon: enable the new name.
  if (await db.getSetting(reapplyIconKey) == '1') {
    try {
      await const MethodChannel(
        'shoko/window',
      ).invokeMethod('icon', await db.getSetting(appIconKey));
      await db.setSetting(reapplyIconKey, '0');
    } on PlatformException {
      // tries again on the next open
    } on MissingPluginException {
      // not Android
    }
  }
  // Locked from the first frame: nothing shows, and a notification or
  // shortcut target opens behind the lock.
  await lockIfNeeded();
  runApp(const ShokoApp());
  final firstRun =
      await db.getSetting(onboardedKey) != '1' && (await db.novels()).isEmpty;
  WidgetsBinding.instance.addPostFrameCallback((_) async {
    _canOpenBackup = true;
    await _openBackup();
    // First use: onboarding before anything else. Those who already have a
    // library don't see it.
    if (firstRun && (await db.novels()).isEmpty) {
      await navigatorKey.currentState?.push(
        PageRouteBuilder<void>(
          pageBuilder: (_, _, _) => const OnboardingPage(),
          transitionDuration: Duration.zero,
        ),
      );
    }
    await lockIfNeeded();
    // After the lock: a shortcut that opened the app goes in behind it.
    unawaited(initShortcuts((id) => openNovel(id, true)));
    unawaited(updateShortcuts(db));
    unawaited(runTourIfAsked());
    unawaited(pageImages.sweep()); // the page picture cache: age and size cap
    // What's new (screen 53): once after updating; a fresh install only
    // records the version.
    final version = (await PackageInfo.fromPlatform()).version;
    final seen = await db.getSetting(seenVersionKey);
    await db.setSetting(seenVersionKey, version);
    if (seen != null && seen != version) {
      await navigatorKey.currentState?.push(
        MaterialPageRoute<void>(builder: (_) => const WhatsNewPage()),
      );
    }
    _checkAppVersion();
  });
  unawaited(scheduleDaily(db));
  // Switching tabs reloads the screens: what changed in one shows in the other.
  shellTab.addListener(() => libraryChanged.value++);
  // Diagnostics: a background check requested from outside the app.
  if (kDebugMode && await db.getSetting('debug_bg_once') == '1') {
    await db.setSetting('debug_bg_once', '0');
    unawaited(runBackgroundCheckNow());
    return;
  }
  _checkNow();
  if (launch != null) {
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => openNovel(launch.$1, launch.$2),
    );
  }
}

class ShokoApp extends StatefulWidget {
  const ShokoApp({super.key});

  @override
  State<ShokoApp> createState() => _ShokoAppState();
}

class _ShokoAppState extends State<ShokoApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    backupChannel.setMethodCallHandler((call) async {
      if (call.method == 'open') {
        _backupRequested = true;
        await _openBackup();
      }
    });
    appLocked.addListener(_onUnlocked);
  }

  @override
  void dispose() {
    backupChannel.setMethodCallHandler(null);
    appLocked.removeListener(_onUnlocked);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) noteAppPaused();
    if (state == AppLifecycleState.resumed) {
      unawaited(lockIfNeeded(resumed: true).then((_) => _onUnlocked()));
      _checkNow();
    }
  }

  /// Back does nothing while locked, as before the lock left the Navigator.
  // shortcut: a predictive back gesture still pops the route under the lock
  // (invisible until unlocked); block it if that annoys.
  @override
  Future<bool> didPopRoute() async => appLocked.value;

  /// "System" theme: follows the device when it switches between light and
  /// dark.
  @override
  void didChangePlatformBrightness() {
    if (appThemeId == 'system') {
      applyAppearance(
        theme: 'system',
        accentLabel: accentName,
        platform: WidgetsBinding.instance.platformDispatcher.platformBrightness,
      );
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: appearance,
    builder: (_, _, _) => MaterialApp(
      title: 'Shoko',
      locale: appLang == 'pt' ? const Locale('pt', 'BR') : const Locale('en'),
      supportedLocales: const [Locale('en'), Locale('pt', 'BR')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      navigatorKey: navigatorKey,
      builder: (context, child) =>
          withAppTextSize(context, lockGate(context, child)),
      navigatorObservers: [_RefreshOnBack(), pageRoutes],
      theme: buildShokoTheme(),
      scrollBehavior: const GlowScroll(),
      home: const Shell(),
    ),
  );
}

bool _backupRequested = true, _canOpenBackup = false, _openingBackup = false;

Future<void> _openBackup() async {
  if (!_canOpenBackup ||
      _openingBackup ||
      appLocked.value ||
      WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
    return;
  }
  final context = navigatorKey.currentState?.overlay?.context;
  if (context == null) return;
  _openingBackup = true;
  try {
    while (_backupRequested && !appLocked.value && context.mounted) {
      _backupRequested = false;
      await takeBackup(context);
    }
  } finally {
    _openingBackup = false;
  }
}

void _onUnlocked() {
  if (_backupRequested) {
    unawaited(_openBackup());
  } else if (!_openingBackup) {
    _checkAppVersion();
  }
}

bool _updateRequested = false;

void _openAppUpdate() {
  _updateRequested = true;
  _checkAppVersion();
}

void _checkAppVersion() {
  final nav = navigatorKey.currentState;
  if (nav == null || appLocked.value || (nav.canPop() && !_updateRequested)) {
    return;
  }
  if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
    return;
  }
  final context = nav.overlay?.context;
  if (context == null) return;
  final manual = _updateRequested;
  _updateRequested = false;
  unawaited(checkAppUpdate(context, db, automatic: !manual));
}

/// Looks for new chapters when opening and returning to the app (see
/// [checkOnOpen]).
void _checkNow() {
  unawaited(maybeAutoBackup(db));
  _checkOnOpen();
}

void _checkOnOpen() => unawaited(
  checkOnOpen(db, onNew: announceNew, onDone: () => libraryChanged.value++),
);

/// Going back from any screen reloads the tabs: what changed in there
/// (progress, downloads, settings) shows right away, without relying on each
/// screen to notify.
class _RefreshOnBack extends NavigatorObserver {
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      libraryChanged.value++;
}
