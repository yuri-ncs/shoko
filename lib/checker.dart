/// Checking for new chapters, notifications and the daily task.
library;

import 'dart:async';
import 'dart:convert';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:workmanager/workmanager.dart';

import 'app_update.dart';
import 'app_update_worker.dart';
import 'db.dart';
import 'l10n.dart';
import 'models.dart';
import 'page_images.dart' show pageImages;
import 'source.dart';
import 'sources.dart';
import 'theme.dart' show notificationsEnabledKey;
import 'translator.dart';

const _dailyTask = 'daily-check';
const _updateTask = 'shoko-app-update';
const _updateNotification = 1 << 21;

/// The source of [novel]. Throws [SourceMissing] if it is no longer installed.
Source sourceOf(NovelRow novel, {SourceRegistry? registry}) =>
    (registry ?? sourceRegistry).byId(novel.source) ??
    (throw SourceMissing(novel.source));

/// Novels from a source already in the language chapters are translated
/// into ([to]) need no translation: it doesn't run for them.
bool translatesSource(Source source, [String to = 'pt']) =>
    !source.lang.toLowerCase().startsWith(to.toLowerCase());

/// Novels whose first chapter list is still arriving, by id.
final chaptersLoading = ValueNotifier<Set<int>>(const {});

/// Changes every time a piece of a chapter list is stored, and when one ends:
/// the novel it belongs to, a counter, and the numbers the piece took (from
/// `first`, `length` of them; both 0 when the list ended).
final chaptersArrived =
    ValueNotifier<(int novelId, int count, int first, int length)>((
      0,
      0,
      0,
      0,
    ));

/// How many chapters a novel has, by id, when its source said so before the
/// whole list came. Only while the list is arriving.
final chaptersExpected = <int, int>{};

/// Why a novel's chapter list stopped arriving, by id, as the source put it.
/// Cleared when it is tried again.
final chaptersFailed = <int, String>{};

void _arrived(int novelId, [int first = 0, int length = 0]) =>
    chaptersArrived.value = (
      novelId,
      chaptersArrived.value.$2 + 1,
      first,
      length,
    );

/// Fetches a novel's first chapter list and stores it piece by piece, so the
/// novel can be opened (and read) before a long list has come whole. The novel
/// keeps an empty `latest_url` until it ends: that is what marks the list as
/// incomplete, and [checkNovel] finishes it. [latestUrl] is the newest chapter
/// the source announced.
Future<void> loadChapterList(
  Db db,
  NovelRow novel, {
  required String latestUrl,
  Source? source,
}) async {
  if (chaptersLoading.value.contains(novel.id)) return;
  chaptersLoading.value = {...chaptersLoading.value, novel.id};
  chaptersFailed.remove(novel.id);
  try {
    final src = source ?? sourceOf(novel);
    final Stream<ChapterPage> pages = src is PagedSource
        ? (src as PagedSource).chapterPages(
            novel.slug,
            near: novel.pointerOrd < 1 ? 1 : novel.pointerOrd,
          )
        : Stream.fromFuture(src.chapters(novel.slug)).map(
            (all) => (first: 1, chapters: all, guessed: false, total: null),
          );
    await for (final page in pages) {
      final total = page.total;
      if (total != null) chaptersExpected[novel.id] = total;
      // Novel gone (a preview that was closed): stop asking the site.
      if (!await db.addChapterPage(
        novel.id,
        page.chapters,
        first: page.first,
        guessed: page.guessed,
      )) {
        return;
      }
      _arrived(novel.id, page.first, page.chapters.length);
    }
    await db.setLatestUrl(novel.id, latestUrl);
  } on Exception catch (e) {
    chaptersFailed[novel.id] = switch (e) {
      FetchException(:final message) => message,
      ParseException(:final message) => message,
      _ => '$e',
    };
    rethrow;
  } finally {
    chaptersExpected.remove(novel.id);
    chaptersLoading.value = {...chaptersLoading.value}..remove(novel.id);
    _arrived(novel.id);
  }
}

