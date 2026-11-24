/// Checking for new chapters, notifications and the daily task.
library;

import 'dart:convert';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;
import 'package:workmanager/workmanager.dart';

import 'db.dart';
import 'freewebnovel.dart';
import 'browser_client.dart';
import 'models.dart';
import 'session.dart';
import 'source.dart';
import 'sources.dart';
import 'theme.dart' show notificationsEnabledKey;
import 'translator.dart';

const _dailyTask = 'daily-check';

/// The source of [novel]. Throws [SourceMissing] if it is no longer installed.
/// [client] only exists for the built-in source's tests.
Source sourceOf(
  NovelRow novel, {
  http.Client? client,
  SourceRegistry? registry,
}) {
  if (client != null && novel.source == builtinSourceId) {
    return FreewebnovelSource(client: client);
  }
  return (registry ?? sourceRegistry).byId(novel.source) ??
      (throw SourceMissing(novel.source));
}

/// Novels from a Portuguese source are already in the reading language:
/// automatic translation doesn't run for them.
bool translatesSource(Source source) =>
    !source.lang.toLowerCase().startsWith('pt');

/// Returns how many new chapters went in. On any failure, propagates the
/// exception without having touched the database.
Future<int> checkNovel(
  Db db,
  NovelRow novel, {
  http.Client? client,
  DateTime? now,
  Source? source,
}) async {
  final src = source ?? sourceOf(novel, client: client);
  final info = await src.novel(novel.slug);
  await db.saveMeta(novel.id, info);
  if (info.latestChapterUrl == novel.latestUrl) {
    await db.markChecked(novel.id, now ?? DateTime.now());
    return 0;
  }
  final last = await db.lastChapterUrl(novel.id);
  final fresh = await src.chapters(novel.slug, afterUrl: last);
  // Only considers the page caught up when the index already has the
  // announced chapter; otherwise the next check tries again.
  final caughtUp = fresh.isNotEmpty && fresh.last.url == info.latestChapterUrl;
  // appendChapters ignores what already exists: two simultaneous checks don't
  // duplicate.
  return db.appendChapters(
    novel.id,
    fresh,
    caughtUp ? info.latestChapterUrl : novel.latestUrl,
    now ?? DateTime.now(),
  );
}

/// Download in progress, so the navigation island can show the progress.
class DownloadStatus {
  final String title;
  final int done, total;
  final int novelId;
  const DownloadStatus(this.title, this.done, this.total, [this.novelId = 0]);
}

final downloadStatus = ValueNotifier<DownloadStatus?>(null);

/// "Pausar tudo" on the Downloads tab: the loop waits between chapters while
/// this is true.
final downloadPaused = ValueNotifier<bool>(false);

/// Settings for automatic updates (screen 45) and downloads (screen 47).
const checkEveryKey =
        'check_every', // hours: '0' turns it off, 12, 24 (default) or 168
    checkWifiKey = 'check_wifi',
    checkReadingOnlyKey = 'check_reading_only',
    checkSkipDoneKey =
        'check_skip_done', // on by default
    downloadNextKey =
        'dl_next', // how many to download when a new chapter comes out
    downloadShelvesKey =
        'dl_new_shelves'; // JSON; absent = all categories

/// How many hours between checks when the owner hasn't chosen. Once a day
/// wasn't enough: the chapter came out in the morning and the notification
/// only came at night.
const defaultCheckHours = 3;
const _scheduledHoursKey = 'scheduled_hours';

/// The "Baixar só no Wi-Fi" setting.
const wifiOnlyKey = 'wifi_only';

/// False when the setting is on and the device is on mobile data only.
Future<bool> downloadAllowed(Db db) async {
  if (await db.getSetting(wifiOnlyKey) != '1') return true;
  final net = await Connectivity().checkConnectivity();
  return net.contains(ConnectivityResult.wifi) ||
      net.contains(ConnectivityResult.ethernet);
}

