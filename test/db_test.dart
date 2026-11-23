import 'package:crypto/crypto.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shoko/db.dart';
import 'package:shoko/models.dart';
import 'package:shoko/translator.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

String ch(int n) => 'https://freewebnovel.com/novel/x/chapter-$n';
List<ChapterRef> refs(int from, int to) => [
  for (var n = from; n <= to; n++) ChapterRef('C$n', ch(n)),
];

/// Bytes que um texto ocupa em disco, comprimido como o app grava.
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

  test('abrir não marca como lido; chegar ao fim marca', () async {
    await db.openChapter(id, 5); // abriu o último e saiu no meio
    var n = (await db.novels()).single;
    expect(n.unread, 1);
    expect(n.isRead(4), isTrue);
    expect(n.isRead(5), isFalse);
    expect(n.stoppedAt, ''); // abriu e ainda não rolou
    await db.saveScroll(id, 5, .38);
    expect((await db.novels()).single.stoppedAt, '38%');
    await db.finishChapter(id, 4); // fim de outro capítulo não conta
    expect((await db.novels()).single.unread, 1);
    await db.finishChapter(id, 5);
    n = (await db.novels()).single;
    expect(n.unread, 0);
    expect(n.isRead(5), isTrue);
    expect(n.stoppedAt, 'Lido');
  });

  test('trocar de tradutor apaga as traduções guardadas', () async {
    final c = (await db.chapters(id)).first;
    await db.saveContent(c.id, 'text');
    await db.saveTranslation(c.id, 'tradução do aparelho');
    await db.setSetting(translatorKey, 'device');
    expect(
      await syncTranslationCache(db),
      0,
    ); // primeira vez no aparelho: mantém
    await db.setSetting(translatorKey, 'ai');
    await db.setSetting(aiModelKey, 'modelo-a');
    expect(await syncTranslationCache(db), 1); // mudou para IA: traduz de novo
    expect((await db.chapter(id, c.ord))!.translated, isNull);
    expect((await db.chapter(id, c.ord))!.content, 'text');
    expect(await syncTranslationCache(db), 0); // nada mudou
  });

  test('dados da obra e data de chegada dos capítulos novos', () async {
    var n = (await db.novels()).single;
    expect(n.author, '');
    await db.saveMeta(
      id,
      NovelInfo(
        'x',
        'X',
        '',
        ch(5),
        author: 'Autora',
        status: 'OnGoing',
        synopsis: 'Resumo.',
      ),
    );
    n = (await db.novels()).single;
    expect([n.author, n.status, n.synopsis], ['Autora', 'OnGoing', 'Resumo.']);
    await db.appendChapters(id, refs(6, 7), ch(7), t1);
    final chapters = await db.chapters(id);
    // Os do cadastro não têm data; os que chegaram na checagem têm.
    expect(chapters.where((c) => c.addedAt != null).map((c) => c.ord).toSet(), {
      6,
      7,
    });
    expect(chapters.firstWhere((c) => c.ord == 7).addedAt, t1);
  });

  test('fontes: instalar, ordenar, desligar e remover', () async {
    const row = SourceRow(
      id: 'fulano/site-x',
      name: 'Site X',
      lang: 'pt-BR',
      origins: ['https://site-x.example'],
      version: 1,
      sha256: 'abc',
      repoUrl: 'https://repo.example/shoko.json',
    );
    await db.saveSource(row, 'registerSource({})');
    var all = await db.sources();
    expect(all.map((s) => s.id), ['freewebnovel', 'fulano/site-x']);
    expect(all.last.builtin, isFalse);
    expect(all.last.origins, ['https://site-x.example']);
    expect(await db.sourceScript('fulano/site-x'), 'registerSource({})');
    expect(await db.sourceScript('freewebnovel'), isNull);

    await db.reorderSources(['fulano/site-x', 'freewebnovel']);
    await db.setSourceEnabled('freewebnovel', false);
    all = await db.sources();
    expect(all.map((s) => s.id), ['fulano/site-x', 'freewebnovel']);
    expect(all.last.enabled, isFalse);

    // Atualizar a fonte troca script e versão, mas não a posição nem a chave.
    await db.setSourceEnabled('fulano/site-x', false);
    await db.saveSource(
      const SourceRow(
        id: 'fulano/site-x',
        name: 'Site X',
        lang: 'pt-BR',
        origins: ['https://site-x.example'],
        version: 2,
      ),
      'novo',
    );
    all = await db.sources();
    expect(
      [all.first.id, all.first.version, all.first.enabled],
      ['fulano/site-x', 2, false],
    );
    expect(await db.sourceScript('fulano/site-x'), 'novo');

    expect(await db.deleteSource('freewebnovel'), isFalse); // a de fábrica fica
    expect(await db.deleteSource('fulano/site-x'), isTrue);
    expect((await db.sources()).single.id, 'freewebnovel');
  });

  test('backup leva a fonte de cada obra e as fontes instaladas', () async {
    await db.saveSource(
      SourceRow(
        id: 'fulano/site-x',
        name: 'Site X',
        lang: 'en',
        origins: const ['https://site-x.example'],
        version: 3,
        // O sha de verdade: na restauração ele é conferido de novo.
        sha256: sha256.convert(utf8.encode('registerSource({})')).toString(),
        repoUrl: 'https://repo.example/shoko.json',
      ),
      'registerSource({})',
    );
    await db.addNovel(
      const NovelInfo(
        'x',
        'Homônima do Site X',
        '',
        'https://site-x.example/c1',
      ),
      const [ChapterRef('C1', 'https://site-x.example/c1')],
      t0,
      source: 'fulano/site-x',
    );
    final data = await db.exportData();
    expect(data['version'], 3);

    final other = await Db.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
    addTearDown(other.close);
    expect(await other.importData(data, t1), 2);
    final novels = await other.novels();
    // Mesmo slug "x", uma em cada fonte: as duas entram.
    expect(novels.map((n) => n.source).toSet(), {
      'freewebnovel',
      'fulano/site-x',
    });
    expect((await other.sources()).map((s) => s.id), [
      'freewebnovel',
      'fulano/site-x',
    ]);
    expect(await other.sourceScript('fulano/site-x'), 'registerSource({})');
    expect(await other.importData(data, t1), 0); // repetir não duplica

    // Backup antigo (versão 2), sem fonte: tudo entra como freewebnovel.
    final old = {
      'app': 'shoko',
      'version': 2,
      'novels': [
        {
          'slug': 'antiga',
          'title': 'Antiga',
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
      (await other.novels()).firstWhere((n) => n.slug == 'antiga').source,
      'freewebnovel',
    );
  });

  test('categorias, registros, redefinir e apagar tudo', () async {
    await db.setShelf([id], 'Isekai');
    expect(await db.shelfCounts(), {'Isekai': 1});
    await db.moveShelf(
      'Isekai',
      'Lendo',
    ); // apagar a categoria devolve para Lendo
    expect((await db.novels()).single.shelf, 'Lendo');

    await db.addLog('ERRO', 'Download', 'falhou');
    await db.addLog('AVISO', 'Tradução', 'modelo velho');
    expect((await db.logs()).map((l) => l.level), ['AVISO', 'ERRO']);
    expect((await db.logs(level: 'ERRO')).single.message, 'falhou');
    expect(await db.errorsSince(DateTime.fromMillisecondsSinceEpoch(0)), 1);
    await db.clearLogs();
    expect(await db.logs(), isEmpty);

    await db.setSetting('app_theme', 'light');
    await db.setSetting('shelves', '["Isekai"]');
    await db.resetSettings();
    expect(await db.getSetting('app_theme'), isNull);
    expect(await db.getSetting('shelves'), '["Isekai"]'); // categorias ficam

    await db.wipe();
    expect(await db.novels(), isEmpty);
    expect(await db.getSetting('shelves'), isNull);
  });

  test('addNovel: tudo não lido, checado agora', () async {
    final n = (await db.novels()).single;
    expect(n.unread, 5);
    expect(n.pointerOrd, 0);
    expect(n.checkedAt, t0);
    expect(n.latestUrl, ch(5));
    expect(await db.lastChapterUrl(id), ch(5));
  });

  test('addNovel repetido não duplica', () async {
    expect(await db.addNovel(info, refs(1, 5), t1), id);
    expect((await db.chapters(id)).length, 5);
    expect((await db.novels()).single.checkedAt, t0);
  });

  test('ponteiro só avança sozinho', () async {
    await db.openChapter(id, 3);
    // Aberto mas não terminado: o 3 ainda conta como não lido.
    expect((await db.novel(id))!.unread, 3);
    await db.openChapter(id, 1);
    expect((await db.novel(id))!.pointerOrd, 3);
  });

  test('saveScroll só grava no capítulo do ponteiro', () async {
    await db.openChapter(id, 3);
    await db.saveScroll(id, 3, 120.0);
    await db.saveScroll(id, 1, 50.0);
    expect((await db.novel(id))!.pointerOffset, 120.0);
  });

  test('setPointer volta de propósito', () async {
    await db.openChapter(id, 3);
    await db.saveScroll(id, 3, 120.0);
    await db.setPointer(id, 1);
    final n = (await db.novel(id))!;
    expect(n.pointerOrd, 1);
    expect(n.pointerOffset, 0);
    expect(n.unread, 5); // voltou ao 1 sem terminar: os cinco estão por ler
  });

  test('appendChapters é idempotente', () async {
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

  test('conteúdo guardado sobrevive e a listagem não o carrega', () async {
    final c = (await db.chapter(id, 2))!;
    await db.saveContent(c.id, 'texto');
    await db.appendChapters(id, refs(6, 6), ch(6), t1);
    expect((await db.chapter(id, 2))!.content, 'texto');
    final list = await db.chapters(id);
    expect(list.map((e) => e.ord), [6, 5, 4, 3, 2, 1]);
    expect(list.every((e) => e.content == null), isTrue);
  });

  test('deleteNovel remove novel e capítulos', () async {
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
    'fechar uma conexão não derruba outra no mesmo arquivo (tela x tarefa diária)',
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

  test('capa guardada volta na listagem', () async {
    expect((await db.novel(id))!.cover, isNull);
    await db.saveCover(id, Uint8List.fromList([1, 2, 3]));
    expect((await db.novels()).single.cover, [1, 2, 3]);
  });

  test('appendChapters em novel removida não cria órfãos', () async {
    await db.deleteNovel(id);
    expect(await db.appendChapters(id, refs(6, 7), ch(7), t1), 0);
    expect(await db.chapter(id, 6), isNull);
  });

  test('banco da versão 1 é migrado sem perder dados', () async {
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
            'title': 'Velha',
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
    expect(n.title, 'Velha');
    expect(n.pointerOrd, 3);
    expect(n.cover, isNull);
    expect(n.notify, isTrue);
    expect(n.shelf, 'Lendo');
    await migrated.appendChapters(n.id, refs(1, 1), ch(1), t1);
    final first = (await migrated.chapter(n.id, 1))!.id;
    await migrated.saveContent(first, 'en');
    await migrated.saveTranslation(first, 'pt');
    expect((await migrated.chapter(n.id, 1))!.translated, 'pt');
    await migrated.saveCover(n.id, Uint8List.fromList([9]));
    expect((await migrated.novel(n.id))!.cover, [9]);
    await migrated.close();
  });

  test(
    'chaptersToDownload: só sem texto, depois do ponteiro, em ordem e com limite',
    () async {
      await db.saveContent((await db.chapter(id, 3))!.id, 'texto');
      await db.openChapter(id, 1);
      final list = await db.chaptersToDownload(id, 1, 2);
      expect(list.map((c) => c.ord), [2, 4]);
    },
  );

  group('backup', () {
    Future<Db> fresh() =>
        Db.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi);

    test(
      'exporta e restaura biblioteca, progresso e configurações num banco vazio',
      () async {
        await db.openChapter(id, 3);
        await db.saveScroll(id, 3, 120.0);
        await db.setSetting('font_size', '20');
        final data = await db.exportData();
        await db.close();
        db = await fresh();
        expect(await db.importData(data, t1), 1);
        final n = (await db.novels()).single;
        expect(
          (n.slug, n.title, n.pointerOrd, n.pointerOffset, n.unread),
          ('x', 'X Novel', 3, 120.0, 2),
        );
        expect((await db.chapter(n.id, 5))!.url, ch(5));
        expect(await db.getSetting('font_size'), '20');
      },
    );

    test('importar sobre novel existente só avança o progresso', () async {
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
      'arquivo que não é backup do Shoko é recusado sem alterar nada',
      () async {
        for (final bad in <Object?>[
          {'app': 'outro', 'novels': []},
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
    'tradução guardada fica ao lado do original e fora da listagem',
    () async {
      final c = (await db.chapter(id, 2))!;
      expect(c.translated, isNull);
      await db.saveContent(c.id, 'original');
      await db.saveTranslation(c.id, 'traduzido');
      final again = (await db.chapter(id, 2))!;
      expect((again.content, again.translated), ('original', 'traduzido'));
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

  test('tamanho baixado por obra e apagar o que já foi lido', () async {
    for (final ord in [1, 2, 4]) {
      await db.saveContent((await db.chapter(id, ord))!.id, 'x' * 10);
    }
    await db.saveTranslation((await db.chapter(id, 2))!.id, 'y' * 5);
    // O tamanho é o do disco: três originais e uma tradução, comprimidos.
    expect(await db.downloadSizes(), {id: 3 * gz('x' * 10) + gz('y' * 5)});
    await db.openChapter(id, 3);
    // Por padrão ficam os 3 últimos lidos: com o ponto no 3, nada sai.
    expect(await db.clearReadContent(id), 0);
    expect(
      await db.clearReadContent(id, keep: 0),
      2,
    ); // capítulos 1 e 2; o 4 ainda não foi lido
    expect((await db.chapter(id, 2))!.content, isNull);
    expect((await db.chapter(id, 2))!.translated, isNull);
    expect((await db.chapter(id, 4))!.content, isNotNull);
    expect(await db.downloadSizes(), {id: gz('x' * 10)});
  });

  test('sino por obra: ligado por padrão e guardado', () async {
    expect((await db.novel(id))!.notify, isTrue);
    await db.setNotify(id, false);
    expect((await db.novels()).single.notify, isFalse);
  });

  test('backup com capítulos baixados e sem progresso', () async {
    await db.openChapter(id, 3);
    await db.saveContent((await db.chapter(id, 2))!.id, 'texto');
    await db.saveTranslation((await db.chapter(id, 2))!.id, 'tradução');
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
    expect((c.content, c.translated), ('texto', 'tradução'));
    expect((await db.chapter(n.id, 1))!.content, isNull);
  });

  test('apagar lidos de todas as obras e quanto isso libera', () async {
    for (final ord in [1, 2, 4]) {
      await db.saveContent((await db.chapter(id, ord))!.id, 'x' * 10);
    }
    await db.openChapter(id, 3);
    expect(await db.readDownloadSize(), 2 * gz('x' * 10));
    expect(await db.clearAllReadContent(), 2);
    expect(await db.readDownloadSize(), 0);
    expect((await db.chapter(id, 4))!.content, isNotNull);
  });

  test(
    'central de notificações: registra, conta não lidas e marca como lido',
    () async {
      final old = t0.subtract(const Duration(days: 120));
      await db.addEvent(id, 'chapters', 'X Novel', '2 capítulos novos', old);
      await db.addEvent(id, 'chapters', 'X Novel', '1 capítulo novo', t0);
      await db.addEvent(id, 'download', 'X Novel', '3 capítulos baixados', t1);
      // Registrar um evento novo descarta os de mais de 90 dias.
      final all = await db.events();
      expect(all.map((e) => e.body), [
        '3 capítulos baixados',
        '1 capítulo novo',
      ]);
      expect(await db.unreadEvents(), 2);
      await db.markEventRead(all.first.id);
      expect(await db.unreadEvents(), 1);
      await db.markAllEventsRead();
      expect(await db.unreadEvents(), 0);
      expect((await db.events()).every((e) => e.read), isTrue);
    },
  );

  test('obra sabe se o capítulo atual está baixado', () async {
    await db.openChapter(id, 2);
    expect((await db.novel(id))!.currentDownloaded, isFalse);
    await db.saveContent((await db.chapter(id, 2))!.id, 'texto');
    expect((await db.novel(id))!.currentDownloaded, isTrue);
  });

  test('estantes: padrão Lendo, mover e marcar como lido em lote', () async {
    final other = await db.addNovel(
      NovelInfo('y', 'Y', '', ch(2)),
      refs(1, 2),
      t0,
    );
    expect((await db.novel(id))!.shelf, 'Lendo');
    await db.setShelf([id, other], 'Concluídos');
    expect((await db.novels()).map((n) => n.shelf).toSet(), {'Concluídos'});
    await db.markNovelsRead([id]);
    expect((await db.novel(id))!.unread, 0);
    expect((await db.novel(other))!.unread, 2);
    await db.deleteNovels([id, other]);
    expect(await db.novels(), isEmpty);
    expect(await db.chapter(other, 1), isNull);
  });

  test(
    'histórico: reler o mesmo capítulo não duplica; apagar um e limpar tudo',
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

  test('remover a obra leva junto o histórico e os avisos dela', () async {
    await db.addHistory(id, 1, 'C1', t0);
    await db.addEvent(id, 'chapters', 'X Novel', '1 capítulo novo', t0);
    await db.deleteNovel(id);
    expect(await db.history(), isEmpty);
    expect(await db.events(), isEmpty);
  });

  test(
    'endereço da obra: guardado ao adicionar, ao atualizar e no backup',
    () async {
      final id = await db.addNovel(
        const NovelInfo(
          'k',
          'Obra',
          '',
          'https://x.example/c1',
          url: 'https://x.example/obra',
        ),
        const [ChapterRef('C1', 'https://x.example/c1')],
        DateTime(2026),
        source: 'teste/x',
      );
      expect((await db.novel(id))!.url, 'https://x.example/obra');
      await db.saveMeta(
        id,
        const NovelInfo(
          'k',
          'Obra',
          '',
          'https://x.example/c1',
          url: 'https://x.example/nova',
        ),
      );
      expect((await db.novel(id))!.url, 'https://x.example/nova');

      final backup = await db.exportData();
      await db.deleteNovel(id);
      await db.importData(backup, DateTime(2026));
      expect(
        (await db.novels()).singleWhere((n) => n.source == 'teste/x').url,
        'https://x.example/nova',
      );
    },
  );

  test(
    'backup: só entra fonte com HTTPS e script que confere com o sha256',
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
          source('boa/fonte'),
          source('ruim/nao-e-lista', origins: 'x'),
          source('ruim/lista-errada', origins: '[1]'),
          source('ruim/sem-https', origins: '["http://ok.example"]'),
          source('ruim/sem-origem', origins: '[]'),
          source('ruim/sha', hash: 'a' * 64),
          source(''),
        ],
      }, DateTime(2026));
      expect(added, 0);
      // Ler as fontes continua funcionando, e só a boa entrou.
      expect((await db.sources()).map((s) => s.id), [
        'freewebnovel',
        'boa/fonte',
      ]);
    },
  );

  test('prévia: abrir uma obra da busca não a põe na biblioteca', () async {
    final previewId = await db.addNovel(
      const NovelInfo('previa', 'Prévia', '', 'https://x.example/p/2'),
      const [
        ChapterRef('C1', 'https://x.example/p/1'),
        ChapterRef('C2', 'https://x.example/p/2'),
      ],
      t0,
      source: 'teste/x',
      inLibrary: false,
    );
    // Dá para abrir e ler, mas não aparece em nenhuma listagem da biblioteca.
    expect((await db.novel(previewId))!.inLibrary, isFalse);
    expect((await db.chapters(previewId)).length, 2);
    expect((await db.novels()).map((n) => n.id), [id]);
    expect((await db.shelfCounts()).values.fold<int>(0, (a, b) => a + b), 1);
    expect(await db.novelsOfSource('teste/x'), 0);
    expect((await db.exportData())['novels'], hasLength(1));

    // Ler na prévia guarda progresso; ao adicionar, ele continua lá.
    await db.openChapter(previewId, 2);
    await db.addToLibrary(previewId);
    final added = (await db.novels()).firstWhere((n) => n.id == previewId);
    expect([added.inLibrary, added.pointerOrd], [true, 2]);

    // Prévia abandonada some com capítulos e histórico; a biblioteca fica.
    final other = await db.addNovel(
      const NovelInfo('outra', 'Outra', '', 'https://x.example/o/1'),
      const [ChapterRef('C1', 'https://x.example/o/1')],
      t0,
      source: 'teste/x',
      inLibrary: false,
    );
    await db.addHistory(other, 1, 'C1', t0);
    expect(await db.purgePreviews(), 1);
    expect(await db.novel(other), isNull);
    expect(await db.chapters(other), isEmpty);
    expect((await db.novels()).length, 2);
  });

  test(
    'data de lançamento: vem da lista ou de quando o capítulo é baixado',
    () async {
      final day = DateTime(2026, 3, 4);
      final novel = await db.addNovel(
        const NovelInfo('datas', 'Datas', '', 'https://x.example/d/2'),
        [
          ChapterRef('C1', 'https://x.example/d/1', date: day),
          const ChapterRef('C2', 'https://x.example/d/2'),
        ],
        t0,
        source: 'teste/x',
      );
      var list = await db.chapters(novel); // mais novo primeiro
      expect([list[1].publishedAt, list[0].publishedAt], [day, null]);

      await db.saveContent(
        list[0].id,
        'texto',
        published: DateTime(2026, 3, 9),
      );
      await db.saveContent(
        list[1].id,
        'texto',
      ); // sem data: não apaga a que havia
      list = await db.chapters(novel);
      expect(
        [list[1].publishedAt, list[0].publishedAt],
        [day, DateTime(2026, 3, 9)],
      );
    },
  );

  test(
    'capítulos: favoritar, baixar só os escolhidos e apagar o download',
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

      // Só os escolhidos que ainda não têm texto entram na fila.
      await db.saveContent((await db.chapter(id, 3))!.id, 'já baixado');
      final queue = await db.chaptersToDownload(id, 0, 50, ords: {1, 3, 5});
      expect(queue.map((c) => c.ord), [1, 5]);

      expect(await db.clearContentOf(id, [3, 4]), 1);
      list = await db.chapters(id);
      expect(list.where((c) => c.downloaded), isEmpty);
    },
  );

  test('duplicada: mesma obra já na biblioteca por outra fonte', () async {
    final title = (await db.novel(id))!.title;
    final other = await db.addNovel(
      NovelInfo(
        'outro-slug',
        '  ${title.toUpperCase()} ',
        '',
        'https://x.example/1',
      ),
      const [ChapterRef('C1', 'https://x.example/1')],
      t0,
      source: 'teste/x',
      inLibrary: false,
    );
    // A prévia acha a que já está na biblioteca; a da biblioteca não acha a prévia.
    expect((await db.duplicateOf(other))!.id, id);
    expect(await db.duplicateOf(id), isNull);
  });

  test(
    'trocar de fonte: mesma obra, capítulos novos, progresso e lugar mantidos',
    () async {
      await db.setShelf([id], 'Planejo');
      await db.openChapter(id, 4);
      await db.saveScroll(id, 4, .5);
      await db.addHistory(id, 4, 'C4', t0);
      await db.saveContent(
        (await db.chapter(id, 2))!.id,
        'texto da fonte antiga',
      );

      List<ChapterRef> other(int n) => [
        for (var i = 1; i <= n; i++)
          ChapterRef('N$i', 'https://nova.example/o/$i'),
      ];
      await db.migrateNovel(
        id,
        'teste/nova',
        const NovelInfo(
          'o',
          'Obra na Nova',
          'https://nova.example/c.jpg',
          'https://nova.example/o/9',
          url: 'https://nova.example/o',
        ),
        other(9),
      );
      final n = (await db.novel(id))!;
      expect(
        [n.source, n.slug, n.title, n.url],
        ['teste/nova', 'o', 'Obra na Nova', 'https://nova.example/o'],
      );
      expect(
        [n.shelf, n.pointerOrd, n.pointerOffset, n.total],
        ['Planejo', 4, .5, 9],
      );
      expect(n.downloaded, 0); // o texto era da fonte antiga
      expect((await db.chapter(id, 4))!.url, 'https://nova.example/o/4');
      expect((await db.history()).single.novelId, id);

      // Fonte nova com menos capítulos: o ponto de leitura recua para o último.
      await db.migrateNovel(
        id,
        'teste/curta',
        const NovelInfo('c', 'Curta', '', 'https://curta.example/2'),
        [
          const ChapterRef('A', 'https://curta.example/1'),
          const ChapterRef('B', 'https://curta.example/2'),
        ],
      );
      expect((await db.novel(id))!.pointerOrd, 2);

      // Destino que já é outra obra da biblioteca: recusa e não mexe em nada.
      final taken = await db.addNovel(
        const NovelInfo('ocupada', 'Ocupada', '', 'https://x.example/1'),
        const [ChapterRef('C1', 'https://x.example/1')],
        t0,
        source: 'teste/x',
      );
      await expectLater(
        db.migrateNovel(
          id,
          'teste/x',
          const NovelInfo('ocupada', 'Ocupada', '', 'https://x.example/1'),
          const [ChapterRef('C1', 'https://x.example/1')],
        ),
        throwsStateError,
      );
      expect((await db.novel(id))!.source, 'teste/curta');
      expect(await db.novel(taken), isNotNull);
    },
  );

  test(
    'texto em arquivos comprimidos: grava, lê, mede e apaga junto com a obra',
    () async {
      final long = List.filled(
        400,
        'A maré tinha recuado antes do amanhecer.',
      ).join('\n\n');
      final c = (await db.chapter(id, 1))!;
      await db.saveContent(c.id, long);
      await db.saveTranslation(c.id, 'tradução');
      final file = File('${db.files.path}/$id/${c.id}.gz');
      expect(file.existsSync(), isTrue);
      expect(
        file.lengthSync(),
        lessThan(long.length ~/ 10),
      ); // comprimido de verdade
      final read = (await db.chapter(id, 1))!;
      expect(
        [read.content, read.translated, read.downloaded],
        [long, 'tradução', true],
      );
      // O tamanho que o app mostra é o do disco.
      expect(
        (await db.downloadSizes())[id],
        file.lengthSync() +
            File('${db.files.path}/$id/${c.id}.pt.gz').lengthSync(),
      );

      // Arquivo sumiu por fora do app: o capítulo volta a "não baixado", sem erro.
      file.deleteSync();
      final gone = (await db.chapter(id, 1))!;
      expect([gone.content, gone.downloaded], [null, false]);

      await db.saveContent(c.id, long);
      await db.deleteNovel(id);
      expect(Directory('${db.files.path}/$id').existsSync(), isFalse);
    },
  );
}