/// Returns how many new chapters went in. On any failure, propagates the
/// exception without having touched the database.
Future<int> checkNovel(
  Db db,
  NovelRow novel, {
  DateTime? now,
  Source? source,
}) async {
  final src = source ?? sourceOf(novel);
  final info = await src.novel(novel.slug);
  await db.saveMeta(novel.id, info);
  // The first chapter list never finished arriving (no connection, app
  // closed): finish it. Those chapters aren't news.
  if (novel.latestUrl.isEmpty && info.latestChapterUrl.isNotEmpty) {
    await loadChapterList(
      db,
      novel,
      latestUrl: info.latestChapterUrl,
      source: src,
    );
    await db.markChecked(novel.id, now ?? DateTime.now());
    return 0;
  }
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
    requireLibrary: novel.inLibrary,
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

/// "Pause all" on the Downloads tab: the loop waits between chapters while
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
    downloadShelvesKey = 'dl_new_shelves'; // JSON; absent = all categories

/// How many hours between checks when the owner hasn't chosen. Once a day
/// wasn't enough: the chapter came out in the morning and the notification
/// only came at night.
const defaultCheckHours = 3;
const _scheduledHoursKey = 'scheduled_hours';

/// The "Download only on Wi-Fi" setting.
const wifiOnlyKey = 'wifi_only';

/// False when the setting is on and the device is on mobile data only.
Future<bool> downloadAllowed(Db db) async {
  if (await db.getSetting(wifiOnlyKey) != '1') return true;
  final net = await Connectivity().checkConnectivity();
  return net.contains(ConnectivityResult.wifi) ||
      net.contains(ConnectivityResult.ethernet);
}

/// Ends when the download running now ends; the next one waits for it.
Future<void> _downloadTurn = Future.value();

/// Downloads the text of the next chapters without text after [afterOrd].
/// Stops at the first failure (the reader downloads on open) and returns how
/// many it downloaded. With [translate], each downloaded chapter is translated
/// right away; if the translation fails, the original stays stored and the
/// reader translates on open. Downloads run one at a time: two of the same
/// novel would fetch the same chapters.
Future<int> downloadChapters(
  Db db,
  int novelId, {
  required int afterOrd,
  int limit = 20,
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
    src = sourceOf(novel, registry: registry);
  } on SourceMissing {
    return 0; // "no source" novel: nowhere to download from
  }
  // A chapter of pictures is stored picture by picture; there is no text to
  // translate.
  final pictures = src is PagesSource && (src as PagesSource).readsPages
      ? src as PagesSource
      : null;
  if (pictures != null || !translatesSource(src, await translateTo(db))) {
    translate = null;
  }
  Future<bool> removed() async =>
      novel.inLibrary && !await db.inLibrary(novelId);
  final title = novel.title;
  var done = 0;
  final previous = _downloadTurn, turn = Completer<void>();
  _downloadTurn = turn.future;
  try {
    await previous;
    // With [ords], downloads only the chosen chapters (afterOrd and limit
    // don't apply).
    final pending = ords == null
        ? await db.chaptersToDownload(novelId, afterOrd, limit)
        : await db.chaptersToDownload(novelId, 0, ords.length, ords: ords);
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
      // The phone may have left Wi-Fi since the download started.
      if (!await downloadAllowed(db)) break;
      // Removed from the library since it started.
      if (await removed()) break;
      try {
        if (pictures != null) {
          final pages = await pictures.pages(c.url);
          if (await removed()) break;
          await db.savePages(c.id, pages.length, (i) async {
            final page = pages[i];
            final bytes = await pageImages.get(
              page.image ?? await pictures.pageImage(page.url),
              referer: page.referer,
              cache: false,
            );
            if (await removed()) throw const _DownloadRemoved();
            return bytes;
          });
          done++;
          continue;
        }
        final fetched = await src.chapter(c.url);
        if (await removed()) break;
        final text = fetched.text;
        await db.saveContent(c.id, text, published: fetched.date);
        if (translate != null) {
          try {
            final translated = await translate(text);
            if (await removed()) break;
            await db.saveTranslation(c.id, translated);
          } on Exception catch (e) {
            translate = null; // translator down: don't insist on the next ones
            await db.addLog(
              logWarning,
              t('Translation'),
              t('{title}, ch. {n}: {e}', {'title': title, 'n': c.ord, 'e': e}),
            );
          }
        }
      } on _DownloadRemoved {
        break;
      } on Exception catch (e) {
        await db.addLog(
          logError,
          'Download',
          t('{title}, ch. {n}: {e}', {
            'title': title,
            'n': c.ord,
            'e': e is FetchException ? e.message : e,
          }),
        );
        break;
      }
      done++;
    }
  } finally {
    downloadStatus.value = null;
    downloadPaused.value = false;
    turn.complete();
  }
  if (await removed()) return 0;
  if (done > 0) {
    await db.addEvent(
      novelId,
      'download',
      title,
      done == 1
          ? t('1 chapter downloaded')
          : t('{n} chapters downloaded', {'n': done}),
      DateTime.now(),
    );
  }
  return done;
}

