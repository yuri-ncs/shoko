import 'package:crypto/crypto.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shoko/db.dart';
import 'package:shoko/l10n.dart';
import 'package:shoko/models.dart';
import 'package:shoko/translator.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

String ch(int n) => 'https://freewebnovel.com/novel/x/chapter-$n';
List<ChapterRef> refs(int from, int to) => [
  for (var n = from; n <= to; n++) ChapterRef('C$n', ch(n)),
];

/// Bytes a text takes on disk, compressed the way the app writes it.
int gz(String text) => gzip.encode(utf8.encode(text)).length;

void main() {
  sqfliteFfiInit();
  late Db db;
  late int id;
  final t0 = DateTime.fromMillisecondsSinceEpoch(1000000);
  final t1 = DateTime.fromMillisecondsSinceEpoch(2000000);
  final info = NovelInfo(
    'x',
    'X Novel',
    'https://freewebnovel.com/x.jpg',
    ch(5),
  );

  setUp(() async {
    db = await Db.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi);
    id = await db.addNovel(info, refs(1, 5), t0);
  });
  tearDown(() => db.close());

  test(
    'backup preview counts duplicates and cancellation leaves data untouched',
    () async {
      final backup = await db.exportData();
      final novels = backup['novels'] as List;
      novels.add({...novels.first as Map<String, Object?>, 'slug': 'new-work'});
      backup['settings'] = {'app_theme': 'light'};
      final before = await db.exportData();
      final result = await db.restoreBackup(backup, t1, (summary) async {
        expect(summary.added, 1);
        expect(summary.existing, 1);
        expect(summary.chapters, 10);
        expect(summary.settings, 1);
        expect(summary.sources, isEmpty);
        return false;
      });
      expect(result, isNull);
      expect(await db.exportData(), before);
      expect(await db.restoreBackup(backup, t1, (_) async => true), 1);
      expect(await db.getSetting('app_theme'), 'light');
      await expectLater(
        db.restoreBackup(
          {'app': 'shoko'},
          t1,
          (_) async => fail('invalid input reached confirmation'),
        ),
        throwsFormatException,
      );
    },
  );

  test(
    'update checks share one interval and only the preference travels in backups',
    () async {
      const day = Duration(days: 1);
      const key = 'app_update_checked';
      final results = await Future.wait([
        db.claimInterval(key, t0, day),
        db.claimInterval(key, t0, day),
      ]);
      expect(results, unorderedEquals([true, false]));
      expect(await db.claimInterval(key, t0.add(day), day), isTrue);
      await db.setSetting('app_update_auto', '0');
      await db.setSetting('app_update_pending', 'local');
      final backup = await db.exportData();
      final settings = backup['settings'] as Map;
      expect(settings['app_update_auto'], '0');
      expect(settings.containsKey(key), isFalse);
      expect(settings.containsKey('app_update_pending'), isFalse);
      backup['settings'] = {'app_update_pending': 'external'};
      await db.importData(backup, t1);
      expect(await db.getSetting('app_update_pending'), 'local');
    },
  );

  test('default backup restores local text and comic pages', () async {
    final book = await db.addNovel(info, refs(1, 1), t0, source: 'local-book');
    final comic = await db.addNovel(info, refs(1, 1), t0, source: 'local-cbz');
    await db.saveContent((await db.chapter(book, 1))!.id, 'original');
    await db.savePages(
      (await db.chapter(comic, 1))!.id,
      2,
      (i) async => Uint8List.fromList([i, 42]),
    );
    final data = jsonDecode(jsonEncode(await db.exportData()));
    await db.deleteNovel(book);
    await db.deleteNovel(comic);
    await db.importData(data, t1);
    final restored = await db.novels();
    int local(String source) =>
        restored.singleWhere((n) => n.source == source).id;
    expect((await db.chapter(local('local-book'), 1))!.content, 'original');
    final pages = db.storedPages((await db.chapter(local('local-cbz'), 1))!)!;
    expect(pages.map((f) => f.readAsBytesSync()), [
      [0, 42],
      [1, 42],
    ]);
  });

  test('corrupt comic pages fail before restoring any novels', () async {
    final comic = await db.addNovel(info, refs(1, 1), t0, source: 'local-cbz');
    final data = jsonDecode(jsonEncode(await db.exportData()));
    await db.deleteNovel(comic);
    data['novels'].last['chapters'].first['pages'] = ['%%%'];
    await expectLater(db.importData(data, t1), throwsFormatException);
    expect(await db.novels(), hasLength(1));
  });

  Future<ChapterRow> chapter(int ord) async => (await db.chapter(id, ord))!;

  test(
    'locked chapters stay outside the reading list until released',
    () async {
      final locked = NovelInfo(
        'y',
        'Y',
        '',
        ch(5),
        lockedChapters: {ch(6): 'Chapter 6'},
      );
      final book = await db.addNovel(locked, refs(1, 5), t0);
      expect((await db.novel(book))!.lockedChapters, locked.lockedChapters);
      expect(await db.chapter(book, 6), isNull);
      await db.saveMeta(book, NovelInfo('y', 'Y', '', ch(6)));
      expect((await db.novel(book))!.lockedChapters, isEmpty);
      expect(await db.appendChapters(book, refs(6, 6), ch(6), t1), 1);
    },
  );

  test('a chapter goes by the number in its title, else its place', () {
    expect(chapterNumber('Chapter 449'), '449');
    expect(chapterNumber('Chapter 0: Prologue, apparently?'), '0');
    expect(chapterNumber('Vol. 2 Ch. 10.5 - The gate'), '10.5');
    expect(chapterNumber('Capítulo 12'), '12');
    expect(chapterNumber('Глава 7'), '7');
    expect(chapterNumber('第3话'), '3');
    expect(chapterNumber('12 - The gate'), '12');
    expect(chapterNumber('Each 5 seconds'), isNull); // "ch" inside a word
    expect(chapterNumber('Prologue'), isNull);
    expect(chapterName(1, 'Chapter 0: Prologue'), 'Chapter 0: Prologue');
    expect(chapterName(1, 'Prologue'), 'Ch. 1 · Prologue');
    expect(chapterName(4, ''), 'Ch. 4');
    expect(chapterNo(445, 'Chapter 449'), '449');
    expect(chapterNo(3, 'The long night'), '3');
  });

  test(
    'the novel row carries the title of the chapter it stopped at',
    () async {
      await db.setPointer(id, 3);
      final novel = (await db.novel(id))!;
      expect(novel.pointerTitle, (await chapter(3)).title);
    },
  );

  test('opening does not mark as read; reaching the end does', () async {
    await db.setPointer(id, 5); // "Read to here" on the last one
    await db.openChapter(id, 5); // opened it and left midway
    var n = (await db.novels()).single;
    expect(n.unread, 1);
    expect(n.isRead(await chapter(4)), isTrue);
    expect(n.isRead(await chapter(5)), isFalse);
    expect(n.stoppedAt, ''); // opened and has not scrolled yet
    await db.saveScroll(id, 5, .38);
    expect((await db.novels()).single.stoppedAt, '38%');
    await db.finishChapter(id, 4); // already read: nothing changes
    expect((await db.novels()).single.unread, 1);
    await db.finishChapter(id, 5);
    n = (await db.novels()).single;
    expect(n.unread, 0);
    expect(n.isRead(await chapter(5)), isTrue);
    expect(n.stoppedAt, 'Read');
  });

  test(
    'each chapter keeps where it was left; moving on reads nothing',
    () async {
      await db.openChapter(id, 2);
      await db.saveScroll(id, 2, .6);
      await db.openChapter(id, 4); // leaves 2 at 60% and jumps over 3
      var n = (await db.novel(id))!;
      expect(n.progressOf(await chapter(2)), .6);
      expect(n.isRead(await chapter(2)), isFalse);
      expect(n.isRead(await chapter(3)), isFalse);
      expect(n.unread, 5); // 1 was jumped over too, opening 2
      expect((await db.history()), isEmpty);

      // The end of a chapter behind the reading point still counts, and going
      // back up in it later doesn't undo that.
      await db.finishChapter(id, 2);
      await db.saveScroll(id, 2, .1);
      n = (await db.novel(id))!;
      expect(n.isRead(await chapter(2)), isTrue);
      expect(n.unread, 4);

      await db.markChapters(id, [1, 3], read: true);
      expect((await db.novel(id))!.unread, 2); // 4 and 5
      await db.markChapters(id, [2, 4], read: false);
      n = (await db.novel(id))!;
      expect(n.progressOf(await chapter(2)), 0);
      expect(n.unread, 3);
      await db.markChapters(id, [4], read: true); // the reading point's own
      n = (await db.novel(id))!;
      expect(n.pointerDone, isTrue);
      expect(n.stoppedAt, 'Read');
      expect(n.unread, 2);
    },
  );

  test('the list read by pages keeps what the Dart rules keep', () async {
    // The novel page's filters, as Dart reads them.
    Future<void> same(String state) async {
      final n = (await db.novel(id))!;
      final all = await db.chapters(id); // newest first
      for (final filter in [0, 1, 2, 3]) {
        final kept = [
          for (final c in all)
            if (switch (filter) {
              1 => !n.isRead(c),
              2 => c.downloaded,
              3 => c.bookmarked,
              _ => true,
            })
              c.ord,
        ];
        final reason = '$state, filter $filter';
        if (filter == 1) expect(n.unread, kept.length, reason: reason);
        expect(
          await db.chapterCount(id, filter: filter),
          kept.length,
          reason: reason,
        );
        for (final desc in [true, false]) {
          final order = desc ? kept : kept.reversed.toList();
          final page = await db.chapterPage(
            id,
            filter: filter,
            desc: desc,
            offset: 0,
            limit: 100,
          );
          expect(page.map((c) => c.ord), order, reason: reason);
          final second = await db.chapterPage(
            id,
            filter: filter,
            desc: desc,
            offset: 1,
            limit: 2,
          );
          expect(
            second.map((c) => c.ord),
            order.skip(1).take(2),
            reason: reason,
          );
          for (final ord in [1, 3, 5]) {
            final before = order.takeWhile((o) => desc ? o > ord : o < ord);
            expect(
              await db.chapterPosition(id, ord, filter: filter, desc: desc),
              before.length,
              reason: '$reason, position of $ord',
            );
          }
        }
      }
      // Storage's "already read" (what "Delete the ones I've read" frees)
      // is the same rule.
      final readDownloaded = all.where((c) => c.downloaded && n.isRead(c));
      expect(
        await db.readDownloadSize(),
        readDownloaded.length * gz('x'),
        reason: '$state, storage',
      );
    }

    for (final ord in [1, 2, 3, 4]) {
      await db.saveContent((await chapter(ord)).id, 'x');
    }
    await same('nothing read');
    await db.openChapter(id, 2);
    await db.saveScroll(id, 2, .6);
    await db.openChapter(id, 4); // 2 at 60%, 3 jumped over
    await db.markChapters(id, [1], read: true);
    await db.setBookmarked(id, [2, 5], true);
    await same('read here and there');
    await db.setPointer(id, 3); // every chapter by the reading point again
    await same('read to here');
    await db.finishChapter(id, 3);
    await same('the reading point read to the end');

    // An old position: the reading point's chapter scrolled to the end but
    // not marked done, with no progress of its own.
    await db.close();
    db = await Db.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi);
    await db.importData({
      'app': 'shoko',
      'novels': [
        {
          'slug': 'x',
          'title': 'X',
          'cover_url': '',
          'latest_url': ch(5),
          'pointer_ord': 3,
          'pointer_offset': 1.0,
          'pointer_done': 0,
          'chapters': [
            for (final r in refs(1, 5)) {'title': r.title, 'url': r.url},
          ],
        },
      ],
    }, t1);
    id = (await db.novels()).single.id;
    await same('an old position at the end of the reading point');
  });

  test('thousands of chosen chapters fit in SQLite statements', () async {
    // 40,000: past the 32,766 values of the desktop SQLite, so this fails
    // without pieces here too (Android 11 and older stop at 999).
    final ords = [for (var o = 1; o <= 40000; o++) o];
    await db.markChapters(id, ords, read: true);
    expect((await db.novel(id))!.unread, 0);
    await db.setBookmarked(id, ords, true);
    expect(await db.chapterCount(id, filter: 3), 5);
    await db.saveContent((await chapter(2)).id, 'text');
    final queue = await db.chaptersToDownload(id, 0, 3, ords: ords.toSet());
    expect(queue.map((c) => c.ord), [1, 3, 4]);
    expect(await db.clearContentOf(id, ords), 1);
  });

  test('small reads: the newest chapter, a stretch, titles ahead', () async {
    expect((await db.latestChapter(id))!.ord, 5);
    expect((await db.chaptersBetween(id, 2, 4)).map((c) => c.ord), [3, 2]);
    expect(await db.chapterTitles(id, from: 4), [(4, 'C4'), (5, 'C5')]);
    expect(await db.chapterTitles(id, from: -10, limit: 2), [
      (1, 'C1'),
      (2, 'C2'),
    ]);
    final empty = await db.addNovel(
      const NovelInfo('none', 'None', '', ''),
      const [],
      t0,
    );
    expect(await db.latestChapter(empty), isNull);
  });

  test(
    'unread: chapters read ahead of the reading point do not count',
    () async {
      await db.openChapter(id, 2);
      await db.markChapters(id, [4, 5], read: true);
      // 1 was jumped over, 2 is open, 3 untouched; 4 and 5 read ahead.
      expect((await db.novel(id))!.unread, 3);
    },
  );

  test('a long list goes in whole, in order, across batches', () async {
    final long = await db.addNovel(
      const NovelInfo('long', 'Long', '', 'https://x.example/2500'),
      [
        for (var i = 1; i <= 2500; i++)
          ChapterRef('Chapter $i', 'https://x.example/$i'),
      ],
      t0,
    );
    final n = (await db.novel(long))!;
    expect((n.total, n.unread), (2500, 2500));
    expect((await db.chapter(long, 2001))!.url, 'https://x.example/2001');
  });

  test('history shows how far each chapter was read', () async {
    await db.openChapter(id, 1);
    await db.addHistory(id, 1, 'one', t0);
    await db.saveScroll(id, 1, .25);
    await db.openChapter(id, 2);
    await db.addHistory(id, 2, 'two', t1);
    final rows = await db.history();
    expect(rows.map((h) => h.progress), ['', '25%']);
  });

  test('switching translators clears the stored translations', () async {
    final c = (await db.chapters(id)).first;
    await db.saveContent(c.id, 'text');
    await db.saveTranslation(c.id, 'device translation');
    await db.setSetting(translatorKey, 'device');
    expect(
      await syncTranslationCache(db),
      0,
    ); // first time on device: keeps them
    await db.setSetting(translatorKey, 'ai');
    await db.setSetting(aiModelKey, 'model-a');
    expect(await syncTranslationCache(db), 1); // now AI: translate again
    expect((await db.chapter(id, c.ord))!.translated, isNull);
    expect((await db.chapter(id, c.ord))!.content, 'text');
    expect(await syncTranslationCache(db), 0); // nothing changed
  });

  test('novel data and arrival date of new chapters', () async {
    var n = (await db.novels()).single;
    expect(n.author, '');
    await db.saveMeta(
      id,
      NovelInfo(
        'x',
        'X',
        '',
        ch(5),
        author: 'Author',
        status: 'OnGoing',
        synopsis: 'Summary.',
      ),
    );
    n = (await db.novels()).single;
    expect([n.author, n.status, n.synopsis], ['Author', 'OnGoing', 'Summary.']);
    await db.appendChapters(id, refs(6, 7), ch(7), t1);
    final chapters = await db.chapters(id);
    // Those added with the novel have no date; those from a check do.
    expect(chapters.where((c) => c.addedAt != null).map((c) => c.ord).toSet(), {
      6,
      7,
    });
    expect(chapters.firstWhere((c) => c.ord == 7).addedAt, t1);
    // Home's "Latest chapters": what arrived and hasn't been opened.
    n = (await db.novels()).single;
    expect(
      [n.fresh, n.lastAdded, n.latestTitle],
      [2, t1, chapters.firstWhere((c) => c.ord == 7).title],
    );
    await db.setPointer(id, 6);
    expect((await db.novels()).single.fresh, 1);
  });

  test('sources: install, reorder, disable and remove', () async {
    const row = SourceRow(
      id: 'someone/site-x',
      name: 'Site X',
      lang: 'pt-BR',
      origins: ['https://site-x.example'],
      version: 1,
      sha256: 'abc',
      repoUrl: 'https://repo.example/shoko.json',
    );
    // The app ships with no source: the list starts empty.
    expect(await db.sources(), isEmpty);
    await db.saveSource(
      const SourceRow(
        id: 'other/site-y',
        name: 'Site Y',
        lang: 'en',
        origins: ['https://site-y.example'],
        version: 1,
      ),
      'registerSource({})',
    );
    await db.saveSource(row, 'registerSource({})');
    var all = await db.sources();
    expect(all.map((s) => s.id), ['other/site-y', 'someone/site-x']);
    expect(all.last.origins, ['https://site-x.example']);
    expect(await db.sourceScript('someone/site-x'), 'registerSource({})');
    expect(await db.sourceScript('nobody/nothing'), isNull);

    await db.reorderSources(['someone/site-x', 'other/site-y']);
    await db.setSourceEnabled('other/site-y', false);
    all = await db.sources();
    expect(all.map((s) => s.id), ['someone/site-x', 'other/site-y']);
    expect(all.last.enabled, isFalse);

    // Updating the source swaps script and version, but not position or switch.
    await db.setSourceEnabled('someone/site-x', false);
    await db.saveSource(
      const SourceRow(
        id: 'someone/site-x',
        name: 'Site X',
        lang: 'pt-BR',
        origins: ['https://site-x.example'],
        version: 2,
      ),
      'new',
    );
    all = await db.sources();
    expect(
      [all.first.id, all.first.version, all.first.enabled],
      ['someone/site-x', 2, false],
    );
    expect(await db.sourceScript('someone/site-x'), 'new');

    expect(await db.deleteSource('nobody/nothing'), isFalse);
    expect(await db.deleteSource('someone/site-x'), isTrue);
    expect((await db.sources()).single.id, 'other/site-y');
  });

  test('backup carries each novel source and the installed sources', () async {
    await db.saveSource(
      SourceRow(
        id: 'someone/site-x',
        name: 'Site X',
        lang: 'en',
        origins: const ['https://site-x.example'],
        version: 3,
        // The real sha: it is checked again on restore.
        sha256: sha256.convert(utf8.encode('registerSource({})')).toString(),
        repoUrl: 'https://repo.example/shoko.json',
      ),
      'registerSource({})',
    );
    await db.addNovel(
      const NovelInfo(
        'x',
        'Namesake on Site X',
        '',
        'https://site-x.example/c1',
      ),
      const [ChapterRef('C1', 'https://site-x.example/c1')],
      t0,
      source: 'someone/site-x',
    );
    final data = await db.exportData();
    expect(data['version'], 4);

    final other = await Db.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
    addTearDown(other.close);
    expect(await other.importData(data, t1), 2);
    final novels = await other.novels();
    // Same slug "x", one in each source: both get in.
    expect(novels.map((n) => n.source).toSet(), {
      'freewebnovel',
      'someone/site-x',
    });
    expect((await other.sources()).map((s) => s.id), ['someone/site-x']);
    expect(await other.sourceScript('someone/site-x'), 'registerSource({})');
    expect(await other.importData(data, t1), 0); // repeating does not duplicate

    // Old backup (version 2), no source: everything comes in as freewebnovel.
    final old = {
      'app': 'shoko',
      'version': 2,
      'novels': [
        {
          'slug': 'old',
          'title': 'Old',
          'cover_url': '',
          'latest_url': ch(1),
          'pointer_ord': 1,
          'pointer_offset': 0.0,
          'chapters': [
            {'title': 'C1', 'url': ch(1)},
          ],
        },
      ],
    };
    expect(await other.importData(old, t1), 1);
    expect(
      (await other.novels()).firstWhere((n) => n.slug == 'old').source,
      'freewebnovel',
    );
  });

  test('categories, logs, reset and wipe everything', () async {
    await db.setShelf([id], 'Isekai');
    expect(await db.shelfCounts(), {'Isekai': 1});
    await db.renameShelf('Isekai', null); // deleting sends it back to Reading
    expect((await db.novels()).single.shelf, readingShelf);

    await db.addLog(logError, 'Download', 'failed');
    await db.addLog(logWarning, 'Translation', 'old model');
    expect((await db.logs()).map((l) => l.level), [logWarning, logError]);
    expect((await db.logs(level: logError)).single.message, 'failed');
    expect(await db.errorsSince(DateTime.fromMillisecondsSinceEpoch(0)), 1);
    await db.clearLogs();
    expect(await db.logs(), isEmpty);

    await db.setSetting('app_theme', 'light');
    await db.setSetting('shelves', '["Isekai"]');
    // Language and launcher icon are applied once and not on reset: deleting
    // them would leave the app showing one value and saving another.
    const kept = [
      'lock_after',
      'hide_in_recents',
      'always_anonymous',
      'app_lang',
      'app_icon',
    ];
    for (final k in kept) {
      await db.setSetting(k, '1');
    }
    await db.resetSettings();
    expect(await db.getSetting('app_theme'), isNull);
    expect(await db.getSetting('shelves'), '["Isekai"]'); // categories stay
    for (final k in kept) {
      expect(await db.getSetting(k), '1', reason: '$k stays');
    }

    await db.wipe();
    expect(await db.novels(), isEmpty);
    expect(await db.getSetting('shelves'), isNull);
  });

  test('renaming or deleting a category leaves its old name nowhere', () async {
    await db.setShelf([id], 'Webtoons');
    final setups = {
      'shelves': '["Webtoons","Wuxia"]',
      'hidden_shelves': '["Webtoons"]',
      'dl_new_shelves': '["Webtoons","Reading"]',
      'add_shelf': 'Webtoons',
    };
    for (final e in setups.entries) {
      await db.setSetting(e.key, e.value);
    }
    // A setting that names a category goes in [setups]: this scans them all.
    Future<List<Object?>> holding(String name) async => [
      for (final MapEntry(:key, :value)
          in ((await db.exportData())['settings'] as Map).entries)
        if ('$value'.contains(name)) key,
    ];

    await db.renameShelf('Webtoons', 'Manhwa');
    expect((await db.novels()).single.shelf, 'Manhwa');
    expect(await holding('Webtoons'), isEmpty);
    expect(await db.getSetting('shelves'), '["Manhwa","Wuxia"]');
    expect(await db.getSetting('hidden_shelves'), '["Manhwa"]');
    expect(await db.getSetting('dl_new_shelves'), '["Manhwa","Reading"]');
    expect(await db.getSetting('add_shelf'), 'Manhwa');

    await db.renameShelf('Manhwa', null);
    expect((await db.novels()).single.shelf, readingShelf);
    expect(await holding('Manhwa'), isEmpty);
    expect(await db.getSetting('shelves'), '["Wuxia"]');
    expect(await db.getSetting('hidden_shelves'), '[]'); // Reading stays shown
    expect(await db.getSetting('dl_new_shelves'), '["Reading"]');
    expect(await db.getSetting('add_shelf'), readingShelf);
  });

  test('addNovel: everything unread, checked now', () async {
    final n = (await db.novels()).single;
    expect(n.unread, 5);
    expect(n.pointerOrd, 0);
    expect(n.checkedAt, t0);
    expect(n.latestUrl, ch(5));
    expect(await db.lastChapterUrl(id), ch(5));
  });

  test('repeated addNovel does not duplicate', () async {
    expect(await db.addNovel(info, refs(1, 5), t1), id);
    expect((await db.chapters(id)).length, 5);
    expect((await db.novels()).single.checkedAt, t0);
  });

  test('pointer only moves forward on its own', () async {
    await db.openChapter(id, 3);
    // Opened but not finished, and 1 and 2 were jumped over: all unread.
    expect((await db.novel(id))!.unread, 5);
    await db.openChapter(id, 1);
    expect((await db.novel(id))!.pointerOrd, 3);
  });

  test('saveScroll only writes on the pointer chapter', () async {
    await db.openChapter(id, 3);
    await db.saveScroll(id, 3, 120.0);
    await db.saveScroll(id, 1, 50.0);
    expect((await db.novel(id))!.pointerOffset, 120.0);
  });

  test('setPointer goes back on purpose', () async {
    await db.openChapter(id, 3);
    await db.saveScroll(id, 3, 120.0);
    await db.setPointer(id, 1);
    final n = (await db.novel(id))!;
    expect(n.pointerOrd, 1);
    expect(n.pointerOffset, 0);
    expect(n.unread, 5); // back to 1 without finishing: all five unread
  });

  test('appendChapters is idempotent', () async {
    expect(await db.appendChapters(id, refs(6, 7), ch(7), t1), 2);
    var n = (await db.novel(id))!;
    expect(n.unread, 7);
    expect(n.latestUrl, ch(7));
    expect(n.checkedAt, t1);
    expect((await db.chapter(id, 7))!.url, ch(7));
    expect(await db.appendChapters(id, refs(6, 7), ch(7), t1), 0);
    n = (await db.novel(id))!;
    expect(n.unread, 7);
    expect((await db.chapters(id)).length, 7);
  });

  test('stored content survives and the listing does not load it', () async {
    final c = (await db.chapter(id, 2))!;
    await db.saveContent(c.id, 'text');
    await db.appendChapters(id, refs(6, 6), ch(6), t1);
    expect((await db.chapter(id, 2))!.content, 'text');
    final list = await db.chapters(id);
    expect(list.map((e) => e.ord), [6, 5, 4, 3, 2, 1]);
    expect(list.every((e) => e.content == null), isTrue);
  });

  test('deleteNovel removes novel and chapters', () async {
    await db.deleteNovel(id);
    expect(await db.novels(), isEmpty);
    expect(await db.chapter(id, 1), isNull);
  });

  test('settings', () async {
    expect(await db.getSetting('font'), isNull);
    await db.setSetting('font', '18');
    await db.setSetting('font', '20');
    expect(await db.getSetting('font'), '20');
  });

  test(
    'closing one connection does not kill another on the same file (screen vs daily task)',
    () async {
      final dir = Directory.systemTemp.createTempSync('shoko');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/shoko.db';
      final ui = await Db.open(path: path, factory: databaseFactoryFfi);
      final background = await Db.open(path: path, factory: databaseFactoryFfi);
      await background.close();
      await ui.setSetting('k', 'v');
      expect(await ui.getSetting('k'), 'v');
      await ui.close();
    },
  );

  test('a stored cover is a file next to the chapters; a new one replaces '
      'it', () async {
    expect((await db.novel(id))!.cover, isNull);
    await db.saveCover(id, Uint8List.fromList([1, 2, 3]));
    final first = (await db.novels()).single.cover!;
    expect(first.readAsBytesSync(), [1, 2, 3]);
    expect(await db.coversSize(), 3);
    // A new cover gets a new name (screens cache images by path); the old
    // file goes.
    await db.saveCover(id, Uint8List.fromList([4, 5]));
    final second = (await db.novel(id))!.cover!;
    expect(second.path, isNot(first.path));
    expect(first.existsSync(), isFalse);
    expect(second.readAsBytesSync(), [4, 5]);
    await db.clearCovers();
    expect((await db.novel(id))!.cover, isNull);
    expect(second.existsSync(), isFalse);
    // Deleting the novel takes its cover along.
    await db.saveCover(id, Uint8List.fromList([6]));
    final third = (await db.novel(id))!.cover!;
    await db.deleteNovel(id);
    expect(third.existsSync(), isFalse);
  });

  test('appendChapters on a removed novel creates no orphans', () async {
    await db.deleteNovel(id);
    expect(await db.appendChapters(id, refs(6, 7), ch(7), t1), 0);
    expect(await db.chapter(id, 6), isNull);
  });

  test('version 1 database is migrated without losing data', () async {
    final dir = Directory.systemTemp.createTempSync('shoko');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/shoko.db';
    final v1 = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (d, _) async {
          await d.execute("""
CREATE TABLE novels(id INTEGER PRIMARY KEY, slug TEXT NOT NULL UNIQUE, title TEXT NOT NULL,
  cover_url TEXT NOT NULL, latest_url TEXT NOT NULL, pointer_ord INTEGER NOT NULL DEFAULT 0,
  pointer_offset REAL NOT NULL DEFAULT 0, checked_at INTEGER)""");
          await d.execute("""
CREATE TABLE chapters(id INTEGER PRIMARY KEY, novel_id INTEGER NOT NULL, ord INTEGER NOT NULL,
  title TEXT NOT NULL, url TEXT NOT NULL, content TEXT,
  UNIQUE(novel_id, ord), UNIQUE(novel_id, url))""");
          await d.execute(
            'CREATE TABLE settings(key TEXT PRIMARY KEY, value TEXT NOT NULL)',
          );
          await d.insert('novels', {
            'slug': 'v',
            'title': 'Old',
            'cover_url': '',
            'latest_url': ch(1),
            'pointer_ord': 3,
          });
        },
      ),
    );
    await v1.close();
    final migrated = await Db.open(path: path, factory: databaseFactoryFfi);
    final n = (await migrated.novels()).single;
    expect(n.title, 'Old');
    expect(n.pointerOrd, 3);
    expect(n.cover, isNull);
    expect(n.notify, isTrue);
    expect(n.shelf, readingShelf);
    await migrated.appendChapters(n.id, refs(1, 1), ch(1), t1);
    final first = (await migrated.chapter(n.id, 1))!.id;
    await migrated.saveContent(first, 'en');
    await migrated.saveTranslation(first, 'pt');
    expect((await migrated.chapter(n.id, 1))!.translated, 'pt');
    await migrated.saveCover(n.id, Uint8List.fromList([9]));
    expect((await migrated.novel(n.id))!.cover!.readAsBytesSync(), [9]);
    await migrated.close();
  });

  test(
    'chaptersToDownload: only without text, after the pointer, in order and limited',
    () async {
      await db.saveContent((await db.chapter(id, 3))!.id, 'text');
      await db.openChapter(id, 1);
      final list = await db.chaptersToDownload(id, 1, 2);
      expect(list.map((c) => c.ord), [2, 4]);
    },
  );

  group('backup', () {
    Future<Db> fresh() =>
        Db.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi);

    test(
      'exports and restores library, progress and settings into an empty database',
      () async {
        await db.openChapter(id, 3);
        await db.saveScroll(id, 3, 120.0);
        await db.setSetting('font_size', '20');
        await db.setShelf([id], plannedShelf);
        await db.setNotifyLevel(id, 2);
        await db.setBookmarked(id, [4], true);
        String row(NovelRow n) =>
            '${n.slug} ${n.title} ${n.pointerOrd} ${n.pointerOffset} '
            '${n.pointerDone} ${n.unread} ${n.shelf} ${n.notifyLevel}';
        final was = row((await db.novels()).single);
        final data = await db.exportData();
        await db.close();
        db = await fresh();
        expect(await db.importData(data, t1), 1);
        final n = (await db.novels()).single;
        // Restored as it was: the unread count included.
        expect(row(n), was);
        expect((await db.chapter(n.id, 4))!.bookmarked, isTrue);
        expect((await db.chapter(n.id, 5))!.url, ch(5));
        expect(await db.getSetting('font_size'), '20');
      },
    );

    test('importing over an existing novel only advances progress', () async {
      await db.openChapter(id, 2);
      final behind = await db.exportData();
      await db.openChapter(id, 4);
      final ahead = await db.exportData();
      expect(await db.importData(behind, t1), 0);
      expect((await db.novel(id))!.pointerOrd, 4);
      await db.setPointer(id, 1);
      expect(await db.importData(ahead, t1), 0);
      expect((await db.novel(id))!.pointerOrd, 4);
      expect((await db.chapters(id)).length, 5);
    });

    test(
      'a file that is not a Shoko backup is rejected without changing anything',
      () async {
        for (final bad in <Object?>[
          {'app': 'other', 'novels': []},
          {'app': 'shoko', 'novels': 'x'},
          {
            'app': 'shoko',
            'novels': [
              {'slug': 1},
            ],
          },
          [1, 2],
        ]) {
          await expectLater(db.importData(bad, t1), throwsFormatException);
        }
        expect((await db.novels()).length, 1);
      },
    );
  });

  test(
    'stored translation sits next to the original and out of the listing',
    () async {
      final c = (await db.chapter(id, 2))!;
      expect(c.translated, isNull);
      await db.saveContent(c.id, 'original');
      await db.saveTranslation(c.id, 'translated');
      final again = (await db.chapter(id, 2))!;
      expect((again.content, again.translated), ('original', 'translated'));
      expect(
        (await db.chapters(id)).every((e) => e.translated == null),
        isTrue,
      );
      expect(
        (await db.chapters(id)).where((e) => e.downloaded).map((e) => e.ord),
        [2],
      );
      final n = (await db.novel(id))!;
      expect((n.total, n.downloaded), (5, 1));
    },
  );

  test('downloaded size per novel and deleting what has been read', () async {
    for (final ord in [1, 2, 4]) {
      await db.saveContent((await db.chapter(id, ord))!.id, 'x' * 10);
    }
    await db.saveTranslation((await db.chapter(id, 2))!.id, 'y' * 5);
    // Size is the on-disk one: three originals and a translation, compressed.
    expect(await db.downloadSizes(), {id: 3 * gz('x' * 10) + gz('y' * 5)});
    await db.setPointer(id, 3); // "Read to here"
    await db.openChapter(id, 3);
    // By default the last 3 read are kept: with the pointer at 3, nothing goes.
    expect(await db.clearReadContent(id), 0);
    expect(
      await db.clearReadContent(id, keep: 0),
      2,
    ); // chapters 1 and 2; 4 has not been read yet
    expect((await db.chapter(id, 2))!.content, isNull);
    expect((await db.chapter(id, 2))!.translated, isNull);
    expect((await db.chapter(id, 4))!.content, isNotNull);
    expect(await db.downloadSizes(), {id: gz('x' * 10)});
  });

  test(
    'a chapter of pictures is stored whole, read back, and deleted',
    () async {
      final c = await chapter(2);
      final pic = Uint8List.fromList([1, 2, 3]);
      // A page that fails leaves nothing behind.
      await expectLater(
        db.savePages(c.id, 3, (i) async {
          if (i == 2) throw Exception('page 3 did not come');
          return pic;
        }),
        throwsException,
      );
      expect((await chapter(2)).downloaded, isFalse);
      expect(db.storedPages(await chapter(2)), isNull);

      await db.savePages(c.id, 3, (i) async => pic);
      final stored = db.storedPages(await chapter(2))!;
      expect(stored, hasLength(3));
      expect(await stored.last.readAsBytes(), pic);
      expect((await db.downloadSizes())[id], greaterThanOrEqualTo(9));
      // A chapter of text isn't mistaken for one of pictures.
      await db.saveContent((await chapter(1)).id, 'text');
      expect(db.storedPages(await chapter(1)), isNull);

      expect(await db.clearContentOf(id, [2]), 1);
      expect(stored.first.existsSync(), isFalse);
    },
  );

  test('per-novel bell: on by default and persisted', () async {
    expect((await db.novel(id))!.notify, isTrue);
    await db.setNotify(id, false);
    expect((await db.novels()).single.notify, isFalse);
  });

  test('backup with downloaded chapters and without progress', () async {
    await db.openChapter(id, 3);
    await db.saveContent((await db.chapter(id, 2))!.id, 'text');
    await db.saveTranslation((await db.chapter(id, 2))!.id, 'translation');
    await db.setSetting('font_size', '20');
    final data = await db.exportData(
      progress: false,
      settings: false,
      content: true,
    );
    await db.close();
    db = await Db.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi);
    expect(await db.importData(data, t1), 1);
    final n = (await db.novels()).single;
    expect(n.pointerOrd, 0);
    expect(await db.getSetting('font_size'), isNull);
    final c = (await db.chapter(n.id, 2))!;
    expect((c.content, c.translated), ('text', 'translation'));
    expect((await db.chapter(n.id, 1))!.content, isNull);
  });

  test('deleting read chapters of all novels and how much it frees', () async {
    for (final ord in [1, 2, 4]) {
      await db.saveContent((await db.chapter(id, ord))!.id, 'x' * 10);
    }
    await db.setPointer(id, 3); // "Read to here"
    expect(await db.readDownloadSize(), 2 * gz('x' * 10));
    // A chapter marked unread again isn't among the read ones.
    await db.markChapters(id, [2], read: false);
    expect(await db.readDownloadSize(), gz('x' * 10));
    expect(await db.clearAllReadContent(), 1);
    expect(await db.readDownloadSize(), 0);
    expect((await db.chapter(id, 2))!.content, isNotNull);
    expect((await db.chapter(id, 4))!.content, isNotNull);
  });

  test(
    'notification center: records, counts unread and marks as read',
    () async {
      final old = t0.subtract(const Duration(days: 120));
      await db.addEvent(id, 'chapters', 'X Novel', '2 new chapters', old);
      await db.addEvent(id, 'chapters', 'X Novel', '1 new chapter', t0);
      await db.addEvent(id, 'download', 'X Novel', '3 chapters downloaded', t1);
      // Recording a new event discards those older than 90 days.
      final all = await db.events();
      expect(all.map((e) => e.body), [
        '3 chapters downloaded',
        '1 new chapter',
      ]);
      expect(await db.unreadEvents(), 2);
      await db.markEventRead(all.first.id);
      expect(await db.unreadEvents(), 1);
      await db.markAllEventsRead();
      expect(await db.unreadEvents(), 0);
      expect((await db.events()).every((e) => e.read), isTrue);
    },
  );

  test('novel knows whether the current chapter is downloaded', () async {
    await db.openChapter(id, 2);
    expect((await db.novel(id))!.currentDownloaded, isFalse);
    await db.saveContent((await db.chapter(id, 2))!.id, 'text');
    expect((await db.novel(id))!.currentDownloaded, isTrue);
  });

  test('a guessed chapter list fills in; the real one corrects it', () async {
    final novel = await db.addNovel(
      NovelInfo('g', 'G', '', ch(3)),
      const [],
      t0,
    );
    String link(int n) => 'https://x.example/g/$n';
    Future<List<(int, String, String)>> stored() async => [
      for (final c in (await db.chapters(novel)).reversed)
        (c.ord, c.title, c.url),
    ];
    // Worked out from a pattern: links built, titles are placeholders.
    await db.addChapterPage(novel, [
      for (var n = 1; n <= 3; n++) ChapterRef('Chapter $n', link(n)),
    ], guessed: true);
    expect(await stored(), [
      (1, 'Chapter 1', link(1)),
      (2, 'Chapter 2', link(2)),
      (3, 'Chapter 3', link(3)),
    ]);
    // The source's index, last piece first: real titles, and chapter 3 turns
    // out to have another link.
    await db.addChapterPage(novel, [
      ChapterRef('The end', 'https://x.example/g/3-final'),
    ], first: 3);
    await db.addChapterPage(novel, [
      ChapterRef('The start', link(1)),
      ChapterRef('The middle', link(2)),
    ]);
    expect(await stored(), [
      (1, 'The start', link(1)),
      (2, 'The middle', link(2)),
      (3, 'The end', 'https://x.example/g/3-final'),
    ]);
    // The guess coming again (the list being finished later) changes nothing.
    await db.addChapterPage(novel, [
      for (var n = 1; n <= 3; n++) ChapterRef('Chapter $n', link(n)),
    ], guessed: true);
    expect((await stored()).map((c) => c.$2), [
      'The start',
      'The middle',
      'The end',
    ]);
    await db.deleteNovel(novel);
  });

  test('a corrected link keeps its row; files of the wrong link go', () async {
    final novel = await db.addNovel(NovelInfo('k', 'K', '', ''), const [], t0);
    String link(int n) => 'https://x.example/k/$n';
    await db.addChapterPage(novel, [
      for (var n = 1; n <= 4; n++) ChapterRef('Chapter $n', link(n)),
    ], guessed: true);
    final ids = [for (var o = 1; o <= 4; o++) (await db.chapter(novel, o))!.id];
    for (final o in [2, 3, 4]) {
      await db.saveContent(ids[o - 1], 'text from a guessed link');
    }
    await db.setBookmarked(novel, [2, 3], true);
    await db.markChapters(novel, [2], read: true);
    File file(int i) => File('${db.files.path}/$novel/${ids[i]}.gz');
    // The real list: chapter 2's link was the 1st place's, and 4's the 3rd's.
    await db.addChapterPage(novel, [
      ChapterRef('One', link(2)),
      ChapterRef('Two', 'https://x.example/k/2b'),
    ]);
    await db.addChapterPage(novel, [ChapterRef('Three', link(4))], first: 3);
    for (final o in [1, 2, 3]) {
      expect((await db.chapter(novel, o))!.id, ids[o - 1], reason: 'place $o');
    }
    final two = (await db.chapter(novel, 2))!;
    expect([two.bookmarked, two.progress, two.downloaded], [true, 1.0, false]);
    expect((await db.chapter(novel, 3))!.bookmarked, isTrue);
    expect(await db.chapter(novel, 4), isNull); // gave its link to place 3
    for (final i in [1, 2, 3]) {
      expect(file(i).existsSync(), isFalse, reason: 'file of place ${i + 1}');
    }
  });

  test('shelves: Reading by default, move and mark as read in bulk', () async {
    final other = await db.addNovel(
      NovelInfo('y', 'Y', '', ch(2)),
      refs(1, 2),
      t0,
    );
    expect((await db.novel(id))!.shelf, readingShelf);
    await db.setShelf([id, other], finishedShelf);
    expect((await db.novels()).map((n) => n.shelf).toSet(), {finishedShelf});
    final before = (await db.novel(id))!;
    await db.markNovelsRead([id]);
    expect((await db.novel(id))!.unread, 0);
    // Undo puts the reading point back; marking again goes on as before.
    await db.restorePointer(before);
    final undone = (await db.novel(id))!;
    expect(undone.unread, before.unread);
    expect(undone.pointerOrd, before.pointerOrd);
    expect(undone.pointerDone, before.pointerDone);
    await db.markNovelsRead([id]);
    expect((await db.novel(id))!.unread, 0);
    expect((await db.novel(other))!.unread, 2);
    await db.deleteNovels([id, other]);
    expect(await db.novels(), isEmpty);
    expect(await db.chapter(other, 1), isNull);
  });

  test(
    'history: rereading a chapter does not duplicate; delete one and clear all',
    () async {
      await db.addHistory(id, 1, 'C1', t0);
      await db.addHistory(id, 2, 'C2', t0);
      await db.addHistory(id, 1, 'C1', t1);
      final h = await db.history();
      expect(h.map((e) => (e.ord, e.novelTitle, e.readAt)), [
        (1, 'X Novel', t1),
        (2, 'X Novel', t0),
      ]);
      await db.deleteHistory(h.last.id);
      expect((await db.history()).single.ord, 1);
      await db.clearHistory();
      expect(await db.history(), isEmpty);
    },
  );

  test('removing a novel takes its history and notifications along', () async {
    await db.addHistory(id, 1, 'C1', t0);
    await db.addEvent(id, 'chapters', 'X Novel', '1 new chapter', t0);
    await db.deleteNovel(id);
    expect(await db.history(), isEmpty);
    expect(await db.events(), isEmpty);
  });

  test(
    'novel address: stored when adding, when updating and in the backup',
    () async {
      final id = await db.addNovel(
        const NovelInfo(
          'k',
          'Novel',
          '',
          'https://x.example/c1',
          url: 'https://x.example/novel',
        ),
        const [ChapterRef('C1', 'https://x.example/c1')],
        DateTime(2026),
        source: 'test/x',
      );
      expect((await db.novel(id))!.url, 'https://x.example/novel');
      await db.saveMeta(
        id,
        const NovelInfo(
          'k',
          'Novel',
          '',
          'https://x.example/c1',
          url: 'https://x.example/new',
        ),
      );
      expect((await db.novel(id))!.url, 'https://x.example/new');

      final backup = await db.exportData();
      await db.deleteNovel(id);
      await db.importData(backup, DateTime(2026));
      expect(
        (await db.novels()).singleWhere((n) => n.source == 'test/x').url,
        'https://x.example/new',
      );
    },
  );

  test(
    'backup: only sources with HTTPS and a script matching the sha256 get in',
    () async {
      const script = 'registerSource({})';
      final sha = sha256.convert(utf8.encode(script)).toString();
      Map<String, Object?> source(String id, {String? origins, String? hash}) =>
          {
            'id': id,
            'name': id,
            'lang': 'en',
            'origins': origins ?? '["https://ok.example"]',
            'version': 1,
            'script': script,
            'sha256': hash ?? sha,
            'repo_url': 'https://repo.example/shoko.json',
            'enabled': 1,
            'position': 5,
          };
      final added = await db.importData({
        'app': 'shoko',
        'version': 3,
        'novels': <Object>[],
        'sources': [
          source('good/source'),
          source('bad/not-a-list', origins: 'x'),
          source('bad/wrong-list', origins: '[1]'),
          source('bad/no-https', origins: '["http://ok.example"]'),
          source('bad/no-origin', origins: '[]'),
          source('bad/sha', hash: 'a' * 64),
          source(''),
        ],
      }, DateTime(2026));
      expect(added, 0);
      // Reading the sources still works, and only the good one got in.
      expect((await db.sources()).map((s) => s.id), ['good/source']);
    },
  );

  test('preview: opening a search result keeps it off the library', () async {
    final previewId = await db.addNovel(
      const NovelInfo('preview', 'Preview', '', 'https://x.example/p/2'),
      const [
        ChapterRef('C1', 'https://x.example/p/1'),
        ChapterRef('C2', 'https://x.example/p/2'),
      ],
      t0,
      source: 'test/x',
      inLibrary: false,
    );
    // It can be opened and read, but shows up in no library listing.
    expect((await db.novel(previewId))!.inLibrary, isFalse);
    expect((await db.chapters(previewId)).length, 2);
    expect((await db.novels()).map((n) => n.id), [id]);
    expect((await db.shelfCounts()).values.fold<int>(0, (a, b) => a + b), 1);
    expect(await db.novelsOfSource(['test/x']), 0);
    expect((await db.exportData())['novels'], hasLength(1));

    // Reading in the preview stores progress; on add, it is still there.
    await db.openChapter(previewId, 2);
    await db.addToLibrary(previewId);
    final added = (await db.novels()).firstWhere((n) => n.id == previewId);
    expect([added.inLibrary, added.pointerOrd], [true, 2]);

    // An abandoned preview goes away with chapters and history; library stays.
    final other = await db.addNovel(
      const NovelInfo('other', 'Other', '', 'https://x.example/o/1'),
      const [ChapterRef('C1', 'https://x.example/o/1')],
      t0,
      source: 'test/x',
      inLibrary: false,
    );
    await db.addHistory(other, 1, 'C1', t0);
    expect(await db.purgePreviews(), 1);
    expect(await db.novel(other), isNull);
    expect(await db.chapters(other), isEmpty);
    expect((await db.novels()).length, 2);
  });

  test(
    'release date: comes from the list or from when the chapter is downloaded',
    () async {
      final day = DateTime(2026, 3, 4);
      final novel = await db.addNovel(
        const NovelInfo('dates', 'Dates', '', 'https://x.example/d/2'),
        [
          ChapterRef('C1', 'https://x.example/d/1', date: day),
          const ChapterRef('C2', 'https://x.example/d/2'),
        ],
        t0,
        source: 'test/x',
      );
      var list = await db.chapters(novel); // newest first
      expect([list[1].publishedAt, list[0].publishedAt], [day, null]);

      await db.saveContent(list[0].id, 'text', published: DateTime(2026, 3, 9));
      await db.saveContent(
        list[1].id,
        'text',
      ); // no date: does not erase the existing one
      list = await db.chapters(novel);
      expect(
        [list[1].publishedAt, list[0].publishedAt],
        [day, DateTime(2026, 3, 9)],
      );
    },
  );

  test(
    'chapters: bookmark, download only the chosen ones and delete the download',
    () async {
      await db.setBookmarked(id, [2, 4], true);
      await db.setBookmarked(id, [4], false);
      var list = await db.chapters(id);
      expect(
        [
          for (final c in list)
            if (c.bookmarked) c.ord,
        ],
        [2],
      );

      // Only the chosen ones that have no text yet enter the queue.
      await db.saveContent((await db.chapter(id, 3))!.id, 'already downloaded');
      final queue = await db.chaptersToDownload(id, 0, 50, ords: {1, 3, 5});
      expect(queue.map((c) => c.ord), [1, 5]);

      expect(await db.clearContentOf(id, [3, 4]), 1);
      list = await db.chapters(id);
      expect(list.where((c) => c.downloaded), isEmpty);
    },
  );

  test('duplicate: same novel already in library via another source', () async {
    final title = (await db.novel(id))!.title;
    final other = await db.addNovel(
      NovelInfo(
        'other-slug',
        '  ${title.toUpperCase()} ',
        '',
        'https://x.example/1',
      ),
      const [ChapterRef('C1', 'https://x.example/1')],
      t0,
      source: 'test/x',
      inLibrary: false,
    );
    // The preview finds the one in the library, not the other way around.
    expect((await db.duplicateOf(other))!.id, id);
    expect(await db.duplicateOf(id), isNull);
  });

  test(
    'switching sources: same novel, new chapters, progress and place kept',
    () async {
      await db.setShelf([id], plannedShelf);
      await db.openChapter(id, 4);
      await db.saveScroll(id, 4, .5);
      await db.addHistory(id, 4, 'C4', t0);
      await db.saveContent(
        (await db.chapter(id, 2))!.id,
        'text from the old source',
      );

      List<ChapterRef> other(int n) => [
        for (var i = 1; i <= n; i++)
          ChapterRef('N$i', 'https://new.example/o/$i'),
      ];
      await db.migrateNovel(
        id,
        'test/new',
        const NovelInfo(
          'o',
          'Novel on New',
          'https://new.example/c.jpg',
          'https://new.example/o/9',
          url: 'https://new.example/o',
        ),
        other(9),
      );
      final n = (await db.novel(id))!;
      expect(
        [n.source, n.slug, n.title, n.url],
        ['test/new', 'o', 'Novel on New', 'https://new.example/o'],
      );
      expect(
        [n.shelf, n.pointerOrd, n.pointerOffset, n.total],
        [plannedShelf, 4, .5, 9],
      );
      expect(n.downloaded, 0); // the text belonged to the old source
      expect((await db.chapter(id, 4))!.url, 'https://new.example/o/4');
      expect((await db.history()).single.novelId, id);

      // New source with fewer chapters: reading position falls back to last.
      await db.migrateNovel(
        id,
        'test/short',
        const NovelInfo('c', 'Short', '', 'https://short.example/2'),
        [
          const ChapterRef('A', 'https://short.example/1'),
          const ChapterRef('B', 'https://short.example/2'),
        ],
      );
      expect((await db.novel(id))!.pointerOrd, 2);

      // Target is already another library novel: rejects and touches nothing.
      final taken = await db.addNovel(
        const NovelInfo('taken', 'Taken', '', 'https://x.example/1'),
        const [ChapterRef('C1', 'https://x.example/1')],
        t0,
        source: 'test/x',
      );
      await expectLater(
        db.migrateNovel(
          id,
          'test/x',
          const NovelInfo('taken', 'Taken', '', 'https://x.example/1'),
          const [ChapterRef('C1', 'https://x.example/1')],
        ),
        throwsStateError,
      );
      expect((await db.novel(id))!.source, 'test/short');
      expect(await db.novel(taken), isNotNull);
    },
  );

  test(
    'text in compressed files: writes, reads, measures and deletes with the novel',
    () async {
      final long = List.filled(
        400,
        'The tide had gone out before dawn.',
      ).join('\n\n');
      final c = (await db.chapter(id, 1))!;
      await db.saveContent(c.id, long);
      await db.saveTranslation(c.id, 'translation');
      final file = File('${db.files.path}/$id/${c.id}.gz');
      expect(file.existsSync(), isTrue);
      expect(
        file.lengthSync(),
        lessThan(long.length ~/ 10),
      ); // actually compressed
      final read = (await db.chapter(id, 1))!;
      expect(
        [read.content, read.translated, read.downloaded],
        [long, 'translation', true],
      );
      // The size the app shows is the on-disk one.
      expect(
        (await db.downloadSizes())[id],
        file.lengthSync() +
            File('${db.files.path}/$id/${c.id}.pt.gz').lengthSync(),
      );

      // File gone outside the app: chapter is "not downloaded" again, no error.
      file.deleteSync();
      final gone = (await db.chapter(id, 1))!;
      expect([gone.content, gone.downloaded], [null, false]);

      await db.saveContent(c.id, long);
      await db.deleteNovel(id);
      expect(Directory('${db.files.path}/$id').existsSync(), isFalse);
    },
  );
}
