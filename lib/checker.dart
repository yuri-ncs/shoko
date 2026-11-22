/// Checagem de capítulos novos, notificações e a tarefa diária.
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

/// A fonte de [novel]. Lança [SourceMissing] se ela não está mais instalada.
/// [client] só existe para os testes da fonte de fábrica.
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

/// Obras de fonte em português já estão no idioma de leitura: a tradução
/// automática não roda para elas.
bool translatesSource(Source source) =>
    !source.lang.toLowerCase().startsWith('pt');

/// Devolve quantos capítulos novos entraram. Em qualquer falha, propaga a
/// exceção sem ter tocado no banco.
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
  // Só dá a página por alcançada quando o índice já traz o capítulo anunciado;
  // senão a próxima checagem tenta de novo.
  final caughtUp = fresh.isNotEmpty && fresh.last.url == info.latestChapterUrl;
  // appendChapters ignora o que já existe: duas checagens simultâneas não duplicam.
  return db.appendChapters(
    novel.id,
    fresh,
    caughtUp ? info.latestChapterUrl : novel.latestUrl,
    now ?? DateTime.now(),
  );
}

/// Download em andamento, para a ilha de navegação mostrar o progresso.
class DownloadStatus {
  final String title;
  final int done, total;
  final int novelId;
  const DownloadStatus(this.title, this.done, this.total, [this.novelId = 0]);
}

final downloadStatus = ValueNotifier<DownloadStatus?>(null);

/// "Pausar tudo" da aba Downloads: o laço espera entre capítulos enquanto for true.
final downloadPaused = ValueNotifier<bool>(false);

/// Ajustes da atualização automática (tela 45) e dos downloads (tela 47).
const checkEveryKey =
        'check_every', // horas: '0' desliga, 12, 24 (padrão) ou 168
    checkWifiKey = 'check_wifi',
    checkReadingOnlyKey = 'check_reading_only',
    checkSkipDoneKey =
        'check_skip_done', // ligado por padrão
    downloadNextKey =
        'dl_next', // quantos baixar quando sai capítulo novo
    downloadShelvesKey =
        'dl_new_shelves'; // JSON; ausente = todas as categorias

/// De quantas em quantas horas checar quando o dono não escolheu. Uma vez por
/// dia era pouco: o capítulo saía de manhã e o aviso só vinha à noite.
const defaultCheckHours = 3;
const _scheduledHoursKey = 'scheduled_hours';

/// Ajuste "Baixar só no Wi-Fi".
const wifiOnlyKey = 'wifi_only';

/// Falso quando o ajuste está ligado e o aparelho está só nos dados móveis.
Future<bool> downloadAllowed(Db db) async {
  if (await db.getSetting(wifiOnlyKey) != '1') return true;
  final net = await Connectivity().checkConnectivity();
  return net.contains(ConnectivityResult.wifi) ||
      net.contains(ConnectivityResult.ethernet);
}

