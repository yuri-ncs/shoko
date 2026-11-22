import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'checker.dart';
import 'backup_page.dart';
import 'banner.dart';
import 'browser_client.dart';
import 'db.dart';
import 'lock.dart';
import 'freewebnovel.dart' show httpClient;
import 'shell.dart';
import 'sources.dart';
import 'shelves.dart';
import 'novel_page.dart';
import 'onboarding_page.dart';
import 'session.dart';
import 'settings_page.dart';
import 'reader_page.dart';
import 'theme.dart';
import 'tour.dart';

late final Db db;
final navigatorKey = GlobalKey<NavigatorState>();

/// Abre a tela da novel; se ela não existe mais (notificação antiga), não faz nada.
/// Abre a obra tocada na notificação; com [read] ("Ler agora"), vai direto
/// ao capítulo onde você parou, ou ao seguinte se ele já foi lido.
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
  await db.purgePreviews();
  await loadSources(db);
  httpClient = BrowserClient(await customUserAgent(db));
  applyAppearance(
    theme: await db.getSetting(appThemeKey) ?? 'dark',
    accentLabel: await db.getSetting(appAccentKey) ?? 'Coral',
    platform: WidgetsBinding.instance.platformDispatcher.platformBrightness,
  );
  await initNotifications(openNovel);
  final launch = await launchTarget();
  anonymous.value = await db.getSetting(alwaysAnonymousKey) == '1';
  watchConnectivity();
  await applyWindowSecure();
  runApp(const ShokoApp());
  final firstRun =
      await db.getSetting(onboardedKey) != '1' && (await db.novels()).isEmpty;
  WidgetsBinding.instance.addPostFrameCallback((_) async {
    // Primeiro uso: apresentação antes de tudo. Quem já tem biblioteca não vê.
    if (firstRun) {
      await navigatorKey.currentState?.push(
        PageRouteBuilder<void>(
          pageBuilder: (_, _, _) => const OnboardingPage(),
          transitionDuration: Duration.zero,
        ),
      );
    }
    await lockIfNeeded();
    unawaited(runTourIfAsked());
    // Novidades (tela 53): uma vez depois de atualizar; instalação nova só anota a versão.
    final version = (await PackageInfo.fromPlatform()).version;
    final seen = await db.getSetting(seenVersionKey);
    await db.setSetting(seenVersionKey, version);
    if (seen != null && seen != version) {
      await navigatorKey.currentState?.push(
        MaterialPageRoute<void>(builder: (_) => const WhatsNewPage()),
      );
    }
  });
  unawaited(scheduleDaily(db));
  // Trocar de aba recarrega as telas: o que mudou numa aparece na outra.
  shellTab.addListener(() => libraryChanged.value++);
  // Diagnóstico: uma checagem em segundo plano pedida de fora do app.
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
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) noteAppPaused();
    if (state == AppLifecycleState.resumed) {
      lockIfNeeded(resumed: true);
      _checkNow();
    }
  }

  /// Tema "Sistema": acompanha o aparelho quando ele troca entre claro e escuro.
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
      locale: const Locale('pt', 'BR'),
      supportedLocales: const [Locale('pt', 'BR')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      navigatorKey: navigatorKey,
      navigatorObservers: [_RefreshOnBack()],
      theme: buildShokoTheme(),
      home: const Shell(),
    ),
  );
}

/// Procura capítulos novos ao abrir e ao voltar para o app (ver [checkOnOpen]).
void _checkNow() {
  unawaited(maybeAutoBackup(db));
  _checkOnOpen();
}

void _checkOnOpen() => unawaited(
  checkOnOpen(db, onNew: announceNew, onDone: () => libraryChanged.value++),
);

/// Voltar de qualquer tela recarrega as abas: o que mudou lá dentro (progresso,
/// downloads, ajustes) aparece na hora, sem depender de cada tela avisar.
class _RefreshOnBack extends NavigatorObserver {
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      libraryChanged.value++;
}
