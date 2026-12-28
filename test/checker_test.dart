import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:shoko/backup_page.dart' show autoBackupDue;
import 'package:shoko/checker.dart';
import 'package:shoko/db.dart';
import 'package:shoko/l10n.dart' show finishedShelf;
import 'package:shoko/models.dart';
import 'package:shoko/source.dart';
import 'package:shoko/sources.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

String ch(String slug, int n) => 'https://site.example/novel/$slug/chapter-$n';
List<ChapterRef> refs(String slug, int to) => [
  for (var n = 1; n <= to; n++) ChapterRef('C$n', ch(slug, n)),
];

void main() {
  sqfliteFfiInit();
  late Db db;
  late _Site web; // the made-up site the novels below come from
  late SourceRegistry reg;
  late Map<String, int> site; // slug -> total chapters on the "site"
  late Set<String> blocked, crash;
  late Map<String, int> lag; // chapters the index does not list yet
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
    web = _Site();
    reg = SourceRegistry()..set([web], {web.id});
    site = web.total;
    blocked = web.blocked;
    crash = web.crash;
    lag = web.lag;
  });
  tearDown(() => db.close());

  test('no change: 0, one request, marks as checked', () async {
    site['a'] = 5;
    final n = await add('a', 5);
    expect(await checkNovel(db, n, source: web, now: t1), 0);
    expect(web.requests, 1);
    expect((await db.novel(n.id))!.checkedAt, t1);
  });

  test('new chapters are counted only once', () async {
    site['a'] = 7;
    final n = await add('a', 5);
    expect(await checkNovel(db, n, source: web, now: t1), 2);
    expect((await db.novel(n.id))!.unread, 7);
    // Second check with the stale row (race between manual and daily).
    expect(await checkNovel(db, n, source: web, now: t1), 0);
    expect(
      await checkNovel(db, (await db.novel(n.id))!, source: web, now: t1),
      0,
    );
  });

  test('a block changes nothing stored', () async {
    site['a'] = 7;
    blocked.add('a');
    final n = await add('a', 5);
    await expectLater(
      checkNovel(db, n, source: web, now: t1),
      throwsA(isA<FetchException>()),
    );
    final after = (await db.novel(n.id))!;
    expect(after.latestUrl, ch('a', 5));
    expect(after.unread, 5);
    expect(after.checkedAt, t0);
  });

  test('checkAll carries on when one novel fails', () async {
    site['a'] = 7;
    site['b'] = 6;
    blocked.add('a');
    await add('a', 5);
    final b = await add('b', 5);
    final r = await checkAll(db, registry: reg, gap: Duration.zero);
    expect(r.failed, 1);
    expect(r.added.map((k, v) => MapEntry(k.id, v)), {b.id: 1});
  });

  test('checkAll starts with the novel checked longest ago and downloads only '
      'once every novel is checked', () async {
    site['a'] = 6;
    site['b'] = 6;
    final a = await add('a', 5);
    await add('b', 5);
    await db.markChecked(a.id, t1); // b has waited longer
    Future<int> downloaded() async =>
        (await db.novels()).fold<int>(0, (sum, n) => sum + n.downloaded);
    final seen = <String>[];
    await checkAll(
      db,
      registry: reg,
      gap: Duration.zero,
      onNew: (n, c) async => seen.add('${n.slug} ${await downloaded()}'),
    );
    expect(seen, ['b 0', 'a 0']);
    expect(await downloaded(), 12);
    // Past its time limit, a check starts nothing.
    site['a'] = 7;
    final r = await checkAll(
      db,
      registry: reg,
      gap: Duration.zero,
      until: DateTime(2000),
    );
    expect(r.added, isEmpty);
  });

  test('a novel another check got to meanwhile is not asked again', () async {
    site['a'] = 6;
    site['b'] = 6;
    final a = await add('a', 5);
    final b = await add('b', 5);
    await db.markChecked(b.id, t1); // a goes first
    final r = await checkAll(
      db,
      registry: reg,
      gap: Duration.zero,
      // The background task checks b while this run is on a.
      onNew: (n, c) async {
        if (n.id == a.id) await db.markChecked(b.id, DateTime.now());
      },
    );
    expect(r.added.keys.map((n) => n.slug), ['a']);
  });

  test('two checks at once split the novels instead of asking twice', () async {
    site['a'] = 5;
    site['b'] = 5;
    await add('a', 5);
    await add('b', 5);
    await Future.wait([
      for (var i = 0; i < 2; i++)
        checkAll(db, registry: reg, gap: Duration.zero),
    ]);
    expect(web.requests, 2); // one page per novel
  });

  test(
    'checkAll with a category checks only it, whatever the filters',
    () async {
      site['a'] = 6;
      site['b'] = 6;
      final a = await add('a', 5);
      await add('b', 5);
      await db.setShelf([a.id], finishedShelf);
      await db.setSetting(checkSkipDoneKey, '1'); // automatic: skips finished
      final r = await checkAll(
        db,
        registry: reg,
        gap: Duration.zero,
        shelf: finishedShelf,
      );
      expect(r.added.map((k, v) => MapEntry(k.id, v)), {a.id: 1});
    },
  );

  test('notificationText', () {
    expect(
      notificationText('Bollywoods King', 1),
      'Bollywoods King: 1 new chapter',
    );
    expect(
      notificationText('Bollywoods King', 2),
      'Bollywoods King: 2 new chapters',
    );
  });

  test(
    'a novel removed on its page starts over and can still be checked',
    () async {
      site['a'] = 5;
      final n = await add('a', 5);
      await db.saveCover(n.id, Uint8List.fromList([1, 2, 3]));
      await db.openChapter(n.id, 3);
      await db.addHistory(n.id, 3, 'C3', t0);
      await downloadChapters(
        db,
        n.id,
        afterOrd: 0,
        limit: 2,
        gap: Duration.zero,
        registry: reg,
      );
      expect((await db.novel(n.id))!.downloaded, 2);

      await db.removeFromLibrary(n.id);
      expect(await db.novels(), isEmpty);
      expect(await db.history(), isEmpty);
      final left = (await db.novel(n.id))!;
      expect(
        (left.inLibrary, left.total, left.unread, left.downloaded),
        (false, 5, 5, 0),
      );
      expect(left.pointerOrd, 0);
      expect(left.cover!.existsSync(), isTrue);
      expect(left.cover!.parent.listSync(), hasLength(1)); // only the cover

      site['a'] = 7;
      expect(await checkNovel(db, left, source: web, now: t1), 2);
      expect((await db.novel(n.id))!.total, 7);
      // The automatic check leaves it alone.
      site['a'] = 8;
      expect((await checkAll(db, registry: reg)).added, isEmpty);
      expect((await db.novel(n.id))!.total, 7);
    },
  );

  test(
    'a novel removed during the check gets no news and no downloads',
    () async {
      site['a'] = 6;
      site['b'] = 6;
      site['c'] = 6;
      final a = await add('a', 5);
      final b = await add('b', 5);
      final c = await add('c', 5);
      await db.markChecked(b.id, t0.add(const Duration(seconds: 1)));
      await db.markChecked(c.id, t1);
      final told = <String>[];
      web.onAsk = (slug) async {
        if (slug == 'b') await db.removeFromLibrary(b.id); // while it is asked
      };
      await checkAll(
        db,
        registry: reg,
        gap: Duration.zero,
        onNew: (n, _) async {
          told.add(n.slug);
          // Already checked, waiting for its download; and one not reached yet.
          await db.removeFromLibrary(a.id);
          await db.removeFromLibrary(c.id);
        },
      );
      expect(told, ['a']);
      expect((await db.novel(b.id))!.fresh, 0);
      expect((await db.novel(a.id))!.downloaded, 0);
      expect((await db.novel(c.id))!.total, 5);
    },
  );

  test('removing a novel stops its download', () async {
    site['a'] = 5;
    final a = await add('a', 5);
    web.onChapter = () => db.removeFromLibrary(a.id);
    await downloadChapters(
      db,
      a.id,
      afterOrd: 0,
      gap: Duration.zero,
      registry: reg,
    );
    expect(web.requests, 1);
    expect((await db.novel(a.id))!.downloaded, 0);
    expect(await db.events(), isEmpty);
  });

  test('notifies per novel at once, even if another breaks later', () async {
    site['a'] = 7;
    site['b'] = 6;
    crash.add('b');
    await add('a', 5);
    await add('b', 5);
    final told = <String, int>{};
    final r = await checkAll(
      db,
      registry: reg,
      gap: Duration.zero,
      onNew: (n, c) async => told[n.slug] = c,
    );
    expect(told, {'a': 2});
    expect(r.failed, 1);
  });

  test(
    'index lagging behind the page: it tries again on the next check',
    () async {
      site['a'] = 7;
      lag['a'] = 1;
      final n = await add('a', 5);
      expect(await checkNovel(db, n, source: web, now: t1), 1);
      expect((await db.novel(n.id))!.latestUrl, ch('a', 5));
      lag['a'] = 0;
      expect(
        await checkNovel(db, (await db.novel(n.id))!, source: web, now: t1),
        1,
      );
      expect((await db.novel(n.id))!.latestUrl, ch('a', 7));
    },
  );

  test('a new chapter arrives with its text downloaded', () async {
    site['a'] = 7;
    final n = await add('a', 5);
    await db.openChapter(n.id, 5);
    await checkAll(db, registry: reg, gap: Duration.zero);
    expect((await db.chapter(n.id, 6))!.content, 'text of chapter-6');
    expect((await db.chapter(n.id, 7))!.content, 'text of chapter-7');
    expect((await db.chapter(n.id, 5))!.content, isNull);
  });

  test('downloadChapters honors the limit, stops on first failure', () async {
    site['a'] = 9;
    final n = await add('a', 9);
    expect(
      await downloadChapters(
        db,
        n.id,
        afterOrd: 0,
        limit: 3,
        registry: reg,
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
        registry: reg,
        gap: Duration.zero,
      ),
      0,
    );
  });

  test('two downloads at once run one after the other', () async {
    site['a'] = 6;
    final n = await add('a', 6);
    Future<int> three() => downloadChapters(
      db,
      n.id,
      afterOrd: 0,
      limit: 3,
      registry: reg,
      gap: Duration.zero,
    );
    expect(await Future.wait([three(), three()]), [3, 3]);
    expect((await db.chapter(n.id, 6))!.content, 'text of chapter-6');
    expect(web.requests, 6); // no chapter fetched twice
  });

  test('a download stops when the phone leaves Wi-Fi', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('dev.fluttercommunity.plus/connectivity'),
          (call) async => ['mobile'],
        );
    site['a'] = 5;
    final n = await add('a', 5);
    final got = await downloadChapters(
      db,
      n.id,
      afterOrd: 0,
      registry: reg,
      gap: Duration.zero,
      // After the first chapter, "Download only on Wi-Fi" goes on while the
      // phone is on mobile data.
      translate: (text) async {
        await db.setSetting(wifiOnlyKey, '1');
        return text;
      },
    );
    expect(got, 1);
  });

  test(
    'with automatic translation, a downloaded chapter is already translated',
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
        registry: reg,
        gap: Duration.zero,
        translate: fake,
      );
      expect((await db.chapter(n.id, 5))!.translated, 'PT: text of chapter-5');
      expect(calls, 2);
    },
  );

  test('a translation failure does not prevent storing the original', () async {
    site['a'] = 6;
    final n = await add('a', 6);
    Future<String> broken(String text) async => throw Exception('server off');
    expect(
      await downloadChapters(
        db,
        n.id,
        afterOrd: 5,
        registry: reg,
        gap: Duration.zero,
        translate: broken,
      ),
      1,
    );
    final c = (await db.chapter(n.id, 6))!;
    expect((c.content, c.translated), ('text of chapter-6', null));
  });

  test('new chapters and downloads land in the notification center', () async {
    site['a'] = 7;
    final n = await add('a', 5);
    await db.openChapter(n.id, 5);
    await checkAll(db, registry: reg, gap: Duration.zero);
    final events = await db.events();
    expect(events.map((e) => (e.kind, e.body)).toSet(), {
      ('chapters', '2 new chapters'),
      ('download', '2 chapters downloaded'),
    });
    expect(events.every((e) => e.novelId == n.id && !e.read), isTrue);
  });

  test('quiet hours, digest and notification text', () {
    expect(inQuietHours(DateTime(2026, 11, 22, 23)), isTrue);
    expect(inQuietHours(DateTime(2026, 11, 22, 7, 59)), isTrue);
    expect(inQuietHours(DateTime(2026, 11, 22, 8)), isFalse);
    expect(inQuietHours(DateTime(2026, 11, 22, 21, 59)), isFalse);

    final evening = DateTime(2026, 11, 22, 19, 5); // Sunday
    expect(digestDue('now', evening, null), isFalse);
    expect(digestDue('daily', DateTime(2026, 11, 22, 18, 59), null), isFalse);
    expect(digestDue('daily', evening, null), isTrue);
    expect(digestDue('daily', evening, '2026-11-22'), isFalse); // sent today
    expect(digestDue('weekly', evening, null), isTrue);
    expect(
      digestDue('weekly', DateTime(2026, 11, 23, 19, 5), null),
      isFalse,
    ); // Monday

    expect(chapterNotification('Novel', 143, 'The promise', 128, 15), (
      'Novel · Ch. 143',
      '“The promise” is out. You stopped at ch. 128 — there are 15 waiting for you.',
    ));
    expect(
      chapterNotification('Novel', 1, 'Beginning', 0, 1).$2,
      '“Beginning” is out. There is 1 waiting for you.',
    );
    // The site's own number wins over the place in the list.
    expect(
      chapterNotification(
        'Novel',
        143,
        'Chapter 145: The promise',
        128,
        15,
        pointerTitle: 'Chapter 130',
      ),
      (
        'Novel · Ch. 145',
        '“Chapter 145: The promise” is out. You stopped at ch. 130 — there are 15 waiting for you.',
      ),
    );
  });

  test('automatic backup comes due by interval', () {
    final now = DateTime(2026, 11, 22, 12);
    int ago(Duration d) => now.subtract(d).millisecondsSinceEpoch;
    expect(autoBackupDue(now, null, 7), isTrue); // never done
    expect(autoBackupDue(now, ago(const Duration(hours: 23)), 1), isFalse);
    expect(autoBackupDue(now, ago(const Duration(hours: 24)), 1), isTrue);
    expect(autoBackupDue(now, ago(const Duration(days: 6)), 7), isFalse);
    expect(autoBackupDue(now, ago(const Duration(days: 30)), 30), isTrue);
  });

  test(
    'check per source: another source, removed source and failing source',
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

      final ok = _FakeSource('good', chapters: 3);
      final bad = _FakeSource('bad', fails: true);
      final registry = SourceRegistry()..set([ok, bad], {'good', 'bad'});
      await addTo('good', 'a');
      await addTo('gone', 'orphan'); // source that is no longer installed
      await addTo('bad', 'r1');
      await addTo('bad', 'r2');
      await addTo('bad', 'r3');

      final r = await checkAll(db, registry: registry, gap: Duration.zero);
      expect(r.added.keys.single.slug, 'a');
      expect(r.added.values.single, 2); // chapters 2 and 3 of the "good" source
      expect(r.missing, 1); // the orphan was skipped, not counted as a failure
      expect(r.failed, 3); // the three from the bad source
      expect(
        bad.calls,
        2,
      ); // after two failures in a row, the third is not even tried
      expect(r.blocked, isFalse);
      // The new chapter arrived already downloaded by the same source.
      final novel = (await db.novels()).firstWhere((n) => n.slug == 'a');
      expect(novel.downloaded, greaterThan(0));
    },
  );

  test('blocked source joins the list of those needing verification', () async {
    final id = await db.addNovel(
      const NovelInfo('b', 'b', '', 'https://y.example/b/1'),
      const [ChapterRef('C1', 'https://y.example/b/1')],
      t0,
      source: 'stuck',
    );
    expect(id, isPositive);
    final registry = SourceRegistry()
      ..set([_FakeSource('stuck', blocked: true)], {'stuck'});
    final r = await checkAll(db, registry: registry, gap: Duration.zero);
    expect(r.blockedSources, {'stuck'});
    expect(r.blocked, isTrue);
  });

  test('a Portuguese source skips automatic translation', () {
    expect(translatesSource(_FakeSource('x')), isTrue); // "en"
    expect(translatesSource(_FakeSource('x', lang: 'pt-BR')), isFalse);
    expect(translatesSource(_FakeSource('x', lang: 'PT')), isFalse);
  });
  test(
    'two novels with a broken page do not get the rest of the source skipped',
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

  test('the first chapter list arrives in pieces; one cut short is finished by '
      'the check, and none of it counts as new', () async {
    final src = _PagedFake(pages: 3);
    final id = await db.addNovel(
      NovelInfo('p', 'p', '', src.url(6)),
      const [],
      t0,
      source: 'paged',
    );
    await db.setLatestUrl(id, '');
    var novel = (await db.novel(id))!;
    src.failAfter = 1;
    await expectLater(
      loadChapterList(db, novel, latestUrl: src.url(6), source: src),
      throwsA(isA<FetchException>()),
    );
    novel = (await db.novel(id))!;
    expect(novel.total, 2); // the piece that arrived can already be read
    expect((await db.chapters(id)).map((c) => c.ord), [2, 1]);

    // The next piece is the newest chapters, and it lands in its own place.
    src.failAfter = 2;
    await expectLater(
      loadChapterList(db, novel, latestUrl: src.url(6), source: src),
      throwsA(isA<FetchException>()),
    );
    expect((await db.chapters(id)).map((c) => c.ord), [6, 5, 2, 1]);
    novel = (await db.novel(id))!;
    expect(novel.latestUrl, ''); // still marked as incomplete
    expect(chaptersLoading.value, isEmpty);

    src.failAfter = null;
    expect(await checkNovel(db, novel, source: src, now: t1), 0);
    novel = (await db.novel(id))!;
    expect(novel.latestUrl, src.url(6));
    final stored = await db.chapters(id);
    expect(stored.map((c) => c.ord), [6, 5, 4, 3, 2, 1]);
    expect(stored.every((c) => c.addedAt == null), isTrue);

    // A preview closed while its list was arriving: nothing is left behind.
    await db.deleteNovel(id);
    expect(
      await db.addChapterPage(id, [ChapterRef('C1', src.url(1))]),
      isFalse,
    );
    expect(await db.chapters(id), isEmpty);
  });
}