class _DownloadRemoved implements Exception {
  const _DownloadRemoved();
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

/// Novels a check in this isolate is on right now: another check running at
/// the same time (opening the app, then the Updates screen) skips them.
final _checking = <int>{};

/// [onNew] is called as soon as a novel gets chapters, before moving on to
/// the next: if the check aborts later, its notification has already gone out.
/// The novel checked longest ago goes first, and the automatic downloads wait
/// until every novel is checked: when a run is cut short, the next one carries
/// on where it stopped. Nothing new starts after [until].
Future<CheckResult> checkAll(
  Db db, {
  Duration gap = const Duration(seconds: 2),
  Future<void> Function(NovelRow novel, int count)? onNew,
  void Function(int done, int total)? onProgress,
  bool announceDownloads = false,
  SourceRegistry? registry,
  String? shelf,
  DateTime? until,
}) async {
  final started = DateTime.now();
  bool outOfTime() => until != null && DateTime.now().isAfter(until);
  final added = <NovelRow, int>{};
  var failed = 0, missing = 0;
  final blocked = <String>{};
  // Consecutive failures per source in this run: at two, the rest of it is
  // skipped.
  final streak = <String, int>{};
  final readingOnly = await db.getSetting(checkReadingOnlyKey) == '1';
  final skipDone = await db.getSetting(checkSkipDoneKey) != '0';
  // A category asked for by hand is checked whole: the automatic check's
  // filters don't apply to it.
  final novels =
      (await db.novels())
          .where((n) => !isLocalBook(n.source))
          .where(
            (n) => shelf != null
                ? n.shelf == shelf
                : !(readingOnly && n.shelf != readingShelf) &&
                      !(skipDone && n.shelf == finishedShelf),
          )
          .toList()
        ..sort(
          (a, b) => (a.checkedAt?.millisecondsSinceEpoch ?? 0).compareTo(
            b.checkedAt?.millisecondsSinceEpoch ?? 0,
          ),
        );
  final next = int.tryParse(await db.getSetting(downloadNextKey) ?? '') ?? 10;
  final rawShelves = await db.getSetting(downloadShelvesKey);
  final dlShelves = rawShelves == null
      ? null
      : (jsonDecode(rawShelves) as List).cast<String>();
  final askedAt = <String, DateTime>{}; // per source: the gap is per site
  onProgress?.call(0, novels.length);
  for (final (i, listed) in novels.indexed) {
    if (outOfTime()) break;
    if (!_checking.add(listed.id)) {
      onProgress?.call(i + 1, novels.length);
      continue;
    }
    try {
      // Read again: another check (the background task, a pull to refresh)
      // may have done it meanwhile, and the pointer may have moved.
      final novel = await db.novel(listed.id);
      final checked = novel?.checkedAt;
      if (novel == null ||
          !novel.inLibrary ||
          (checked != null && !checked.isBefore(started))) {
        continue;
      }
      final Source src;
      try {
        src = sourceOf(novel, registry: registry);
      } on SourceMissing {
        missing++;
        continue;
      }
      if ((streak[src.id] ?? 0) >= 2) {
        // The source already failed twice in a row: don't waste time on the
        // rest of it.
        failed++;
        continue;
      }
      final last = askedAt[src.id];
      if (last != null) {
        // don't hammer the site
        await Future<void>.delayed(gap - DateTime.now().difference(last));
      }
      try {
        final n = await checkNovel(db, novel, source: src);
        streak[src.id] = 0;
        if (n > 0 && await db.inLibrary(novel.id)) {
          added[novel] = n;
          await db.addEvent(
            novel.id,
            'chapters',
            novel.title,
            n == 1 ? t('1 new chapter') : t('{n} new chapters', {'n': n}),
            DateTime.now(),
          );
          await onNew?.call(novel, n);
        }
      } on FetchException catch (e) {
        failed++;
        streak[src.id] = (streak[src.id] ?? 0) + 1;
        if (e.blocked) blocked.add(src.id);
        await db.addLog(
          logError,
          t('Update'),
          '${novel.title} (${src.name}): ${e.message}',
        );
      } on Exception catch (e) {
        // A failure in one novel must not block the others. A broken page is
        // that novel's problem, not the source's: it doesn't count toward
        // skipping the rest.
        failed++;
        await db.addLog(
          logError,
          t('Update'),
          '${novel.title} (${src.name}): $e',
        );
      }
      askedAt[src.id] = DateTime.now();
    } finally {
      _checking.remove(listed.id);
      onProgress?.call(i + 1, novels.length);
    }
  }
  // After every notification: gets the next chapters ready to read offline.
  // shortcut: a library too big to check before [until] gets no automatic
  // downloads in the background (the check on open still does them); give
  // downloads their own share of the time if that bites.
  if (next > 0 && added.isNotEmpty) {
    for (final novel in added.keys) {
      if (outOfTime()) break;
      if (dlShelves != null && !dlShelves.contains(novel.shelf)) continue;
      if (!await db.inLibrary(novel.id)) continue;
      try {
        final got = await downloadChapters(
          db,
          novel.id,
          afterOrd: novel.pointerOrd,
          limit: next,
          gap: gap,
          translate: await autoTranslator(db, novelId: novel.id),
          registry: registry,
        );
        if (announceDownloads && got > 0) {
          await notifyDownloaded(db, novel.title, got);
        }
      } on Exception catch (e) {
        await db.addLog(logError, 'Download', '${novel.title}: $e');
      }
    }
  }
  return CheckResult(added, failed, blocked, missing: missing);
}

String notificationText(String title, int count) =>
    '$title: ${count == 1 ? t('1 new chapter') : t('{n} new chapters', {'n': count})}';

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

/// "Novel · Ch. 143" and the sentence with the chapter's name and how many
/// are waiting.
(String, String) chapterNotification(
  String title,
  int latestOrd,
  String latestTitle,
  int pointerOrd,
  int waiting, {
  String pointerTitle = '',
}) => (
  t('{title} · Ch. {n}', {
    'title': title,
    'n': chapterNo(latestOrd, latestTitle),
  }),
  t(
    pointerOrd > 0
        ? waiting == 1
              ? '“{title}” is out. You stopped at ch. {n} — there is 1 waiting for you.'
              : '“{title}” is out. You stopped at ch. {n} — there are {w} waiting for you.'
        : waiting == 1
        ? '“{title}” is out. There is 1 waiting for you.'
        : '“{title}” is out. There are {w} waiting for you.',
    {
      'title': latestTitle,
      'n': chapterNo(pointerOrd, pointerTitle),
      'w': waiting,
    },
  ),
);

final _plugin = FlutterLocalNotificationsPlugin();

int? _novelId(NotificationResponse? r) => int.tryParse(r?.payload ?? '');

/// [onTap] receives the novel and whether the tap was on "Read now".
Future<void> initNotifications([
  void Function(int novelId, bool read)? onTap,
  VoidCallback? onAppUpdate,
]) => _plugin.initialize(
  settings: const InitializationSettings(
    android: AndroidInitializationSettings('@mipmap/ic_launcher'),
  ),
  onDidReceiveNotificationResponse: (r) {
    if (r.payload == _updateTask) onAppUpdate?.call();
    final id = _novelId(r);
    if (id != null) onTap?.call(id, r.actionId == 'read');
  },
  onDidReceiveBackgroundNotificationResponse: notificationAction,
);

/// Actions that don't open the app ("Download" and "Mute"), handled in the
/// background.
@pragma('vm:entry-point')
Future<void> notificationAction(NotificationResponse r) async {
  final id = _novelId(r);
  if (id == null) return;
  WidgetsFlutterBinding.ensureInitialized();
  final db = await Db.open();
  applyLanguage(await db.getSetting(appLanguageKey));
  await loadSources(db);
  try {
    if (r.actionId == 'mute') {
      await db.setNotifyLevel(id, 0);
    } else if (r.actionId == 'download') {
      final novel = await db.novel(id);
      if (novel == null) return;
      await downloadChapters(db, id, afterOrd: novel.pointerOrd);
    }
    await _plugin.cancel(id: id);
  } on Object catch (e) {
    await db.addLog(logError, t('Notification'), '${r.actionId}: $e');
  } finally {
    await db.close();
  }
}

/// Channel according to the novel's bell and the quiet hours.
AndroidNotificationDetails _channel({
  bool priority = false,
  bool quiet = false,
}) => quiet
    ? AndroidNotificationDetails(
        'new_chapters_quiet',
        t('New chapter alerts (silent)'),
        importance: Importance.low,
        priority: Priority.low,
        playSound: false,
        enableVibration: false,
      )
    : priority
    ? AndroidNotificationDetails(
        'new_chapters_priority',
        t('New chapter alerts (priority)'),
        importance: Importance.max,
        priority: Priority.max,
      )
    : AndroidNotificationDetails('new_chapters', t('New chapter alerts'));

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
          pointerTitle: novel.pointerTitle,
        );
  // Gone after "Clear" in Storage: the notification goes without a picture.
  final cover = novel.cover?.existsSync() == true ? novel.cover : null;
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
        largeIcon: cover == null ? null : FilePathAndroidBitmap(cover.path),
        styleInformation: body == null ? null : BigTextStyleInformation(body),
        actions: [
          AndroidNotificationAction(
            'read',
            t('Read now'),
            showsUserInterface: true,
          ),
          AndroidNotificationAction('download', t('Download')),
          AndroidNotificationAction('mute', t('Mute')),
        ],
      ),
    ),
    payload: '${novel.id}',
  );
}

