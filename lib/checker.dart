/// Checagem de capítulos novos, notificações e a tarefa diária.
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;
import 'package:workmanager/workmanager.dart';

import 'db.dart';
import 'freewebnovel.dart';
import 'browser_client.dart';
import 'models.dart';
import 'session.dart';

const _dailyTask = 'daily-check';

/// Devolve quantos capítulos novos entraram. Em qualquer falha, propaga a
/// exceção sem ter tocado no banco.
Future<int> checkNovel(Db db, NovelRow novel, {http.Client? client, DateTime? now}) async {
  final info = await fetchNovel(novel.slug, client: client);
  if (info.latestChapterUrl == novel.latestUrl) {
    await db.markChecked(novel.id, now ?? DateTime.now());
    return 0;
  }
  final last = await db.lastChapterUrl(novel.id);
  final fresh = last == null
      ? await fetchAllChapters(novel.slug, client: client)
      : await fetchNewChapters(novel.slug, last, client: client);
  // appendChapters ignora o que já existe: duas checagens simultâneas não duplicam.
  return db.appendChapters(novel.id, fresh, info.latestChapterUrl, now ?? DateTime.now());
}

class CheckResult {
  final Map<NovelRow, int> added;
  final int failed;

  /// Alguma falha foi verificação de navegador: a tela pode oferecer resolvê-la.
  final bool blocked;
  const CheckResult(this.added, this.failed, this.blocked);
}

Future<CheckResult> checkAll(Db db, {http.Client? client, Duration gap = const Duration(seconds: 2)}) async {
  final added = <NovelRow, int>{};
  var failed = 0, blocked = false;
  final novels = await db.novels();
  for (final (i, novel) in novels.indexed) {
    if (i > 0) await Future<void>.delayed(gap); // não martelar o site
    try {
      final n = await checkNovel(db, novel, client: client);
      if (n > 0) added[novel] = n;
    } on FetchException catch (e) {
      failed++;
      blocked = blocked || e.blocked;
    } on ParseException {
      failed++;
    }
  }
  return CheckResult(added, failed, blocked);
}

String notificationText(String title, int count) =>
    '$title: $count ${count == 1 ? 'capítulo novo' : 'capítulos novos'}';

// ------------------------------------------------------------ notificações

final _plugin = FlutterLocalNotificationsPlugin();

int? _novelId(NotificationResponse? r) => int.tryParse(r?.payload ?? '');

Future<void> initNotifications([void Function(int novelId)? onTap]) => _plugin.initialize(
      settings: const InitializationSettings(android: AndroidInitializationSettings('@mipmap/ic_launcher')),
      onDidReceiveNotificationResponse: (r) {
        final id = _novelId(r);
        if (id != null) onTap?.call(id);
      },
    );

Future<void> notifyNew(NovelRow novel, int count) => _plugin.show(
      id: novel.id,
      title: notificationText(novel.title, count),
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails('new_chapters', 'Capítulos novos'),
      ),
      payload: '${novel.id}',
    );

/// Id da novel, se o app foi aberto pelo toque numa notificação.
Future<int?> launchNovelId() async {
  final d = await _plugin.getNotificationAppLaunchDetails();
  return d?.didNotificationLaunchApp == true ? _novelId(d!.notificationResponse) : null;
}

Future<bool> requestNotificationPermission() async =>
    await _plugin
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
        ?.requestNotificationsPermission() ??
    false;

// ------------------------------------------------------------ tarefa diária

Future<void> scheduleDaily() async {
  await Workmanager().initialize(callbackDispatcher);
  await Workmanager().registerPeriodicTask(
    _dailyTask,
    _dailyTask,
    frequency: const Duration(hours: 24),
    constraints: Constraints(networkType: NetworkType.connected),
    existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
  );
}

/// Ponto de entrada do isolate de segundo plano.
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    WidgetsFlutterBinding.ensureInitialized();
    final db = await Db.open();
    try {
      await initNotifications();
      httpClient = BrowserClient(await customUserAgent(db));
      final result = await checkAll(db);
      for (final e in result.added.entries) {
        await notifyNew(e.key, e.value);
      }
    } finally {
      await db.close();
    }
    return true; // falhas parciais são tentadas de novo amanhã
  });
}