/// Baixa o texto dos próximos capítulos sem texto depois de [afterOrd].
/// Para na primeira falha (o leitor baixa ao abrir) e devolve quantos baixou.
/// Com [translate], cada capítulo baixado já é traduzido; se a tradução
/// falhar, o original fica guardado e o leitor traduz ao abrir.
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
    return 0; // obra "sem fonte": não há de onde baixar
  }
  if (!translatesSource(src)) translate = null;
  // Com [ords], baixa só os capítulos escolhidos (afterOrd e limit não valem).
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
      if (done > 0) await Future<void>.delayed(gap); // não martelar o site
      try {
        final fetched = await src.chapter(c.url);
        final text = fetched.text;
        await db.saveContent(c.id, text, published: fetched.date);
        if (translate != null) {
          try {
            await db.saveTranslation(c.id, await translate(text));
          } on Exception catch (e) {
            translate = null; // tradutor fora do ar: não insistir nos próximos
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

  /// Fontes que pediram verificação de navegador: a tela pode oferecer resolvê-la.
  final Set<String> blockedSources;

  /// Obras puladas porque a fonte delas não está mais instalada.
  final int missing;
  const CheckResult(
    this.added,
    this.failed,
    this.blockedSources, {
    this.missing = 0,
  });

  bool get blocked => blockedSources.isNotEmpty;
}

/// [onNew] é chamado logo que uma novel ganha capítulos, antes de seguir para
/// a próxima: se a checagem abortar adiante, o aviso dela já saiu.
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
  // Falhas seguidas por fonte nesta rodada: com duas, o resto dela é pulado.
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
      // A fonte já falhou duas vezes seguidas: não gasta tempo com o resto dela.
      failed++;
      onProgress?.call(i + 1, novels.length);
      continue;
    }
    if (i > 0) await Future<void>.delayed(gap); // não martelar o site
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
        // Depois do aviso: deixa os próximos capítulos prontos para ler sem rede.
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
      // Qualquer falha numa novel não pode impedir as outras. Página quebrada
      // é problema daquela obra, não da fonte: não conta para pular o resto.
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

// ------------------------------------------------------------ notificações

/// Ajustes da tela 12.
const notifyNewKey =
        'notify_new', // novos capítulos; ligado por padrão
    notifyDownloadsKey =
        'notify_downloads', // downloads concluídos
    notifyDeliveryKey =
        'notify_delivery', // 'now' | 'daily' | 'weekly'
    notifyQuietKey = 'notify_quiet'; // horário silencioso (22h–8h)
const _digestKey = 'digest_pending', _digestDayKey = 'digest_day';

/// Entre 22:00 e 08:00.
bool inQuietHours(DateTime t) => t.hour >= 22 || t.hour < 8;

/// O resumo sai uma vez por dia (ou só no domingo), na primeira checagem
/// depois das 19h. [lastDay] é o dia do último resumo, como "2026-11-22".
bool digestDue(String delivery, DateTime now, String? lastDay) {
  if (delivery != 'daily' && delivery != 'weekly') return false;
  if (now.hour < 19 || lastDay == _day(now)) return false;
  return delivery == 'daily' || now.weekday == DateTime.sunday;
}

String _day(DateTime t) => '${t.year}-${t.month}-${t.day}';

/// "Obra · Cap. 143" e a frase com o nome do capítulo e quantos esperam.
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

/// [onTap] recebe a obra e se o toque foi em "Ler agora".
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

/// Ações que não abrem o app ("Baixar" e "Silenciar"), tratadas em segundo plano.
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

/// Canal conforme o sino da obra e o horário silencioso.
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

/// Notificação rica da tela 13: título, frase, capa e as três ações.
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

/// Avisa de capítulos novos respeitando a chave geral, "Novos capítulos", o
/// sino da obra, a entrega (na hora ou resumo) e o horário silencioso.
Future<void> notifyIfAllowed(Db db, NovelRow novel, int count) async {
  if (novel.notifyLevel == 0 ||
      await db.getSetting(notificationsEnabledKey) == '0' ||
      await db.getSetting(notifyNewKey) == '0') {
    return;
  }
  final delivery = await db.getSetting(notifyDeliveryKey) ?? 'now';
  // Prioridade fura o resumo: é para isso que ela serve.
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

/// "Resumo do dia · N capítulos novos", quando for a hora e houver o que contar.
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

/// "Download concluído", quando o ajuste está ligado (só nos downloads automáticos).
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

/// Id da novel, se o app foi aberto pelo toque numa notificação.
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

// ------------------------------------------------------------ tarefa diária

bool _autoChecking = false;
const _lastAutoCheckKey = 'last_auto_check';

/// Checagem ao abrir ou voltar ao app: no máximo uma por hora, e só se a
/// atualização automática não estiver desligada. A tarefa em segundo plano
/// roda uma vez por dia na hora que o Android escolher; sem isto, um capítulo
/// lançado de manhã só aparecia à noite.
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

/// Roda agora, uma vez, a mesma checagem da tarefa diária — em segundo plano,
/// como o Android faria. O resultado aparece em Avançado → Registros.
Future<void> runBackgroundCheckNow() async {
  await Workmanager().initialize(callbackDispatcher);
  await Workmanager().registerOneOffTask(
    'check-now',
    _dailyTask,
    constraints: Constraints(networkType: NetworkType.connected),
    existingWorkPolicy: ExistingWorkPolicy.replace,
  );
}

/// Agenda (ou cancela) a checagem em segundo plano conforme os ajustes.
/// Com [changed], reagenda mesmo que já exista (o dono mexeu no intervalo ou no Wi-Fi).
Future<void> scheduleDaily(Db db, {bool changed = false}) async {
  await Workmanager().initialize(callbackDispatcher);
  final hours =
      int.tryParse(await db.getSetting(checkEveryKey) ?? '') ??
      defaultCheckHours;
  // Intervalo diferente do que está agendado (inclusive o padrão novo, para
  // quem vinha das 24 h): reagenda em vez de manter o antigo.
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

/// Ponto de entrada do isolate de segundo plano.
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
      // Deixa rastro de cada rodada: sem isso não dá para saber se ela aconteceu.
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
    return true; // falhas parciais são tentadas de novo amanhã
  });
}
