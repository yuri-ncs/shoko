import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shoko/backup_page.dart' show autoBackupDue;
import 'package:shoko/checker.dart';
import 'package:shoko/db.dart';
import 'package:shoko/models.dart';
import 'package:shoko/source.dart';
import 'package:shoko/sources.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

String ch(String slug, int n) =>
    'https://freewebnovel.com/novel/$slug/chapter-$n';
List<ChapterRef> refs(String slug, int to) => [
  for (var n = 1; n <= to; n++) ChapterRef('C$n', ch(slug, n)),
];

void main() {
  sqfliteFfiInit();
  late Db db;
  late Map<String, int> site; // slug -> total de capítulos no "site"
  late Set<String> blocked, crash;
  late Map<String, int> lag; // capítulos que o índice ainda não traz
  late int requests;
  late MockClient client;
  final t0 = DateTime.fromMillisecondsSinceEpoch(1000000);
  final t1 = DateTime.fromMillisecondsSinceEpoch(2000000);

  Future<NovelRow> add(String slug, int known) async {
    final id = await db.addNovel(
      NovelInfo(slug, slug, '', ch(slug, known)),
      refs(slug, known),
      t0,
    );
    return (await db.novel(id))!;
  }

  setUp(() async {
    db = await Db.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi);
    site = {};
    blocked = {};
    crash = {};
    lag = {};
    requests = 0;
    client = MockClient((r) async {
      requests++;
      final slug = r.url.pathSegments[1];
      if (blocked.contains(slug)) {
        return http.Response(
          File('test/fixtures/challenge.html').readAsStringSync(),
          200,
        );
      }
      if (crash.contains(slug)) throw Exception('boom');
      if (r.url.pathSegments.length == 3) {
        return http.Response(
          '<span class="chapter">C</span><div id="article"><p>texto de ${r.url.pathSegments[2]}</p></div>',
          200,
        );
      }
      final total = site[slug]!;
      if (r.url.queryParameters['ajax'] == 'chapters') {
        final indexed = total - (lag[slug] ?? 0);
        return http.Response(
          jsonEncode({
            'code': 200,
            'totalPage': 1,
            'html': [
              for (var n = 1; n <= indexed; n++)
                '<li><a href="/novel/$slug/chapter-$n">C$n</a></li>',
            ].join(),
          }),
          200,
        );
      }
      return http.Response(
        '<h1 class="tit">$slug</h1>'
        '<meta property="og:novel:lastest_chapter_url" content="${ch(slug, total)}">',
        200,
      );
    });
  });
  tearDown(() => db.close());

  test('sem mudança: 0, uma requisição, marca checado', () async {
    site['a'] = 5;
    final n = await add('a', 5);
    expect(await checkNovel(db, n, client: client, now: t1), 0);
    expect(requests, 1);
    expect((await db.novel(n.id))!.checkedAt, t1);
  });

  test('capítulos novos são contados uma única vez', () async {
    site['a'] = 7;
    final n = await add('a', 5);
    expect(await checkNovel(db, n, client: client, now: t1), 2);
    expect((await db.novel(n.id))!.unread, 7);
    // Segunda checagem com a linha antiga (corrida entre manual e diária).
    expect(await checkNovel(db, n, client: client, now: t1), 0);
    expect(
      await checkNovel(db, (await db.novel(n.id))!, client: client, now: t1),
      0,
    );
  });

  test('bloqueio não altera nada guardado', () async {
    site['a'] = 7;
    blocked.add('a');
    final n = await add('a', 5);
    await expectLater(
      checkNovel(db, n, client: client, now: t1),
      throwsA(isA<FetchException>()),
    );
    final after = (await db.novel(n.id))!;
    expect(after.latestUrl, ch('a', 5));
    expect(after.unread, 5);
    expect(after.checkedAt, t0);
  });

  test('checkAll segue adiante quando uma novel falha', () async {
    site['a'] = 7;
    site['b'] = 6;
    blocked.add('a');
    await add('a', 5);
    final b = await add('b', 5);
    final r = await checkAll(db, client: client, gap: Duration.zero);
    expect(r.failed, 1);
    expect(r.added.map((k, v) => MapEntry(k.id, v)), {b.id: 1});
  });

  test('notificationText', () {
    expect(
      notificationText('Bollywoods King', 1),
      'Bollywoods King: 1 capítulo novo',
    );
    expect(
      notificationText('Bollywoods King', 2),
      'Bollywoods King: 2 capítulos novos',
    );
  });

  test('avisa de cada novel na hora, mesmo se outra quebrar depois', () async {
    site['a'] = 7;
    site['b'] = 6;
    crash.add('b');
    await add('a', 5);
    await add('b', 5);
    final told = <String, int>{};
    final r = await checkAll(
      db,
      client: client,
      gap: Duration.zero,
      onNew: (n, c) async => told[n.slug] = c,
    );
    expect(told, {'a': 2});
    expect(r.failed, 1);
  });

  test(
    'índice atrasado em relação à página: tenta de novo na próxima',
    () async {
      site['a'] = 7;
      lag['a'] = 1;
      final n = await add('a', 5);
      expect(await checkNovel(db, n, client: client, now: t1), 1);
      expect((await db.novel(n.id))!.latestUrl, ch('a', 5));
      lag['a'] = 0;
      expect(
        await checkNovel(db, (await db.novel(n.id))!, client: client, now: t1),
        1,
      );
      expect((await db.novel(n.id))!.latestUrl, ch('a', 7));
    },
  );

  test('capítulo novo já vem com o texto baixado', () async {
    site['a'] = 7;
    final n = await add('a', 5);
    await db.openChapter(n.id, 5);
    await checkAll(db, client: client, gap: Duration.zero);
    expect((await db.chapter(n.id, 6))!.content, 'texto de chapter-6');
    expect((await db.chapter(n.id, 7))!.content, 'texto de chapter-7');
    expect((await db.chapter(n.id, 5))!.content, isNull);
  });

  test('downloadChapters respeita o limite e para na primeira falha', () async {
    site['a'] = 9;
    final n = await add('a', 9);
    expect(
      await downloadChapters(
        db,
        n.id,
        afterOrd: 0,
        limit: 3,
        client: client,
        gap: Duration.zero,
      ),
      3,
    );
    expect((await db.chapter(n.id, 4))!.content, isNull);
    blocked.add('a');
    expect(
      await downloadChapters(
        db,
        n.id,
        afterOrd: 0,
        limit: 3,
        client: client,
        gap: Duration.zero,
      ),
      0,
    );
  });

  test(
    'com tradução automática, o capítulo baixado já fica traduzido',
    () async {
      site['a'] = 6;
      final n = await add('a', 6);
      var calls = 0;
      Future<String> fake(String text) async {
        calls++;
        return 'PT: $text';
      }

      await downloadChapters(
        db,
        n.id,
        afterOrd: 4,
        client: client,
        gap: Duration.zero,
        translate: fake,
      );
      expect((await db.chapter(n.id, 5))!.translated, 'PT: texto de chapter-5');
      expect(calls, 2);
    },
  );

  test('falha na tradução não impede guardar o original', () async {
    site['a'] = 6;
    final n = await add('a', 6);
    Future<String> broken(String text) async =>
        throw Exception('servidor desligado');
    expect(
      await downloadChapters(
        db,
        n.id,
        afterOrd: 5,
        client: client,
        gap: Duration.zero,
        translate: broken,
      ),
      1,
    );
    final c = (await db.chapter(n.id, 6))!;
    expect((c.content, c.translated), ('texto de chapter-6', null));
  });

  test('capítulos novos e downloads ficam registrados na central', () async {
    site['a'] = 7;
    final n = await add('a', 5);
    await db.openChapter(n.id, 5);
    await checkAll(db, client: client, gap: Duration.zero);
    final events = await db.events();
    expect(events.map((e) => (e.kind, e.body)).toSet(), {
      ('chapters', '2 capítulos novos'),
      ('download', '2 capítulos baixados'),
    });
    expect(events.every((e) => e.novelId == n.id && !e.read), isTrue);
  });

  test('horário silencioso, resumo e texto da notificação', () {
    expect(inQuietHours(DateTime(2026, 11, 22, 23)), isTrue);
    expect(inQuietHours(DateTime(2026, 11, 22, 7, 59)), isTrue);
    expect(inQuietHours(DateTime(2026, 11, 22, 8)), isFalse);
    expect(inQuietHours(DateTime(2026, 11, 22, 21, 59)), isFalse);

    final evening = DateTime(2026, 11, 22, 19, 5); // domingo
    expect(digestDue('now', evening, null), isFalse);
    expect(digestDue('daily', DateTime(2026, 11, 22, 18, 59), null), isFalse);
    expect(digestDue('daily', evening, null), isTrue);
    expect(digestDue('daily', evening, '2026-11-22'), isFalse); // já saiu hoje
    expect(digestDue('weekly', evening, null), isTrue);
    expect(
      digestDue('weekly', DateTime(2026, 11, 23, 19, 5), null),
      isFalse,
    ); // segunda

    expect(chapterNotification('Obra', 143, 'A promessa', 128, 15), (
      'Obra · Cap. 143',
      '“A promessa” saiu. Você parou no cap. 128 — tem 15 te esperando.',
    ));
    expect(
      chapterNotification('Obra', 1, 'Início', 0, 1).$2,
      '“Início” saiu. tem 1 te esperando.',
    );
  });

  test('backup automático vence pelo intervalo', () {
    final now = DateTime(2026, 11, 22, 12);
    int ago(Duration d) => now.subtract(d).millisecondsSinceEpoch;
    expect(autoBackupDue(now, null, 7), isTrue); // nunca foi feito
    expect(autoBackupDue(now, ago(const Duration(hours: 23)), 1), isFalse);
    expect(autoBackupDue(now, ago(const Duration(hours: 24)), 1), isTrue);
    expect(autoBackupDue(now, ago(const Duration(days: 6)), 7), isFalse);
    expect(autoBackupDue(now, ago(const Duration(days: 30)), 30), isTrue);
  });

  test(
    'checagem por fonte: outra fonte, fonte removida e fonte que falha',
    () async {
      Future<NovelRow> addTo(String source, String slug) async {
        final id = await db.addNovel(
          NovelInfo(slug, slug, '', 'https://x.example/$slug/1'),
          [ChapterRef('C1', 'https://x.example/$slug/1')],
          t0,
          source: source,
        );
        return (await db.novel(id))!;
      }

      final ok = _FakeSource('boa', chapters: 3);
      final bad = _FakeSource('ruim', fails: true);
      final registry = SourceRegistry()..set([ok, bad], {'boa', 'ruim'});
      await addTo('boa', 'a');
      await addTo('sumiu', 'orfa'); // fonte que não está mais instalada
      await addTo('ruim', 'r1');
      await addTo('ruim', 'r2');
      await addTo('ruim', 'r3');

      final r = await checkAll(db, registry: registry, gap: Duration.zero);
      expect(r.added.keys.single.slug, 'a');
      expect(r.added.values.single, 2); // capítulos 2 e 3 da fonte "boa"
      expect(r.missing, 1); // a órfã foi pulada, sem contar como falha
      expect(r.failed, 3); // as três da fonte ruim
      expect(
        bad.calls,
        2,
      ); // depois de duas falhas seguidas, a terceira nem é tentada
      expect(r.blocked, isFalse);
      // O capítulo novo já veio baixado pela mesma fonte.
      final novel = (await db.novels()).firstWhere((n) => n.slug == 'a');
      expect(novel.downloaded, greaterThan(0));
    },
  );

  test('fonte bloqueada entra na lista das que pedem verificação', () async {
    final id = await db.addNovel(
      const NovelInfo('b', 'b', '', 'https://y.example/b/1'),
      const [ChapterRef('C1', 'https://y.example/b/1')],
      t0,
      source: 'travada',
    );
    expect(id, isPositive);
    final registry = SourceRegistry()
      ..set([_FakeSource('travada', blocked: true)], {'travada'});
    final r = await checkAll(db, registry: registry, gap: Duration.zero);
    expect(r.blockedSources, {'travada'});
    expect(r.blocked, isTrue);
  });

  test('fonte em português não passa pela tradução automática', () {
    expect(translatesSource(_FakeSource('x')), isTrue); // "en"
    expect(translatesSource(_FakeSource('x', lang: 'pt-BR')), isFalse);
    expect(translatesSource(_FakeSource('x', lang: 'PT')), isFalse);
  });
  test(
    'duas obras com a página quebrada não fazem pular o resto da fonte',
    () async {
      final source = _FakeSource('s', chapters: 2, broken: {'a', 'b'});
      final registry = SourceRegistry()..set([source], {'s'});
      for (final slug in ['a', 'b', 'c']) {
        await db.addNovel(
          NovelInfo(slug, slug, '', 'https://x.example/$slug/1'),
          [ChapterRef('C1', 'https://x.example/$slug/1')],
          t0,
          source: 's',
        );
      }
      final r = await checkAll(db, registry: registry, gap: Duration.zero);
      expect(r.failed, 2);
      expect(r.added.keys.map((n) => n.slug), ['c']);
    },
  );
}