/// Downloads the text of the next chapters without text after [afterOrd].
/// Stops at the first failure (the reader downloads on open) and returns how
/// many it downloaded. With [translate], each downloaded chapter is translated
/// right away; if the translation fails, the original stays stored and the
/// reader translates on open.
Future<int> downloadChapters(
  Db db,
  int novelId, {
  required int afterOrd,
  int limit = 20,
  http.Client? client,
  Duration gap = const Duration(seconds: 1),
  Future<String> Function(String text)? translate,
  SourceRegistry? registry,
  Set<int>? ords,
}) async {
  if (!await downloadAllowed(db)) return 0;
  final novel = await db.novel(novelId);
  if (novel == null) return 0;
  final Source src;
  try {
    src = sourceOf(novel, client: client, registry: registry);
  } on SourceMissing {
    return 0; // "sem fonte" novel: nowhere to download from
  }
  if (!translatesSource(src)) translate = null;
  // With [ords], downloads only the chosen chapters (afterOrd and limit don't
  // apply).
  final pending = ords == null
      ? await db.chaptersToDownload(novelId, afterOrd, limit)
      : await db.chaptersToDownload(novelId, 0, ords.length, ords: ords);
  if (pending.isEmpty) return 0;
  final title = novel.title;
  var done = 0;
  try {
    for (final c in pending) {
      downloadStatus.value = DownloadStatus(
        title,
        done,
        pending.length,
        novelId,
      );
      while (downloadPaused.value) {
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      if (done > 0) await Future<void>.delayed(gap); // don't hammer the site
      try {
        final fetched = await src.chapter(c.url);
        final text = fetched.text;
        await db.saveContent(c.id, text, published: fetched.date);
        if (translate != null) {
          try {
            await db.saveTranslation(c.id, await translate(text));
          } on Exception catch (e) {
            translate = null; // translator down: don't insist on the next ones
            await db.addLog('AVISO', 'Tradução', '$title, cap. ${c.ord}: $e');
          }
        }
      } on Exception catch (e) {
        await db.addLog(
          'ERRO',
          'Download',
          '$title, cap. ${c.ord}: ${e is FetchException ? e.message : e}',
        );
        break;
      }
      done++;
    }
  } finally {
    downloadStatus.value = null;
    downloadPaused.value = false;
  }
  if (done > 0) {
    await db.addEvent(
      novelId,
      'download',
      title,
      done == 1 ? '1 capítulo baixado' : '$done capítulos baixados',
      DateTime.now(),
    );
  }
  return done;
}

class CheckResult {
  final Map<NovelRow, int> added;
  final int failed;

  /// Sources that asked for a browser check: the UI can offer to solve it.
  final Set<String> blockedSources;

  /// Novels skipped because their source is no longer installed.
  final int missing;
  const CheckResult(
    this.added,
    this.failed,
    this.blockedSources, {
    this.missing = 0,
  });

  bool get blocked => blockedSources.isNotEmpty;
}

/// [onNew] is called as soon as a novel gets chapters, before moving on to
/// the next: if the check aborts later, its notification has already gone out.
Future<CheckResult> checkAll(
  Db db, {
  http.Client? client,
  Duration gap = const Duration(seconds: 2),
  Future<void> Function(NovelRow novel, int count)? onNew,
  void Function(int done, int total)? onProgress,
  bool announceDownloads = false,
  SourceRegistry? registry,
}) async {
  final added = <NovelRow, int>{};
  var failed = 0, missing = 0;
  final blocked = <String>{};
  // Consecutive failures per source in this run: at two, the rest of it is
  // skipped.
  final streak = <String, int>{};
  final readingOnly = await db.getSetting(checkReadingOnlyKey) == '1';
  final skipDone = await db.getSetting(checkSkipDoneKey) != '0';
  final novels = (await db.novels())
      .where(
        (n) =>
            !(readingOnly && n.shelf != 'Lendo') &&
            !(skipDone && n.shelf == 'Concluídos'),
      )
      .toList();
  final next = int.tryParse(await db.getSetting(downloadNextKey) ?? '') ?? 10;
  final rawShelves = await db.getSetting(downloadShelvesKey);
  final dlShelves = rawShelves == null
      ? null
      : (jsonDecode(rawShelves) as List).cast<String>();
  onProgress?.call(0, novels.length);
  for (final (i, novel) in novels.indexed) {
    final Source src;
    try {
      src = sourceOf(novel, client: client, registry: registry);
    } on SourceMissing {
      missing++;
      onProgress?.call(i + 1, novels.length);
      continue;
    }
    if ((streak[src.id] ?? 0) >= 2) {
      // The source already failed twice in a row: don't waste time on the
      // rest of it.
      failed++;
      onProgress?.call(i + 1, novels.length);
      continue;
    }
    if (i > 0) await Future<void>.delayed(gap); // don't hammer the site
    try {
      final n = await checkNovel(db, novel, source: src);
      streak[src.id] = 0;
      if (n > 0) {
        added[novel] = n;
        await db.addEvent(
          novel.id,
          'chapters',
          novel.title,
          n == 1 ? '1 capítulo novo' : '$n capítulos novos',
          DateTime.now(),
        );
        await onNew?.call(novel, n);
        // After the notification: gets the next chapters ready to read offline.
        if (next > 0 &&
            (dlShelves == null || dlShelves.contains(novel.shelf))) {
          final got = await downloadChapters(
            db,
            novel.id,
            afterOrd: novel.pointerOrd,
            limit: next,
            client: client,
            gap: gap,
            translate: await autoTranslator(db),
            registry: registry,
          );
          if (announceDownloads && got > 0) {
            await notifyDownloaded(db, novel.title, got);
          }
        }
      }
    } on FetchException catch (e) {
      failed++;
      streak[src.id] = (streak[src.id] ?? 0) + 1;
      if (e.blocked) blocked.add(src.id);
      await db.addLog(
        'ERRO',
        'Atualização',
        '${novel.title} (${src.name}): ${e.message}',
      );
    } on Exception catch (e) {
      // A failure in one novel must not block the others. A broken page is
      // that novel's problem, not the source's: it doesn't count toward
      // skipping the rest.
      failed++;
      await db.addLog(
        'ERRO',
        'Atualização',
        '${novel.title} (${src.name}): $e',
      );
    }
    onProgress?.call(i + 1, novels.length);
  }
  return CheckResult(added, failed, blocked, missing: missing);
}

String notificationText(String title, int count) =>
    '$title: $count ${count == 1 ? 'capítulo novo' : 'capítulos novos'}';

// ----------------------------------------------------------- notifications

/// Settings of screen 12.
const notifyNewKey =
        'notify_new', // new chapters; on by default
    notifyDownloadsKey =
        'notify_downloads', // finished downloads
    notifyDeliveryKey =
        'notify_delivery', // 'now' | 'daily' | 'weekly'
    notifyQuietKey = 'notify_quiet'; // quiet hours (10pm–8am)
const _digestKey = 'digest_pending', _digestDayKey = 'digest_day';

/// Between 22:00 and 08:00.
bool inQuietHours(DateTime t) => t.hour >= 22 || t.hour < 8;

/// The digest goes out once a day (or only on Sunday), on the first check
/// after 7pm. [lastDay] is the day of the last digest, like "2026-11-22".
bool digestDue(String delivery, DateTime now, String? lastDay) {
  if (delivery != 'daily' && delivery != 'weekly') return false;
  if (now.hour < 19 || lastDay == _day(now)) return false;
  return delivery == 'daily' || now.weekday == DateTime.sunday;
}

String _day(DateTime t) => '${t.year}-${t.month}-${t.day}';

/// "Novel · Cap. 143" and the sentence with the chapter's name and how many
/// are waiting.
(String, String) chapterNotification(
  String title,
  int latestOrd,
  String latestTitle,
  int pointerOrd,
  int waiting,
) => (
  '$title · Cap. $latestOrd',
  '“$latestTitle” saiu. '
      '${pointerOrd > 0 ? 'Você parou no cap. $pointerOrd — ' : ''}'
      '${waiting == 1 ? 'tem 1 te esperando' : 'tem $waiting te esperando'}.',
);

final _plugin = FlutterLocalNotificationsPlugin();

int? _novelId(NotificationResponse? r) => int.tryParse(r?.payload ?? '');

/// [onTap] receives the novel and whether the tap was on "Ler agora".
Future<void> initNotifications([
  void Function(int novelId, bool read)? onTap,
]) => _plugin.initialize(
  settings: const InitializationSettings(
    android: AndroidInitializationSettings('@mipmap/ic_launcher'),
  ),
  onDidReceiveNotificationResponse: (r) {
    final id = _novelId(r);
    if (id != null) onTap?.call(id, r.actionId == 'read');
  },
  onDidReceiveBackgroundNotificationResponse: notificationAction,
);

/// Actions that don't open the app ("Baixar" and "Silenciar"), handled in the
/// background.
@pragma('vm:entry-point')
Future<void> notificationAction(NotificationResponse r) async {
  final id = _novelId(r);
  if (id == null) return;
  WidgetsFlutterBinding.ensureInitialized();
  final db = await Db.open();
  await loadSources(db);
  try {
    if (r.actionId == 'mute') {
      await db.setNotifyLevel(id, 0);
    } else if (r.actionId == 'download') {
      final novel = await db.novel(id);
      if (novel == null) return;
      httpClient = BrowserClient(await customUserAgent(db));
      await downloadChapters(db, id, afterOrd: novel.pointerOrd);
    }
    await _plugin.cancel(id: id);
  } on Object catch (e) {
    await db.addLog('ERRO', 'Notificação', '${r.actionId}: $e');
  } finally {
    await db.close();
  }
}

/// Channel according to the novel's bell and the quiet hours.
AndroidNotificationDetails _channel({
  bool priority = false,
  bool quiet = false,
}) => quiet
    ? const AndroidNotificationDetails(
        'new_chapters_quiet',
        'Capítulos novos (silencioso)',
        importance: Importance.low,
        priority: Priority.low,
        playSound: false,
        enableVibration: false,
      )
    : priority
    ? const AndroidNotificationDetails(
        'new_chapters_priority',
        'Capítulos novos (prioridade)',
        importance: Importance.max,
        priority: Priority.max,
      )
    : const AndroidNotificationDetails('new_chapters', 'Capítulos novos');

/// Rich notification of screen 13: title, sentence, cover and the three
/// actions.
Future<void> notifyNew(
  NovelRow novel,
  int count, {
  ChapterRow? latest,
  bool quiet = false,
}) {
  final base = _channel(priority: novel.notifyLevel == 2, quiet: quiet);
  final (title, body) = latest == null
      ? (notificationText(novel.title, count), null)
      : chapterNotification(
          novel.title,
          latest.ord,
          latest.title,
          novel.pointerOrd,
          novel.unread + count,
        );
  final cover = novel.cover;
  return _plugin.show(
    id: novel.id,
    title: title,
    body: body,
    notificationDetails: NotificationDetails(
      android: AndroidNotificationDetails(
        base.channelId,
        base.channelName,
        importance: base.importance,
        priority: base.priority,
        playSound: base.playSound,
        enableVibration: base.enableVibration,
        largeIcon: cover == null ? null : ByteArrayAndroidBitmap(cover),
        styleInformation: body == null ? null : BigTextStyleInformation(body),
        actions: const [
          AndroidNotificationAction(
            'read',
            'Ler agora',
            showsUserInterface: true,
          ),
          AndroidNotificationAction('download', 'Baixar'),
          AndroidNotificationAction('mute', 'Silenciar'),
        ],
      ),
    ),
    payload: '${novel.id}',
  );
}

/// Notifies about new chapters respecting the master switch, "Novos
/// capítulos", the novel's bell, the delivery (immediate or digest) and the
/// quiet hours.
Future<void> notifyIfAllowed(Db db, NovelRow novel, int count) async {
  if (novel.notifyLevel == 0 ||
      await db.getSetting(notificationsEnabledKey) == '0' ||
      await db.getSetting(notifyNewKey) == '0') {
    return;
  }
  final delivery = await db.getSetting(notifyDeliveryKey) ?? 'now';
  // Priority bypasses the digest: that's what it is for.
  if (delivery != 'now' && novel.notifyLevel != 2) {
    final pending = _pending(await db.getSetting(_digestKey));
    pending[novel.title] = (pending[novel.title] ?? 0) + count;
    await db.setSetting(_digestKey, jsonEncode(pending));
    return;
  }
  final chapters = await db.chapters(novel.id);
  await notifyNew(
    novel,
    count,
    latest: chapters.isEmpty ? null : chapters.first,
    quiet:
        await db.getSetting(notifyQuietKey) == '1' &&
        inQuietHours(DateTime.now()),
  );
}

Map<String, int> _pending(String? raw) {
  try {
    return (jsonDecode(raw ?? '{}') as Map).map(
      (k, v) => MapEntry(k as String, v as int),
    );
  } on Object {
    return {};
  }
}

/// "Resumo do dia · N capítulos novos", when it's time and there is something
/// to tell.
Future<void> maybeSendDigest(Db db, {DateTime? now}) async {
  final t = now ?? DateTime.now();
  final delivery = await db.getSetting(notifyDeliveryKey) ?? 'now';
  if (!digestDue(delivery, t, await db.getSetting(_digestDayKey))) return;
  final pending = _pending(await db.getSetting(_digestKey));
  if (pending.isEmpty) return;
  final total = pending.values.fold<int>(0, (a, b) => a + b);
  await db.setSetting(_digestKey, '{}');
  await db.setSetting(_digestDayKey, _day(t));
  final quiet = await db.getSetting(notifyQuietKey) == '1' && inQuietHours(t);
  await _plugin.show(
    id: 0,
    title:
        '${delivery == 'weekly' ? 'Resumo da semana' : 'Resumo do dia'} · $total ${total == 1 ? 'capítulo novo' : 'capítulos novos'}',
    body: '${pending.keys.join(', ')}.',
    notificationDetails: NotificationDetails(android: _channel(quiet: quiet)),
  );
}

/// "Download concluído", when the setting is on (automatic downloads only).
Future<void> notifyDownloaded(Db db, String title, int count) async {
  if (await db.getSetting(notificationsEnabledKey) == '0' ||
      await db.getSetting(notifyDownloadsKey) != '1') {
    return;
  }
  await _plugin.show(
    id: 1 << 20,
    title: 'Download concluído',
    body:
        '$title · $count ${count == 1 ? 'capítulo pronto' : 'capítulos prontos'} para ler offline.',
    notificationDetails: NotificationDetails(
      android: _channel(quiet: inQuietHours(DateTime.now())),
    ),
  );
}

/// Id of the novel, if the app was opened by tapping a notification.
Future<(int, bool)?> launchTarget() async {
  final d = await _plugin.getNotificationAppLaunchDetails();
  if (d?.didNotificationLaunchApp != true) return null;
  final id = _novelId(d!.notificationResponse);
  return id == null ? null : (id, d.notificationResponse?.actionId == 'read');
}

Future<bool> notificationsEnabled() async =>
    await _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.areNotificationsEnabled() ??
    false;

Future<bool> requestNotificationPermission() async =>
    await _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.requestNotificationsPermission() ??
    false;

// --------------------------------------------------------------- daily task

bool _autoChecking = false;
const _lastAutoCheckKey = 'last_auto_check';

/// Check when opening or returning to the app: at most one per hour, and only
/// if automatic updates aren't turned off. The background task runs once a
/// day at whatever time Android picks; without this, a chapter released in
/// the morning only showed up at night.
Future<void> checkOnOpen(
  Db db, {
  Future<void> Function(NovelRow novel, int count)? onNew,
  VoidCallback? onDone,
}) async {
  if (_autoChecking || await db.getSetting(checkEveryKey) == '0') return;
  final last = int.tryParse(await db.getSetting(_lastAutoCheckKey) ?? '') ?? 0;
  final now = DateTime.now().millisecondsSinceEpoch;
  if (now - last < const Duration(hours: 1).inMilliseconds) return;
  _autoChecking = true;
  try {
    await db.setSetting(_lastAutoCheckKey, '$now');
    final r = await checkAll(db, onNew: onNew);
    await maybeSendDigest(db);
    if (r.failed > 0) {
      await db.addLog(
        'AVISO',
        'Checagem ao abrir',
        '${r.failed} falha(s)${r.blocked ? ' — o site pediu verificação de navegador' : ''}',
      );
    }
  } on Object catch (e) {
    await db.addLog('ERRO', 'Checagem ao abrir', '$e');
  } finally {
    _autoChecking = false;
    onDone?.call();
  }
}

/// Runs now, once, the same check as the daily task — in the background, as
/// Android would. The result shows up in Avançado → Registros.
Future<void> runBackgroundCheckNow() async {
  await Workmanager().initialize(callbackDispatcher);
  await Workmanager().registerOneOffTask(
    'check-now',
    _dailyTask,
    constraints: Constraints(networkType: NetworkType.connected),
    existingWorkPolicy: ExistingWorkPolicy.replace,
  );
}

/// Schedules (or cancels) the background check according to the settings.
/// With [changed], reschedules even if it already exists (the owner changed
/// the interval or the Wi-Fi setting).
Future<void> scheduleDaily(Db db, {bool changed = false}) async {
  await Workmanager().initialize(callbackDispatcher);
  final hours =
      int.tryParse(await db.getSetting(checkEveryKey) ?? '') ??
      defaultCheckHours;
  // Interval differs from what is scheduled (including the new default, for
  // those coming from 24 h): reschedule instead of keeping the old one.
  if (await db.getSetting(_scheduledHoursKey) != '$hours') {
    changed = true;
    await db.setSetting(_scheduledHoursKey, '$hours');
  }
  if (hours <= 0) {
    await Workmanager().cancelByUniqueName(_dailyTask);
    return;
  }
  await Workmanager().registerPeriodicTask(
    _dailyTask,
    _dailyTask,
    frequency: Duration(hours: hours),
    constraints: Constraints(
      networkType: await db.getSetting(checkWifiKey) == '1'
          ? NetworkType.unmetered
          : NetworkType.connected,
    ),
    existingWorkPolicy: changed
        ? ExistingPeriodicWorkPolicy.update
        : ExistingPeriodicWorkPolicy.keep,
  );
}

/// Entry point of the background isolate.
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    WidgetsFlutterBinding.ensureInitialized();
    final db = await Db.open();
    await loadSources(db);
    try {
      await initNotifications();
      httpClient = BrowserClient(await customUserAgent(db));
      final r = await checkAll(
        db,
        onNew: (n, c) => notifyIfAllowed(db, n, c),
        announceDownloads: true,
      );
      await maybeSendDigest(db);
      // Leaves a trace of each run: without it there's no telling whether it
      // happened.
      final summary =
          '${r.added.length} obra(s) com capítulo novo, ${r.failed} falha(s)'
          '${r.blocked ? ' — o site pediu verificação de navegador' : ''}';
      await db.addLog(
        r.failed > 0 ? 'AVISO' : 'INFO',
        'Checagem automática',
        summary,
      );
      debugPrint('shoko: checagem automática: $summary');
      if (r.failed > 0) {
        await db.addEvent(
          null,
          'system',
          'Atualização',
          '${r.failed} ${r.failed == 1 ? 'obra não pôde' : 'obras não puderam'} ser checada${r.failed == 1 ? '' : 's'}',
          DateTime.now(),
        );
      }
    } on Object catch (e) {
      await db.addLog('ERRO', 'Checagem automática', 'não rodou: $e');
      debugPrint('shoko: checagem automática falhou: $e');
    } finally {
      await db.close();
    }
    return true; // partial failures are retried tomorrow
  });
}