/// A made-up site behind the source contract: novels by slug, each with a
/// number of chapters, and the ways a site fails.
class _Site implements Source {
  final total = <String, int>{}; // slug -> chapters the novel has
  final blocked = <String>{}, crash = <String>{};
  final lag = <String, int>{}; // chapters the index does not list yet
  int requests = 0;
  Future<void> Function(String slug)? onAsk; // runs while a novel is asked for
  Future<void> Function()? onChapter;

  @override
  String get id => legacySourceId; // what novels get when none is given
  @override
  String get name => 'site';
  @override
  String get lang => 'en';

  void _ask(String slug) {
    requests++;
    if (blocked.contains(slug)) {
      throw const FetchException('verification', blocked: true);
    }
    if (crash.contains(slug)) throw Exception('boom');
  }

  @override
  Future<NovelInfo> novel(String key) async {
    _ask(key);
    await onAsk?.call(key);
    return NovelInfo(key, key, '', ch(key, total[key]!));
  }

  @override
  Future<List<ChapterRef>> chapters(String key, {String? afterUrl}) async {
    _ask(key);
    final all = refs(key, total[key]! - (lag[key] ?? 0));
    if (afterUrl == null) return all;
    final i = all.indexWhere((c) => c.url == afterUrl);
    if (i < 0) {
      throw const ParseException(
        'last known chapter is no longer in the index',
      );
    }
    return all.sublist(i + 1);
  }

