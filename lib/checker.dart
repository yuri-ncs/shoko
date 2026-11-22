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
import 'theme.dart' show notificationsEnabledKey;
import 'translator.dart';

const _dailyTask = 'daily-check';

/// Devolve quantos capítulos novos entraram. Em qualquer falha, propaga a
/// exceção sem ter tocado no banco.
Future<int> checkNovel(
  Db db,
  NovelRow novel, {
  http.Client? client,
  DateTime? now,
}) async {
  final info = await fetchNovel(novel.slug, client: client);
  await db.saveMeta(novel.id, info);
  if (info.latestChapterUrl == novel.latestUrl) {
    await db.markChecked(novel.id, now ?? DateTime.now());
    return 0;
  }
  final last = await db.lastChapterUrl(novel.id);
  final fresh = last == null
      ? await fetchAllChapters(novel.slug, client: client)
      : await fetchNewChapters(novel.slug, last, client: client);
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
}) async {
  if (!await downloadAllowed(db)) return 0;
  final pending = await db.chaptersToDownload(novelId, afterOrd, limit);
  if (pending.isEmpty) return 0;
  final title = (await db.novel(novelId))?.title ?? '';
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
        final text = (await fetchChapter(c.url, client: client)).text;
        await db.saveContent(c.id, text);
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

  /// Alguma falha foi verificação de navegador: a tela pode oferecer resolvê-la.
  final bool blocked;
  const CheckResult(this.added, this.failed, this.blocked);
}

/// [onNew] é chamado logo que uma novel ganha capítulos, antes de seguir para
/// a próxima: se a checagem abortar adiante, o aviso dela já saiu.
Future<CheckResult> checkAll(
  Db db, {
  http.Client? client,
  Duration gap = const Duration(seconds: 2),
  Future<void> Function(NovelRow novel, int count)? onNew,
  void Function(int done, int total)? onProgress,
}) async {
  final added = <NovelRow, int>{};
  var failed = 0, blocked = false;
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
    if (i > 0) await Future<void>.delayed(gap); // não martelar o site
    try {
      final n = await checkNovel(db, novel, client: client);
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
          await downloadChapters(
            db,
            novel.id,
            afterOrd: novel.pointerOrd,
            limit: next,
            client: client,
            gap: gap,
            translate: await autoTranslator(db),
          );
        }
      }
    } on FetchException catch (e) {
      failed++;
      blocked = blocked || e.blocked;
      await db.addLog('ERRO', 'Atualização', '${novel.title}: ${e.message}');
    } on Exception catch (e) {
      // Qualquer falha numa novel não pode impedir as outras.
      failed++;
      await db.addLog('ERRO', 'Atualização', '${novel.title}: $e');
    }
    onProgress?.call(i + 1, novels.length);
  }
  return CheckResult(added, failed, blocked);
}

String notificationText(String title, int count) =>
    '$title: $count ${count == 1 ? 'capítulo novo' : 'capítulos novos'}';

// ------------------------------------------------------------ notificações

final _plugin = FlutterLocalNotificationsPlugin();

int? _novelId(NotificationResponse? r) => int.tryParse(r?.payload ?? '');

Future<void> initNotifications([void Function(int novelId)? onTap]) =>
    _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      ),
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

/// Avisa de capítulos novos, respeitando a chave geral e o sino da obra.
Future<void> notifyIfAllowed(Db db, NovelRow novel, int count) async {
  if (!novel.notify || await db.getSetting(notificationsEnabledKey) == '0') {
    return;
  }
  await notifyNew(novel, count);
}

/// Id da novel, se o app foi aberto pelo toque numa notificação.
Future<int?> launchNovelId() async {
  final d = await _plugin.getNotificationAppLaunchDetails();
  return d?.didNotificationLaunchApp == true
      ? _novelId(d!.notificationResponse)
      : null;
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
    try {
      await initNotifications();
      httpClient = BrowserClient(await customUserAgent(db));
      final r = await checkAll(db, onNew: (n, c) => notifyIfAllowed(db, n, c));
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
    } on Object catch (e) {
      await db.addLog('ERRO', 'Checagem automática', 'não rodou: $e');
      debugPrint('shoko: checagem automática falhou: $e');
    } finally {
      await db.close();
    }
    return true; // falhas parciais são tentadas de novo amanhã
  });
}