/// False when the owner turned off alerts of [novel]'s new chapters: the
/// master switch, "New chapters" or the novel's bell (muted).
Future<bool> newChapterAlertsOn(Db db, NovelRow novel) async =>
    novel.notifyLevel != 0 &&
    await db.getSetting(notificationsEnabledKey) != '0' &&
    await db.getSetting(notifyNewKey) != '0';

/// Notifies about new chapters respecting the master switch, "New
/// chapters", the novel's bell, the delivery (immediate or digest) and the
/// quiet hours.
Future<void> notifyIfAllowed(Db db, NovelRow novel, int count) async {
  if (!await newChapterAlertsOn(db, novel)) return;
  final delivery = await db.getSetting(notifyDeliveryKey) ?? 'now';
  // Priority bypasses the digest: that's what it is for.
  if (delivery != 'now' && novel.notifyLevel != 2) {
    final pending = _pending(await db.getSetting(_digestKey));
    pending[novel.title] = (pending[novel.title] ?? 0) + count;
    await db.setSetting(_digestKey, jsonEncode(pending));
    return;
  }
  await notifyNew(
    novel,
    count,
    latest: await db.latestChapter(novel.id),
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

/// "Daily digest · N new chapters", when it's time and there is something
/// to tell.
Future<void> maybeSendDigest(Db db, {DateTime? now}) async {
  final at = now ?? DateTime.now();
  final delivery = await db.getSetting(notifyDeliveryKey) ?? 'now';
  if (!digestDue(delivery, at, await db.getSetting(_digestDayKey))) return;
  final pending = _pending(await db.getSetting(_digestKey));
  if (pending.isEmpty) return;
  final total = pending.values.fold<int>(0, (a, b) => a + b);
  await db.setSetting(_digestKey, '{}');
  await db.setSetting(_digestDayKey, _day(at));
  final quiet = await db.getSetting(notifyQuietKey) == '1' && inQuietHours(at);
  await _plugin.show(
    id: 0,
    title:
        '${delivery == 'weekly' ? t('Weekly digest') : t('Daily digest')} · ${total == 1 ? t('1 new chapter') : t('{n} new chapters', {'n': total})}',
    body: '${pending.keys.join(', ')}.',
    notificationDetails: NotificationDetails(android: _channel(quiet: quiet)),
  );
}

/// "Download finished", when the setting is on (automatic downloads only).
Future<void> notifyDownloaded(Db db, String title, int count) async {
  if (await db.getSetting(notificationsEnabledKey) == '0' ||
      await db.getSetting(notifyDownloadsKey) != '1') {
    return;
  }
  await _plugin.show(
    id: 1 << 20,
    title: t('Download finished'),
    body: count == 1
        ? t('{title} · 1 chapter ready to read offline.', {'title': title})
        : t('{title} · {n} chapters ready to read offline.', {
            'title': title,
            'n': count,
          }),
    notificationDetails: NotificationDetails(
      android: _channel(quiet: inQuietHours(DateTime.now())),
    ),
  );
}

/// Id of the novel, if the app was opened by tapping a notification.
Future<(int, bool)?> launchTarget({VoidCallback? onAppUpdate}) async {
  final d = await _plugin.getNotificationAppLaunchDetails();
  if (d?.didNotificationLaunchApp != true) return null;
  if (d!.notificationResponse?.payload == _updateTask) onAppUpdate?.call();
  final id = _novelId(d.notificationResponse);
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
  if (_autoChecking) return;
  _autoChecking = true; // before any await: two resumes in a row check once
  final last = int.tryParse(await db.getSetting(_lastAutoCheckKey) ?? '') ?? 0;
  final now = DateTime.now().millisecondsSinceEpoch;
  if (await db.getSetting(checkEveryKey) == '0' ||
      now - last < const Duration(hours: 1).inMilliseconds) {
    _autoChecking = false;
    return;
  }
  try {
    await db.setSetting(_lastAutoCheckKey, '$now');
    final r = await checkAll(db, onNew: onNew);
    await maybeSendDigest(db);
    if (r.failed > 0) {
      await db.addLog(
        logWarning,
        t('Check on open'),
        t(
          r.blocked
              ? '{n} failure(s) — the site asked for a browser check'
              : '{n} failure(s)',
          {'n': r.failed},
        ),
      );
    }
  } on Object catch (e) {
    await db.addLog(logError, t('Check on open'), '$e');
  } finally {
    _autoChecking = false;
    onDone?.call();
  }
}

/// Runs now, once, the same check as the daily task — in the background, as
/// Android would. The result shows up in Advanced → Logs.
Future<void> runBackgroundCheckNow() async {
  await Workmanager().initialize(callbackDispatcher);
  await Workmanager().registerOneOffTask(
    'check-now',
    _dailyTask,
    constraints: Constraints(networkType: NetworkType.connected),
    existingWorkPolicy: ExistingWorkPolicy.replace,
  );
}

/// App updates have their own Wi-Fi policy and run even if chapter checks are off.
Future<void> scheduleAppUpdates(Db db) async {
  if (await db.getSetting(autoUpdateKey) == '0') {
    await Workmanager().cancelByUniqueName(_updateTask);
    await _plugin.cancel(id: _updateNotification);
    return;
  }
  await Workmanager().registerPeriodicTask(
    _updateTask,
    _updateTask,
    // The foreground already checks at launch. Avoid starting another
    // engine during onboarding, migration or a restore.
    initialDelay: const Duration(hours: 1),
    frequency: const Duration(days: 1),
    constraints: Constraints(networkType: NetworkType.unmetered),
    existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
  );
}

Future<void> _prepareAppUpdate(Db db) async {
  final client = http.Client();
  try {
    final update = await fetchAppUpdate(db, const UpdateDevice(), client);
    if (update == null ||
        await db.getSetting(notificationsEnabledKey) == '0' ||
        !await notificationsEnabled()) {
      return;
    }
    await _plugin.show(
      id: _updateNotification,
      title: t('Shoko {version} is available', {'version': update.version}),
      body: t('Download complete. Tap to review and install.'),
      payload: _updateTask,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          'app_updates',
          t('App updates'),
          importance: Importance.low,
          playSound: false,
        ),
      ),
    );
  } finally {
    client.close();
  }
}