class _FakeSource implements Source {
  @override
  final String id, lang;
  final int total;
  final bool fails, isBlocked;

  /// Obras cuja página está quebrada (o resto da fonte responde bem).
  final Set<String> broken;
  int calls = 0;
  _FakeSource(
    this.id, {
    int chapters = 1,
    this.fails = false,
    bool blocked = false,
    this.lang = 'en',
    this.broken = const {},
  }) : total = chapters,
       isBlocked = blocked;

  @override
  String get name => id;

  String _url(String key, int n) => 'https://x.example/$key/$n';

  @override
  Future<NovelInfo> novel(String key) async {
    calls++;
    if (isBlocked) throw const FetchException('verificação', blocked: true);
    if (fails) throw const FetchException('fora do ar');
    if (broken.contains(key)) throw const ParseException('página mudou');
    return NovelInfo(key, key, '', _url(key, total));
  }

  @override
  Future<List<ChapterRef>> chapters(String key, {String? afterUrl}) async {
    final all = [
      for (var n = 1; n <= total; n++) ChapterRef('C$n', _url(key, n)),
    ];
    final i = all.indexWhere((c) => c.url == afterUrl);
    return i < 0 ? all : all.sublist(i + 1);
  }

  @override
  Future<ChapterContent> chapter(String url) async =>
      ChapterContent('C', 'texto de $url');
  @override
  Future<List<SearchResult>> search(String query) async => const [];
  @override
  Future<Uint8List?> cover(String url) async => null;
}