  @override
  Future<ChapterContent> chapter(String url) async {
    final parts = Uri.parse(url).pathSegments;
    _ask(parts[1]);
    await onChapter?.call();
    return ChapterContent('C', 'text of ${parts[2]}');
  }

  @override
  Future<List<SearchResult>> search(String query) async => const [];
  @override
  Future<Uint8List?> cover(String url) async => null;
}

/// Source that hands the chapter list over two chapters at a time: the oldest
/// two, then the rest from the newest back.
class _PagedFake implements Source, PagedSource {
  final int pages;

  /// Pages delivered before the "site" stops answering; null = never stops.
  int? failAfter;
  _PagedFake({required this.pages});

  String url(int n) => 'https://paged.example/p/$n';

  @override
  String get id => 'paged';
  @override
  String get name => 'paged';
  @override
  String get lang => 'en';

  @override
  Stream<ChapterPage> chapterPages(String key, {int near = 1}) async* {
    var sent = 0;
    for (final p in [0, for (var p = pages - 1; p >= 1; p--) p]) {
      if (failAfter == sent++) throw const FetchException('down');
      yield (
        first: p * 2 + 1,
        chapters: [
          for (var n = p * 2 + 1; n <= p * 2 + 2; n++)
            ChapterRef('C$n', url(n)),
        ],
        guessed: false,
        total: null,
      );
    }
  }

  @override
  Future<NovelInfo> novel(String key) async =>
      NovelInfo(key, key, '', url(pages * 2));
  @override
  Future<List<ChapterRef>> chapters(String key, {String? afterUrl}) =>
      Future.value([
        for (var n = 1; n <= pages * 2; n++) ChapterRef('C$n', url(n)),
      ]);
  @override
  Future<List<SearchResult>> search(String query) async => const [];
  @override
  Future<ChapterContent> chapter(String url) async =>
      throw const FetchException('not used');
  @override
  Future<Uint8List?> cover(String url) async => null;
}

class _FakeSource implements Source {
  @override
  final String id, lang;
  final int total;
  final bool fails, isBlocked;

  /// Novels whose page is broken (the rest of the source responds fine).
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
    if (isBlocked) throw const FetchException('verification', blocked: true);
    if (fails) throw const FetchException('down');
    if (broken.contains(key)) throw const ParseException('page changed');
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
      ChapterContent('C', 'text of $url');
  @override
  Future<List<SearchResult>> search(String query) async => const [];
  @override
  Future<Uint8List?> cover(String url) async => null;
}