/// Schedules (or cancels) the background check according to the settings.
/// With [changed], reschedules even if it already exists (the owner changed
/// the interval or the Wi-Fi setting).
Future<void> scheduleDaily(Db db, {bool changed = false}) async {
  await Workmanager().initialize(callbackDispatcher);
  await scheduleAppUpdates(db);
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
    applyLanguage(await db.getSetting(appLanguageKey));
    try {
      await initNotifications();
      if (task == _updateTask) {
        await _prepareAppUpdate(db);
        return true;
      }
      await loadSources(db);
      // Opening the app right after this run doesn't check everything again.
      await db.setSetting(
        _lastAutoCheckKey,
        '${DateTime.now().millisecondsSinceEpoch}',
      );
      final r = await checkAll(
        db,
        onNew: (n, c) => notifyIfAllowed(db, n, c),
        announceDownloads: true,
        // Android stops the task at 10 minutes: what is left waits for the
        // next run, and the digest and the log below still go out.
        until: DateTime.now().add(const Duration(minutes: 8)),
      );
      await maybeSendDigest(db);
      // Leaves a trace of each run: without it there's no telling whether it
      // happened.
      final summary = t(
        r.blocked
            ? '{a} novel(s) with a new chapter, {f} failure(s) — the site asked for a browser check'
            : '{a} novel(s) with a new chapter, {f} failure(s)',
        {'a': r.added.length, 'f': r.failed},
      );
      await db.addLog(
        r.failed > 0 ? logWarning : logInfo,
        t('Automatic check'),
        summary,
      );
      debugPrint('shoko: automatic check: $summary');
      if (r.failed > 0) {
        await db.addEvent(
          null,
          'system',
          t('Update'),
          r.failed == 1
              ? t('1 novel could not be checked')
              : t('{n} novels could not be checked', {'n': r.failed}),
          DateTime.now(),
        );
      }
    } on Object catch (e) {
      await db.addLog(
        logError,
        t('Automatic check'),
        t('did not run: {e}', {'e': e}),
      );
      debugPrint('shoko: automatic check failed: $e');
      if (task == _updateTask) return false;
    } finally {
      await db.close();
    }
    return true; // partial failures are retried tomorrow
  });
}
