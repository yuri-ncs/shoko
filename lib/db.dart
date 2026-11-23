import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'models.dart';
import 'source_repo.dart' show installedSourceOk;

class NovelRow {
  final int id;
  final String slug, title, coverUrl, latestUrl;
  final int pointerOrd;
  final double pointerOffset;
  final DateTime? checkedAt;
  final int unread;

  /// Total de capítulos e quantos já têm o texto guardado.
  final int total, downloaded;

  /// Imagem da capa, baixada uma vez; null enquanto não foi.
  final Uint8List? cover;

  /// Avisar de capítulos novos desta obra (o sino da tela de notificações).
  final bool notify;

  /// O sino da obra: 0 silenciada, 1 padrão, 2 prioridade (som e destaque).
  final int notifyLevel;

  /// O capítulo do ponto de leitura já tem o texto guardado (dá para continuar sem rede).
  final bool currentDownloaded;

  /// Estante (categoria) em que a obra está: Lendo, Planejo, Concluídos ou uma própria.
  final String shelf;

  /// Id da fonte de onde a obra vem.
  final String source;

  /// Autor, situação ("OnGoing", "Completed") e sinopse, como o site traz.
  final String author, status, synopsis;

  /// Endereço da obra no site; vazio se a fonte não informa.
  final String url;

  /// False = prévia: aberta pela busca, ainda não adicionada. Não aparece em
  /// nenhuma listagem e some quando a página dela é fechada.
  final bool inLibrary;

  /// O capítulo do ponteiro foi lido até o fim. Aberto e largado no meio não
  /// conta como lido: continua nos "não lidos".
  final bool pointerDone;

  /// Onde você parou no capítulo do ponteiro: "38%", "Lido" ou vazio se ainda
  /// não começou (ou se a posição guardada é antiga, em pixels).
  String get stoppedAt => pointerOrd == 0
      ? ''
      : pointerDone
      ? 'Lido'
      : pointerOffset > 0 && pointerOffset <= 1
      ? '${(pointerOffset * 100).round()}%'
      : '';

  /// O capítulo [ord] já foi lido até o fim?
  bool isRead(int ord) =>
      ord < pointerOrd || (ord == pointerOrd && pointerDone);

  NovelRow.fromMap(Map<String, Object?> m)
    : id = m['id'] as int,
      slug = m['slug'] as String,
      title = m['title'] as String,
      coverUrl = m['cover_url'] as String,
      latestUrl = m['latest_url'] as String,
      pointerOrd = m['pointer_ord'] as int,
      pointerOffset = (m['pointer_offset'] as num).toDouble(),
      checkedAt = m['checked_at'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(m['checked_at'] as int),
      unread = m['unread'] as int,
      total = m['total'] as int,
      downloaded = m['downloaded'] as int,
      cover = m['cover'] as Uint8List?,
      notify = m['notify'] != 0,
      notifyLevel = (m['notify'] as int?) ?? 1,
      currentDownloaded = m['current_downloaded'] == 1,
      shelf = (m['shelf'] as String?) ?? 'Lendo',
      pointerDone = m['pointer_done'] != 0,
      author = (m['author'] as String?) ?? '',
      status = (m['status'] as String?) ?? '',
      synopsis = (m['synopsis'] as String?) ?? '',
      url = (m['url'] as String?) ?? '',
      inLibrary = m['in_library'] != 0,
      source = (m['source'] as String?) ?? 'freewebnovel';
}

class ChapterRow {
  final int id, novelId, ord;
  final String title, url;
  final String? content;

  /// Tradução do texto, quando já foi feita.
  final String? translated;

  /// O texto já está guardado (vale também na listagem, que não traz o texto).
  final bool downloaded;

  /// Quando o app viu o capítulo chegar numa checagem; null nos que já
  /// existiam ao adicionar a obra (o site não informa datas).
  final DateTime? addedAt;

  /// Quando o capítulo saiu, segundo a fonte. No freewebnovel só se sabe
  /// depois de abrir ou baixar o capítulo (a lista do site não traz datas).
  final DateTime? publishedAt;

  /// Favoritado pelo dono, para achar depois.
  final bool bookmarked;

  ChapterRow.fromMap(Map<String, Object?> m)
    : id = m['id'] as int,
      novelId = m['novel_id'] as int,
      ord = m['ord'] as int,
      title = m['title'] as String,
      url = m['url'] as String,
      content = m['content'] as String?,
      translated = m['translated'] as String?,
      downloaded = m['downloaded'] == 1 || m['content'] != null,
      // (content vem do arquivo: quem lê é Db.chapter)
      addedAt = m['added_at'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(m['added_at'] as int),
      publishedAt = m['published_at'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(m['published_at'] as int),
      bookmarked = m['bookmarked'] == 1;
}

/// Um item da central de notificações.
class EventRow {
  final int id;
  final int? novelId;
  final String kind, title, body; // kind: 'chapters' | 'download'
  final DateTime createdAt;
  final bool read;

  EventRow.fromMap(Map<String, Object?> m)
    : id = m['id'] as int,
      novelId = m['novel_id'] as int?,
      kind = m['kind'] as String,
      title = m['title'] as String,
      body = m['body'] as String,
      createdAt = DateTime.fromMillisecondsSinceEpoch(m['created_at'] as int),
      read = m['read'] == 1;
}

// O índice atende a listagem por data e a limpeza dos antigos.
const _eventsTable = '''
CREATE TABLE events(id INTEGER PRIMARY KEY, novel_id INTEGER, kind TEXT NOT NULL,
  title TEXT NOT NULL, body TEXT NOT NULL, created_at INTEGER NOT NULL,
  read INTEGER NOT NULL DEFAULT 0)''';

/// Uma leitura registrada no histórico.
/// Um registro de erro ou aviso (tela 50).
class LogRow {
  final DateTime at;
  final String level, source, message;
  const LogRow(this.at, this.level, this.source, this.message);
}

const _logsTable = '''
CREATE TABLE logs(id INTEGER PRIMARY KEY, at INTEGER NOT NULL, level TEXT NOT NULL,
  source TEXT NOT NULL, message TEXT NOT NULL)''';
const _logsIndex = 'CREATE INDEX logs_at ON logs(at)';

/// Fontes instaladas. `script` é NULL na de fábrica; `position` é a prioridade.
const _sourcesTable = '''
CREATE TABLE sources(id TEXT PRIMARY KEY, name TEXT NOT NULL, lang TEXT NOT NULL,
  origins TEXT NOT NULL, version INTEGER NOT NULL, script TEXT, sha256 TEXT,
  repo_url TEXT, enabled INTEGER NOT NULL DEFAULT 1, position INTEGER NOT NULL DEFAULT 0)''';

/// Versão 11: o endereço da obra no site (para "Copiar link"), que as fontes
/// de script informam e não dá para montar pelo slug.
const _v11 = "ALTER TABLE novels ADD COLUMN url TEXT NOT NULL DEFAULT ''";

/// Versão 12: obra aberta pela busca sem estar na biblioteca (prévia). Tudo o
/// que já existia é da biblioteca.
const _v12 =
    'ALTER TABLE novels ADD COLUMN in_library INTEGER NOT NULL DEFAULT 1';

/// Versão 13: data de lançamento do capítulo, quando a fonte informa.
const _v13 = 'ALTER TABLE chapters ADD COLUMN published_at INTEGER';

/// Versão 14: capítulo favoritado pelo dono.
const _v14 =
    'ALTER TABLE chapters ADD COLUMN bookmarked INTEGER NOT NULL DEFAULT 0';

/// Versão 15: o texto dos capítulos sai do banco e vai para arquivos
/// comprimidos. `size` e `tsize` são os bytes em disco do original e da
/// tradução; `size` NULL = capítulo não baixado. As colunas antigas `content`
/// e `translated` ficam, vazias, só para a mudança ser feita aos poucos.
Future<void> _v15(DatabaseExecutor db) async {
  await db.execute('ALTER TABLE chapters ADD COLUMN size INTEGER');
  await db.execute('ALTER TABLE chapters ADD COLUMN tsize INTEGER');
}

const _novelColumns =
    'id, slug, title, cover_url, latest_url, pointer_ord, pointer_offset, '
    'checked_at, cover, notify, shelf, pointer_done, author, status, synopsis';

/// Versão 10: fontes. Cada obra passa a dizer de que fonte veio, e a
/// unicidade muda de `slug` para `(source, slug)`. No SQLite isso exige
/// recriar a tabela; os ids não mudam, então capítulos, histórico e avisos
/// continuam apontando para a obra certa.
Future<void> _v10(DatabaseExecutor db) async {
  await db.execute(_sourcesTable);
  await db.insert('sources', {
    'id': 'freewebnovel',
    'name': 'freewebnovel.com',
    'lang': 'en',
    'origins': '["https://freewebnovel.com"]',
    'version': 1,
  });
  // `source` vem primeiro na UNIQUE: é o índice que atende WHERE source = ?.
  await db.execute('''
CREATE TABLE novels_new(id INTEGER PRIMARY KEY,
  source TEXT NOT NULL DEFAULT 'freewebnovel', slug TEXT NOT NULL, title TEXT NOT NULL,
  cover_url TEXT NOT NULL, latest_url TEXT NOT NULL, pointer_ord INTEGER NOT NULL DEFAULT 0,
  pointer_offset REAL NOT NULL DEFAULT 0, checked_at INTEGER, cover BLOB,
  notify INTEGER NOT NULL DEFAULT 1, shelf TEXT NOT NULL DEFAULT 'Lendo',
  pointer_done INTEGER NOT NULL DEFAULT 1, author TEXT NOT NULL DEFAULT '',
  status TEXT NOT NULL DEFAULT '', synopsis TEXT NOT NULL DEFAULT '',
  UNIQUE(source, slug))''');
  // Sem WHERE de propósito: copia a tabela inteira, uma única vez, na
  // atualização do app. Toda obra antiga é do freewebnovel (o DEFAULT).
  await db.execute(
    'INSERT INTO novels_new($_novelColumns) SELECT $_novelColumns FROM novels',
  );
  await db.execute('DROP TABLE novels');
  await db.execute('ALTER TABLE novels_new RENAME TO novels');
}

/// Uma fonte instalada (sem o script, que só é lido ao executar).
/// Linha com origens ilegíveis não pode impedir o app de abrir: fica sem
/// origens, e a fonte simplesmente não é montada.
List<String> _origins(Object? raw) {
  try {
    return [
      for (final o in jsonDecode(raw as String) as List)
        if (o is String) o,
    ];
  } on Object {
    return const [];
  }
}

class SourceRow {
  final String id, name, lang;
  final List<String> origins;
  final int version, position;
  final String? sha256, repoUrl;
  final bool enabled;

  /// A de fábrica (freewebnovel): não tem script nem pode ser removida.
  final bool builtin;
  const SourceRow({
    required this.id,
    required this.name,
    required this.lang,
    required this.origins,
    required this.version,
    this.sha256,
    this.repoUrl,
    this.enabled = true,
    this.position = 0,
    this.builtin = false,
  });

  SourceRow.fromMap(Map<String, Object?> m)
    : id = m['id'] as String,
      name = m['name'] as String,
      lang = m['lang'] as String,
      origins = _origins(m['origins']),
      version = m['version'] as int,
      position = m['position'] as int,
      sha256 = m['sha256'] as String?,
      repoUrl = m['repo_url'] as String?,
      enabled = m['enabled'] != 0,
      builtin = m['has_script'] == 0;
}

/// Versão 9: dados da página da obra e quando cada capítulo novo chegou.
Future<void> _v9(DatabaseExecutor db) async {
  for (final column in const ['author', 'status', 'synopsis']) {
    await db.execute(
      "ALTER TABLE novels ADD COLUMN $column TEXT NOT NULL DEFAULT ''",
    );
  }
  await db.execute('ALTER TABLE chapters ADD COLUMN added_at INTEGER');
}

class HistoryRow {
  final int id, novelId, ord;
  final String title, novelTitle, coverUrl;
  final Uint8List? cover;
  final DateTime readAt;

  /// "terminado", "38%" ou vazio: até onde este capítulo foi lido.
  final String progress;

  HistoryRow.fromMap(Map<String, Object?> m)
    : id = m['id'] as int,
      novelId = m['novel_id'] as int,
      ord = m['ord'] as int,
      title = m['title'] as String,
      novelTitle = m['novel_title'] as String,
      coverUrl = m['cover_url'] as String,
      cover = m['cover'] as Uint8List?,
      readAt = DateTime.fromMillisecondsSinceEpoch(m['read_at'] as int),
      progress = (m['progress'] as String?) ?? '';
}

// UNIQUE(novel_id, ord): reler o mesmo capítulo atualiza a linha, não duplica.
const _historyTable = '''
CREATE TABLE history(id INTEGER PRIMARY KEY, novel_id INTEGER NOT NULL, ord INTEGER NOT NULL,
  title TEXT NOT NULL, read_at INTEGER NOT NULL, UNIQUE(novel_id, ord))''';

class Db {
  final Database _db;

  /// Pasta dos capítulos baixados: `<obra>/<capítulo>.gz` (original) e
  /// `<capítulo>.pt.gz` (tradução), texto UTF-8 comprimido com gzip.
  final Directory files;
  Db._(this._db, this.files);

  File _text(int novelId, int chapterId, {bool translated = false}) =>
      File('${files.path}/$novelId/$chapterId${translated ? '.pt' : ''}.gz');

  /// Grava [text] comprimido e devolve os bytes em disco.
  static Future<int> _write(File file, String text) async {
    await file.parent.create(recursive: true);
    final bytes = gzip.encode(utf8.encode(text));
    await file.writeAsBytes(bytes, flush: true);
    return bytes.length;
  }

  /// Null se o arquivo não existe ou não dá para ler.
  static Future<String?> _read(File file) async {
    try {
      return utf8.decode(gzip.decode(await file.readAsBytes()));
    } on Object {
      return null;
    }
  }

  Future<void> _drop(Iterable<Map<String, Object?>> rows) async {
    for (final r in rows) {
      for (final translated in const [false, true]) {
        final f = _text(
          r['novel_id'] as int,
          r['id'] as int,
          translated: translated,
        );
        if (f.existsSync()) await f.delete();
      }
    }
  }

  Future<void> _dropNovel(int novelId) async {
    final dir = Directory('${files.path}/$novelId');
    if (dir.existsSync()) await dir.delete(recursive: true);
  }

  /// Quantos capítulos ainda têm texto dentro do banco (0 depois da mudança).
  Future<int> textStillInDatabase() async {
    final rows = await _db.rawQuery(
      'SELECT COUNT(*) AS n FROM chapters WHERE content IS NOT NULL',
    );
    return rows.first['n'] as int;
  }

  /// Leva para arquivos o texto que ainda está no banco (quem atualiza o
  /// app). Aos poucos e podendo ser retomado: cada capítulo só perde o texto
  /// do banco depois de o arquivo estar gravado.
  Future<void> _moveTextToFiles() async {
    const done = 'text_in_files';
    if (await getSetting(done) == '1') return;
    var moved = 0;
    while (true) {
      // Sem índice em content: varre chapters, uma vez só na vida do banco.
      final rows = await _db.query(
        'chapters',
        columns: ['id', 'novel_id', 'content', 'translated'],
        where: 'content IS NOT NULL',
        limit: 50,
      );
      if (rows.isEmpty) break;
      moved += rows.length;
      for (final r in rows) {
        final novelId = r['novel_id'] as int, id = r['id'] as int;
        final size = await _write(_text(novelId, id), r['content'] as String);
        final translated = r['translated'] as String?;
        final tsize = translated == null
            ? null
            : await _write(_text(novelId, id, translated: true), translated);
        await _db.update(
          'chapters',
          {'size': size, 'tsize': tsize, 'content': null, 'translated': null},
          where: 'id = ?',
          whereArgs: [id],
        );
      }
    }
    await setSetting(done, '1');
    // O banco só devolve o espaço ao sistema depois de compactado.
    if (moved > 0) await _db.execute('VACUUM');
  }

  /// [files] é a pasta dos capítulos; por padrão fica ao lado do banco (e
  /// numa pasta temporária quando o banco é em memória, nos testes).
  static Future<Db> open({
    String? path,
    DatabaseFactory? factory,
    Directory? files,
  }) async {
    final f = factory ?? databaseFactory;
    final where = path ?? p.join(await f.getDatabasesPath(), 'shoko.db');
    files ??= where == inMemoryDatabasePath
        ? await Directory.systemTemp.createTemp('shoko-capitulos')
        : Directory('$where.capitulos');
    final db = await f.openDatabase(
      where,
      options: OpenDatabaseOptions(
        version: 15,
        // A tela e a tarefa diária abrem o mesmo arquivo; com instância única,
        // o close() de uma fecharia a conexão da outra.
        singleInstance: false,
        onUpgrade: (db, from, _) async {
          if (from < 2) {
            await db.execute('ALTER TABLE novels ADD COLUMN cover BLOB');
          }
          if (from < 3) {
            await db.execute('ALTER TABLE chapters ADD COLUMN translated TEXT');
          }
          if (from < 4) {
            await db.execute(
              'ALTER TABLE novels ADD COLUMN notify INTEGER NOT NULL DEFAULT 1',
            );
          }
          if (from < 5) await db.execute(_eventsTable);
          if (from < 6) {
            await db.execute(
              "ALTER TABLE novels ADD COLUMN shelf TEXT NOT NULL DEFAULT 'Lendo'",
            );
            await db.execute(_historyTable);
          }
          if (from < 8) {
            // Quem já usava o app: o capítulo do ponteiro contava como lido.
            await db.execute(
              'ALTER TABLE novels ADD COLUMN pointer_done INTEGER NOT NULL DEFAULT 1',
            );
          }
          if (from < 7) {
            await db.execute(_logsTable);
            await db.execute(_logsIndex);
          }
          if (from < 9) await _v9(db);
          if (from < 10) await _v10(db);
          if (from < 11) await db.execute(_v11);
          if (from < 12) await db.execute(_v12);
          if (from < 13) await db.execute(_v13);
          if (from < 14) await db.execute(_v14);
          if (from < 15) await _v15(db);
        },
        onCreate: (db, _) async {
          await db.execute('''
CREATE TABLE novels(id INTEGER PRIMARY KEY, slug TEXT NOT NULL UNIQUE, title TEXT NOT NULL,
  cover_url TEXT NOT NULL, latest_url TEXT NOT NULL, pointer_ord INTEGER NOT NULL DEFAULT 0,
  pointer_offset REAL NOT NULL DEFAULT 0, checked_at INTEGER, cover BLOB,
  notify INTEGER NOT NULL DEFAULT 1, shelf TEXT NOT NULL DEFAULT 'Lendo',
  pointer_done INTEGER NOT NULL DEFAULT 1)''');
          // As duas UNIQUE são os índices que atendem todo WHERE novel_id = ?.
          await db.execute('''
CREATE TABLE chapters(id INTEGER PRIMARY KEY, novel_id INTEGER NOT NULL, ord INTEGER NOT NULL,
  title TEXT NOT NULL, url TEXT NOT NULL, content TEXT, translated TEXT,
  UNIQUE(novel_id, ord), UNIQUE(novel_id, url))''');
          await db.execute(
            'CREATE TABLE settings(key TEXT PRIMARY KEY, value TEXT NOT NULL)',
          );
          await db.execute(_eventsTable);
          await db.execute(_historyTable);
          await db.execute(_logsTable);
          await db.execute(_logsIndex);
          await _v9(db);
          await _v10(db);
          await db.execute(_v11);
          await db.execute(_v12);
          await db.execute(_v13);
          await db.execute(_v14);
          await _v15(db);
        },
      ),
    );
    final opened = Db._(db, files);
    try {
      await opened._moveTextToFiles();
    } on Object catch (e) {
      // Disco cheio, por exemplo: o app abre mesmo assim; o que não foi
      // movido continua no banco e a mudança é retomada na próxima abertura.
      await opened.addLog('ERRO', 'Armazenamento', 'mudança para arquivos: $e');
    }
    return opened;
  }

  Future<void> close() => _db.close();

  static const _novelCols = '''
n.*, (SELECT COUNT(*) FROM chapters c WHERE c.novel_id = n.id AND c.ord > n.pointer_ord)
    + (n.pointer_ord > 0 AND n.pointer_done = 0) AS unread,
  (SELECT COUNT(*) FROM chapters c WHERE c.novel_id = n.id) AS total,
  (SELECT COUNT(*) FROM chapters c WHERE c.novel_id = n.id AND c.size IS NOT NULL) AS downloaded,
  EXISTS(SELECT 1 FROM chapters c WHERE c.novel_id = n.id AND c.ord = MAX(n.pointer_ord, 1)
    AND c.size IS NOT NULL) AS current_downloaded''';

  /// Insere a novel e seus capítulos. Slug já existente: devolve o id sem alterar nada.
  Future<int> addNovel(
    NovelInfo info,
    List<ChapterRef> chapters,
    DateTime now, {
    String source = 'freewebnovel',
    bool inLibrary = true,
  }) => _db.transaction((tx) async {
    final existing = await tx.query(
      'novels',
      columns: ['id'],
      where: 'source = ? AND slug = ?',
      whereArgs: [source, info.slug],
    );
    if (existing.isNotEmpty) return existing.first['id'] as int;
    final id = await tx.insert('novels', {
      'source': source,
      'slug': info.slug,
      'title': info.title,
      'cover_url': info.coverUrl,
      'latest_url': info.latestChapterUrl,
      'checked_at': now.millisecondsSinceEpoch,
      'author': info.author,
      'status': info.status,
      'synopsis': info.synopsis,
      'url': info.url,
      'in_library': inLibrary ? 1 : 0,
    });
    await _insertChapters(tx, id, chapters, 0);
    return id;
  });

  Future<int> _insertChapters(
    Transaction tx,
    int novelId,
    List<ChapterRef> refs,
    int lastOrd,
  ) async {
    var ord = lastOrd, inserted = 0;
    for (final r in refs) {
      final known = await tx.query(
        'chapters',
        columns: ['id'],
        where: 'novel_id = ? AND url = ?',
        whereArgs: [novelId, r.url],
      );
      if (known.isNotEmpty) continue;
      await tx.insert('chapters', {
        'novel_id': novelId,
        'ord': ++ord,
        'title': r.title,
        'url': r.url,
        'published_at': r.date?.millisecondsSinceEpoch,
      });
      inserted++;
    }
    return inserted;
  }

  Future<List<NovelRow>> novels() async {
    // Biblioteca inteira de um usuário só; LIMIT como teto de segurança.
    // Sem índice em in_library: a tabela tem no máximo algumas centenas de
    // linhas e quase todas são da biblioteca; um índice não filtraria nada.
    final rows = await _db.rawQuery(
      'SELECT $_novelCols FROM novels n WHERE n.in_library = 1 '
      'ORDER BY n.title LIMIT 500',
    );
    return rows.map(NovelRow.fromMap).toList();
  }

  /// Troca a fonte da obra [id]: a lista de capítulos passa a ser a da fonte
  /// nova; categoria, avisos, histórico e ponto de leitura ficam (o ponto, pela
  /// posição do capítulo, recuando se a fonte nova tiver menos). O texto
  /// baixado e a capa eram da fonte antiga e saem.
  ///
  /// Lança [StateError] se o destino já é outra obra guardada.
  Future<void> migrateNovel(
    int id,
    String source,
    NovelInfo info,
    List<ChapterRef> chapters,
  ) async {
    await _db.transaction((tx) async {
      final taken = await tx.query(
        'novels',
        columns: ['id'],
        where: 'source = ? AND slug = ? AND id != ?',
        whereArgs: [source, info.slug, id],
      );
      if (taken.isNotEmpty) {
        throw StateError('essa obra, nessa fonte, já está na biblioteca');
      }
      await tx.delete('chapters', where: 'novel_id = ?', whereArgs: [id]);
      final count = await _insertChapters(tx, id, chapters, 0);
      await tx.rawUpdate(
        '''
UPDATE novels SET source = ?, slug = ?, title = ?, cover_url = ?, cover = NULL,
  latest_url = ?, url = ?, author = ?, status = ?, synopsis = ?,
  pointer_offset = CASE WHEN pointer_ord > ? THEN 0 ELSE pointer_offset END,
  pointer_ord = MIN(pointer_ord, ?)
WHERE id = ?''',
        [
          source,
          info.slug,
          info.title,
          info.coverUrl,
          info.latestChapterUrl,
          info.url,
          info.author,
          info.status,
          info.synopsis,
          count,
          count,
          id,
        ],
      );
    });
    await _dropNovel(id);
  }

  /// Outra obra da biblioteca com o mesmo título que [id] (a mesma obra vinda
  /// de outra fonte, quase sempre). Null se não houver.
  Future<NovelRow?> duplicateOf(int id) async {
    // ponytail: compara o título sem maiúsculas e espaços das pontas; LOWER do
    // SQLite só mexe em ASCII. Título com grafia diferente entre fontes passa.
    final rows = await _db.rawQuery(
      '''
SELECT $_novelCols FROM novels n
WHERE n.in_library = 1 AND n.id != ?
  AND LOWER(TRIM(n.title)) = (SELECT LOWER(TRIM(title)) FROM novels WHERE id = ?)
LIMIT 1''',
      [id, id],
    );
    return rows.isEmpty ? null : NovelRow.fromMap(rows.first);
  }

  /// A prévia vira obra da biblioteca; o que já foi lido nela continua.
  Future<void> addToLibrary(int id) =>
      _db.update('novels', {'in_library': 1}, where: 'id = ?', whereArgs: [id]);

  /// Apaga as prévias que ficaram para trás (obra aberta e não adicionada),
  /// com capítulos e histórico. Devolve quantas eram.
  Future<int> purgePreviews() async {
    final rows = await _db.query(
      'novels',
      columns: ['id'],
      where: 'in_library = 0',
      limit: 100,
    );
    for (final r in rows) {
      await deleteNovel(r['id'] as int);
    }
    return rows.length;
  }

  Future<NovelRow?> novel(int id) async {
    final rows = await _db.rawQuery(
      'SELECT $_novelCols FROM novels n WHERE n.id = ?',
      [id],
    );
    return rows.isEmpty ? null : NovelRow.fromMap(rows.first);
  }

  Future<void> deleteNovel(int id) async {
    await _db.transaction((tx) async {
      await tx.delete('chapters', where: 'novel_id = ?', whereArgs: [id]);
      await tx.delete('history', where: 'novel_id = ?', whereArgs: [id]);
      await tx.delete('events', where: 'novel_id = ?', whereArgs: [id]);
      await tx.delete('novels', where: 'id = ?', whereArgs: [id]);
    });
    await _dropNovel(id);
  }

  /// Mais novo primeiro, sem o texto (pode ser grande).
  Future<List<ChapterRow>> chapters(int novelId) async {
    final rows = await _db.query(
      'chapters',
      columns: [
        'id',
        'novel_id',
        'ord',
        'title',
        'url',
        'added_at',
        'published_at',
        'bookmarked',
        'size IS NOT NULL AS downloaded',
      ],
      where: 'novel_id = ?',
      whereArgs: [novelId],
      orderBy: 'ord DESC',
    );
    return rows.map(ChapterRow.fromMap).toList();
  }

  Future<ChapterRow?> chapter(int novelId, int ord) async {
    final rows = await _db.query(
      'chapters',
      where: 'novel_id = ? AND ord = ?',
      whereArgs: [novelId, ord],
    );
    if (rows.isEmpty) return null;
    final row = rows.first;
    final id = row['id'] as int;
    final content = row['size'] == null
        ? null
        : await _read(_text(novelId, id));
    if (row['size'] != null && content == null) {
      // O arquivo sumiu por fora do app: volta a "não baixado".
      await _db.update(
        'chapters',
        {'size': null, 'tsize': null},
        where: 'id = ?',
        whereArgs: [id],
      );
    }
    return ChapterRow.fromMap({
      ...row,
      'content': content,
      'translated': content == null || row['tsize'] == null
          ? null
          : await _read(_text(novelId, id, translated: true)),
      'downloaded': content == null ? 0 : 1,
    });
  }

  /// Próximos capítulos ainda sem texto guardado, depois de [afterOrd].
  /// Capítulos sem texto depois de [afterOrd]; com [ords], só os escolhidos.
  Future<List<ChapterRow>> chaptersToDownload(
    int novelId,
    int afterOrd,
    int limit, {
    Set<int>? ords,
  }) async {
    final rows = await _db.query(
      'chapters',
      columns: ['id', 'novel_id', 'ord', 'title', 'url'],
      where:
          'novel_id = ? AND ord > ? AND size IS NULL'
          '${ords == null ? '' : ' AND ord IN (${_marks(ords.toList())})'}',
      whereArgs: [novelId, afterOrd, ...?ords],
      orderBy: 'ord',
      limit: limit,
    );
    return rows.map(ChapterRow.fromMap).toList();
  }

  Future<void> setBookmarked(int novelId, List<int> ords, bool value) =>
      _db.update(
        'chapters',
        {'bookmarked': value ? 1 : 0},
        where: 'novel_id = ? AND ord IN (${_marks(ords.toList())})',
        whereArgs: [novelId, ...ords],
      );

  /// Apaga o texto baixado (e a tradução) dos capítulos escolhidos. Devolve
  /// quantos tinham texto.
  Future<int> clearContentOf(int novelId, List<int> ords) => _clear(
    'novel_id = ? AND size IS NOT NULL AND ord IN (${_marks(ords.toList())})',
    [novelId, ...ords],
  );

  /// Apaga os arquivos dos capítulos que casam com [where] e os marca como
  /// não baixados. Devolve quantos eram.
  Future<int> _clear(String where, List<Object?> args) async {
    final rows = await _db.query(
      'chapters',
      columns: ['id', 'novel_id'],
      where: where,
      whereArgs: args,
    );
    if (rows.isEmpty) return 0;
    await _drop(rows);
    final ids = [for (final r in rows) r['id'] as int];
    for (var i = 0; i < ids.length; i += 500) {
      final part = ids.sublist(i, i + 500 > ids.length ? ids.length : i + 500);
      await _db.update(
        'chapters',
        {'size': null, 'tsize': null},
        where: 'id IN (${_marks(part)})',
        whereArgs: part,
      );
    }
    return rows.length;
  }

  /// Bytes em disco dos capítulos guardados (original + tradução) por obra.
  /// Varre os capítulos baixados de todas as obras: não há índice que ajude,
  /// e é chamado só ao abrir a aba Downloads.
  Future<Map<int, int>> downloadSizes() async {
    final rows = await _db.rawQuery('''
SELECT novel_id, SUM(size + COALESCE(tsize, 0)) AS size
FROM chapters WHERE size IS NOT NULL GROUP BY novel_id''');
    return {for (final r in rows) r['novel_id'] as int: r['size'] as int};
  }

  /// Apaga o texto dos capítulos já lidos, menos os [keep] últimos antes do
  /// ponto de leitura (para voltar um pouco sem baixar de novo). Devolve quantos.
  Future<int> clearReadContent(int novelId, {int keep = 3}) => _clear(
    'novel_id = ? AND size IS NOT NULL '
    'AND ord < (SELECT pointer_ord FROM novels WHERE id = ?) - ?',
    [novelId, novelId, keep],
  );

  // ---------------------------------------------------------------- backup

  /// Backup em um mapa JSON. A biblioteca (obras e lista de capítulos) entra
  /// sempre; [progress] leva o ponto de leitura, [settings] os ajustes e
  /// [content] o texto dos capítulos baixados, que deixa o arquivo pesado.
  /// As capas ficam de fora: o app baixa de novo.
  Future<Map<String, Object?>> exportData({
    bool progress = true,
    bool settings = true,
    bool content = false,
  }) async {
    // Histórico inteiro de propósito: é um backup. LIMIT como teto de segurança.
    final novels = await _db.query(
      'novels',
      columns: [
        'id',
        'source',
        'slug',
        'title',
        'cover_url',
        'latest_url',
        'url',
        'pointer_ord',
        'pointer_offset',
      ],
      where: 'in_library = 1', // prévias não entram no backup
      orderBy: 'id',
      limit: 500,
    );
    final saved = settings
        ? await _db.query('settings', limit: 200)
        : const <Map<String, Object?>>[];
    return {
      'app': 'shoko',
      'version': 3,
      'novels': [
        for (final n in novels)
          {
            ...n,
            if (!progress) ...{'pointer_ord': 0, 'pointer_offset': 0.0},
            'chapters': [
              for (final c in await _db.query(
                'chapters',
                columns: [
                  'id',
                  'title',
                  'url',
                  'published_at',
                  'size',
                  'tsize',
                ],
                where: 'novel_id = ?',
                whereArgs: [n['id']],
                orderBy: 'ord',
              ))
                {
                  'title': c['title'],
                  'url': c['url'],
                  'published_at': c['published_at'],
                  // O texto mora em arquivo; no backup vai por extenso.
                  if (content && c['size'] != null) ...{
                    'content': await _read(
                      _text(n['id'] as int, c['id'] as int),
                    ),
                    'translated': c['tsize'] == null
                        ? null
                        : await _read(
                            _text(
                              n['id'] as int,
                              c['id'] as int,
                              translated: true,
                            ),
                          ),
                  },
                },
            ],
          }..remove('id'),
      ],
      'settings': {for (final s in saved) s['key'] as String: s['value']},
      // As fontes de script instaladas vão junto, com o script: restaurar em
      // outro aparelho não deixa as obras delas "sem fonte".
      'sources': await _db.query(
        'sources',
        columns: [
          'id',
          'name',
          'lang',
          'origins',
          'version',
          'script',
          'sha256',
          'repo_url',
          'enabled',
          'position',
        ],
        where: 'script IS NOT NULL',
        orderBy: 'position',
        limit: 200,
      ),
    };
  }

  /// Restaura um backup por cima do que existe: novels novas entram inteiras;
  /// nas que já existem, o ponto de leitura só avança. Devolve quantas entraram.
  /// Lança [FormatException] sem alterar nada se [data] não for um backup válido.
  Future<int> importData(Object? data, DateTime now) async {
    final List<
      ({
        NovelInfo info,
        String source,
        int ord,
        double offset,
        List<ChapterRef> chapters,
        // Texto guardado no backup, por URL do capítulo (original, tradução).
        Map<String, (String, String?)> texts,
      })
    >
    novels;
    final Map<String, String> settings;
    final List<Map<String, Object?>> sources;
    try {
      final root = data as Map;
      if (root['app'] != 'shoko') {
        throw const FormatException('não é um backup do Shoko');
      }
      novels = [
        for (final n in (root['novels'] as List).cast<Map>())
          (
            info: NovelInfo(
              n['slug'] as String,
              n['title'] as String,
              n['cover_url'] as String,
              n['latest_url'] as String,
              url: (n['url'] as String?) ?? '',
            ),
            // Backups antigos (versão 2) não têm fonte: tudo era do freewebnovel.
            source: (n['source'] as String?) ?? 'freewebnovel',
            ord: n['pointer_ord'] as int,
            offset: (n['pointer_offset'] as num).toDouble(),
            chapters: [
              for (final c in (n['chapters'] as List).cast<Map>())
                ChapterRef(
                  c['title'] as String,
                  c['url'] as String,
                  date: c['published_at'] is int
                      ? DateTime.fromMillisecondsSinceEpoch(
                          c['published_at'] as int,
                        )
                      : null,
                ),
            ],
            texts: {
              for (final c in (n['chapters'] as List).cast<Map>())
                if (c['content'] != null)
                  c['url'] as String: (
                    c['content'] as String,
                    c['translated'] as String?,
                  ),
            },
          ),
      ];
      settings = {
        for (final e in ((root['settings'] ?? const {}) as Map).entries)
          e.key as String: e.value as String,
      };
      sources = [
        for (final m in ((root['sources'] ?? const []) as List).cast<Map>())
          // O arquivo vem de fora: fonte que não passa nas travas fica de fora.
          if (installedSourceOk(
            id: m['id'] as String,
            originsJson: m['origins'] as String,
            script: m['script'] as String,
            sha256Hex: m['sha256'] as String?,
          ))
            {
              'id': m['id'] as String,
              'name': m['name'] as String,
              'lang': m['lang'] as String,
              'origins': m['origins'] as String,
              'version': m['version'] as int,
              'script': m['script'] as String,
              'sha256': m['sha256'] as String?,
              'repo_url': m['repo_url'] as String?,
              'enabled': m['enabled'] as int,
              'position': m['position'] as int,
            },
      ];
    } on TypeError {
      throw const FormatException('backup com formato inesperado');
    }
    // (obra, url do capítulo, texto, tradução): gravados em arquivo depois
    // que as linhas existem.
    final pendingTexts = <(int, String, String, String?)>[];
    final added = await _db.transaction((tx) async {
      var added = 0;
      // Fonte que já existe aqui fica como está (pode ser mais nova).
      for (final source in sources) {
        await tx.insert(
          'sources',
          source,
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
      for (final n in novels) {
        final existing = await tx.query(
          'novels',
          columns: ['id'],
          where: 'source = ? AND slug = ?',
          whereArgs: [n.source, n.info.slug],
        );
        if (existing.isEmpty) {
          final id = await tx.insert('novels', {
            'source': n.source,
            'slug': n.info.slug,
            'title': n.info.title,
            'cover_url': n.info.coverUrl,
            'url': n.info.url,
            'latest_url': n.info.latestChapterUrl,
            'pointer_ord': n.ord,
            'pointer_offset': n.offset,
            'checked_at': now.millisecondsSinceEpoch,
          });
          await _insertChapters(tx, id, n.chapters, 0);
          for (final t in n.texts.entries) {
            pendingTexts.add((id, t.key, t.value.$1, t.value.$2));
          }
          added++;
        } else {
          await tx.update(
            'novels',
            {'pointer_ord': n.ord, 'pointer_offset': n.offset},
            where: 'id = ? AND pointer_ord < ?',
            whereArgs: [existing.first['id'], n.ord],
          );
        }
      }
      for (final e in settings.entries) {
        await tx.insert('settings', {
          'key': e.key,
          'value': e.value,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      return added;
    });
    for (final (novelId, url, text, translated) in pendingTexts) {
      final rows = await _db.query(
        'chapters',
        columns: ['id'],
        where: 'novel_id = ? AND url = ?',
        whereArgs: [novelId, url],
      );
      if (rows.isEmpty) continue;
      final id = rows.first['id'] as int;
      await saveContent(id, text);
      if (translated != null) await saveTranslation(id, translated);
    }
    return added;
  }

  Future<String?> lastChapterUrl(int novelId) async {
    final rows = await _db.query(
      'chapters',
      columns: ['url'],
      where: 'novel_id = ?',
      whereArgs: [novelId],
      orderBy: 'ord DESC',
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['url'] as String;
  }

  // -------------------------------------------------------------- estantes

  static String _marks(List<int> ids) =>
      List.filled(ids.length, '?').join(', ');

  Future<void> setShelf(List<int> novelIds, String shelf) async {
    if (novelIds.isEmpty) return;
    await _db.rawUpdate(
      'UPDATE novels SET shelf = ? WHERE id IN (${_marks(novelIds)})',
      [shelf, ...novelIds],
    );
  }

  /// Põe o ponto de leitura no último capítulo de cada obra.
  Future<void> markNovelsRead(List<int> novelIds) async {
    if (novelIds.isEmpty) return;
    await _db.rawUpdate('''
UPDATE novels SET pointer_offset = 0, pointer_done = 1,
  pointer_ord = COALESCE((SELECT MAX(ord) FROM chapters WHERE chapters.novel_id = novels.id), 0)
WHERE id IN (${_marks(novelIds)})''', novelIds);
  }

  Future<void> deleteNovels(List<int> novelIds) async {
    for (final id in novelIds) {
      await deleteNovel(id);
    }
  }

  // ------------------------------------------------------------- histórico

  Future<void> addHistory(int novelId, int ord, String title, DateTime now) =>
      _db.insert('history', {
        'novel_id': novelId,
        'ord': ord,
        'title': title,
        'read_at': now.millisecondsSinceEpoch,
      }, conflictAlgorithm: ConflictAlgorithm.replace);

  /// As leituras mais recentes primeiro.
  Future<List<HistoryRow>> history() async {
    final rows = await _db.rawQuery('''
SELECT h.id, h.novel_id, h.ord, h.title, h.read_at,
  n.title AS novel_title, n.cover_url, n.cover,
  CASE
    WHEN h.ord < n.pointer_ord OR (h.ord = n.pointer_ord AND n.pointer_done = 1)
      THEN 'terminado'
    WHEN h.ord = n.pointer_ord AND n.pointer_offset > 0 AND n.pointer_offset <= 1
      THEN CAST(ROUND(n.pointer_offset * 100) AS INTEGER) || '%'
    ELSE ''
  END AS progress
FROM history h JOIN novels n ON n.id = h.novel_id
ORDER BY h.read_at DESC, h.id DESC LIMIT 300''');
    return rows.map(HistoryRow.fromMap).toList();
  }

  Future<void> deleteHistory(int id) =>
      _db.delete('history', where: 'id = ?', whereArgs: [id]);

  /// Apaga o histórico inteiro, de propósito: é o botão "Limpar histórico".
  Future<void> clearHistory() => _db.delete('history', where: 'read_at >= 0');

  // ------------------------------------------------- central de notificações

  /// Registra um aviso na central e descarta os de mais de 90 dias.
  Future<void> addEvent(
    int? novelId,
    String kind,
    String title,
    String body,
    DateTime now,
  ) => _db.transaction((tx) async {
    await tx.insert('events', {
      'novel_id': novelId,
      'kind': kind,
      'title': title,
      'body': body,
      'created_at': now.millisecondsSinceEpoch,
    });
    await tx.delete(
      'events',
      where: 'created_at < ?',
      whereArgs: [
        now.subtract(const Duration(days: 90)).millisecondsSinceEpoch,
      ],
    );
  });

  Future<List<EventRow>> events() async {
    final rows = await _db.query(
      'events',
      orderBy: 'created_at DESC, id DESC',
      limit: 200,
    );
    return rows.map(EventRow.fromMap).toList();
  }

  Future<int> unreadEvents() async {
    final rows = await _db.rawQuery(
      'SELECT COUNT(*) AS n FROM events WHERE read = 0',
    );
    return rows.first['n'] as int;
  }

  Future<void> markEventRead(int id) =>
      _db.update('events', {'read': 1}, where: 'id = ?', whereArgs: [id]);

  Future<void> markAllEventsRead() =>
      _db.update('events', {'read': 1}, where: 'read = 0');

  Future<void> setNotifyLevel(int novelId, int level) => _db.update(
    'novels',
    {'notify': level},
    where: 'id = ?',
    whereArgs: [novelId],
  );

  Future<void> setNotify(int novelId, bool notify) => _db.update(
    'novels',
    {'notify': notify ? 1 : 0},
    where: 'id = ?',
    whereArgs: [novelId],
  );

  /// Bytes de texto guardado em capítulos já lidos, somando todas as obras.
  /// Varre os capítulos baixados; chamado só ao abrir a tela de armazenamento.
  Future<int> readDownloadSize() async {
    final rows = await _db.rawQuery('''
SELECT SUM(c.size + COALESCE(c.tsize, 0)) AS size
FROM chapters c JOIN novels n ON n.id = c.novel_id
WHERE c.size IS NOT NULL AND c.ord < n.pointer_ord''');
    return (rows.first['size'] as int?) ?? 0;
  }

  /// Apaga o texto de tudo o que já foi lido, em todas as obras. Devolve quantos capítulos.
  Future<int> clearAllReadContent() => _clear(
    'size IS NOT NULL AND ord < '
    '(SELECT pointer_ord FROM novels WHERE novels.id = chapters.novel_id)',
    const [],
  );

  /// Espaço ocupado pelo banco mais os capítulos guardados em arquivo.
  Future<int> fileSize() async {
    final rows = await _db.rawQuery(
      'SELECT SUM(size + COALESCE(tsize, 0)) AS n FROM chapters '
      'WHERE size IS NOT NULL',
    );
    final texts = (rows.first['n'] as int?) ?? 0;
    try {
      return await File(_db.path).length() + texts;
    } on FileSystemException {
      return texts;
    }
  }

  /// Quanto as capas guardadas ocupam (o "cache de imagens" da tela 34).
  /// Sem índice em cover: varre novels, que é pequena.
  Future<int> coversSize() async {
    final rows = await _db.rawQuery(
      'SELECT SUM(LENGTH(cover)) AS size FROM novels WHERE cover IS NOT NULL',
    );
    return rows.first['size'] as int? ?? 0;
  }

  /// Apaga as capas guardadas; a Biblioteca baixa de novo quando precisar.
  Future<void> clearCovers() =>
      _db.update('novels', {'cover': null}, where: 'cover IS NOT NULL');

  Future<void> saveCover(int novelId, Uint8List bytes) => _db.update(
    'novels',
    {'cover': bytes},
    where: 'id = ?',
    whereArgs: [novelId],
  );

  Future<int?> _novelOf(int chapterId) async {
    final rows = await _db.query(
      'chapters',
      columns: ['novel_id'],
      where: 'id = ?',
      whereArgs: [chapterId],
    );
    return rows.isEmpty ? null : rows.first['novel_id'] as int;
  }

  Future<void> saveTranslation(int chapterId, String text) async {
    final novelId = await _novelOf(chapterId);
    if (novelId == null) return;
    final bytes = await _write(
      _text(novelId, chapterId, translated: true),
      text,
    );
    await _db.update(
      'chapters',
      {'tsize': bytes},
      where: 'id = ?',
      whereArgs: [chapterId],
    );
  }

  /// Apaga as traduções guardadas (o original fica). Usado quando o tradutor
  /// muda: senão o leitor continuaria mostrando a tradução do tradutor antigo.
  /// Sem índice em translated: varre chapters; roda só na troca de tradutor.
  Future<int> clearTranslations() async {
    final rows = await _db.query(
      'chapters',
      columns: ['id', 'novel_id'],
      where: 'tsize IS NOT NULL',
    );
    for (final r in rows) {
      final f = _text(r['novel_id'] as int, r['id'] as int, translated: true);
      if (f.existsSync()) await f.delete();
    }
    return _db.update('chapters', {'tsize': null}, where: 'tsize IS NOT NULL');
  }

  /// [published] = a data que a página do capítulo informou, se informou.
  Future<void> saveContent(
    int chapterId,
    String text, {
    DateTime? published,
  }) async {
    final novelId = await _novelOf(chapterId);
    if (novelId == null) return;
    final bytes = await _write(_text(novelId, chapterId), text);
    await _db.update(
      'chapters',
      {
        'size': bytes,
        if (published != null) 'published_at': published.millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [chapterId],
    );
  }

  /// Acrescenta capítulos ainda desconhecidos e devolve quantos entraram.
  Future<int> appendChapters(
    int novelId,
    List<ChapterRef> refs,
    String latestUrl,
    DateTime now,
  ) => _db.transaction((tx) async {
    // Novel removida durante a checagem: não deixar capítulos órfãos.
    final alive = await tx.query(
      'novels',
      columns: ['id'],
      where: 'id = ?',
      whereArgs: [novelId],
    );
    if (alive.isEmpty) return 0;
    final max = await tx.rawQuery(
      'SELECT MAX(ord) AS m FROM chapters WHERE novel_id = ?',
      [novelId],
    );
    final inserted = await _insertChapters(
      tx,
      novelId,
      refs,
      (max.first['m'] as int?) ?? 0,
    );
    // Os que acabaram de entrar ganham a data de chegada (selo NOVO e data na lista).
    await tx.update(
      'chapters',
      {'added_at': now.millisecondsSinceEpoch},
      where: 'novel_id = ? AND ord > ? AND added_at IS NULL',
      whereArgs: [novelId, (max.first['m'] as int?) ?? 0],
    );
    await tx.update(
      'novels',
      {'latest_url': latestUrl, 'checked_at': now.millisecondsSinceEpoch},
      where: 'id = ?',
      whereArgs: [novelId],
    );
    return inserted;
  });

  /// Atualiza autor, situação e sinopse com o que a página da obra traz agora.
  Future<void> saveMeta(int novelId, NovelInfo info) => _db.update(
    'novels',
    {
      'author': info.author,
      'status': info.status,
      'synopsis': info.synopsis,
      if (info.url.isNotEmpty) 'url': info.url,
    },
    where: 'id = ?',
    whereArgs: [novelId],
  );

  Future<void> markChecked(int novelId, DateTime now) => _db.update(
    'novels',
    {'checked_at': now.millisecondsSinceEpoch},
    where: 'id = ?',
    whereArgs: [novelId],
  );

  /// O ponteiro só avança sozinho: abrir capítulo anterior não muda nada.
  /// Um capítulo recém-aberto ainda não foi lido: só [finishChapter] o marca.
  Future<void> openChapter(int novelId, int ord) => _db.update(
    'novels',
    {'pointer_ord': ord, 'pointer_offset': 0.0, 'pointer_done': 0},
    where: 'id = ? AND pointer_ord < ?',
    whereArgs: [novelId, ord],
  );

  /// Chegou ao fim do capítulo do ponteiro: agora ele conta como lido.
  Future<void> finishChapter(int novelId, int ord) => _db.update(
    'novels',
    {'pointer_done': 1},
    where: 'id = ? AND pointer_ord = ?',
    whereArgs: [novelId, ord],
  );

  Future<void> setPointer(int novelId, int ord) => _db.update(
    'novels',
    {'pointer_ord': ord, 'pointer_offset': 0.0, 'pointer_done': 0},
    where: 'id = ?',
    whereArgs: [novelId],
  );

  Future<void> saveScroll(int novelId, int ord, double offset) => _db.update(
    'novels',
    {'pointer_offset': offset},
    where: 'id = ? AND pointer_ord = ?',
    whereArgs: [novelId, ord],
  );

  // ------------------------------------------------------------------ fontes

  /// As fontes na ordem de prioridade, sem o script (a de fábrica não tem).
  Future<List<SourceRow>> sources() async {
    final rows = await _db.rawQuery('''
SELECT id, name, lang, origins, version, sha256, repo_url, enabled, position,
  script IS NOT NULL AS has_script
FROM sources ORDER BY position, id LIMIT 200''');
    return rows.map(SourceRow.fromMap).toList();
  }

  Future<String?> sourceScript(String id) async {
    final rows = await _db.query(
      'sources',
      columns: ['script'],
      where: 'id = ?',
      whereArgs: [id],
    );
    return rows.isEmpty ? null : rows.first['script'] as String?;
  }

  /// Instala ou atualiza uma fonte de script. Uma fonte nova vai para o fim da
  /// lista; numa atualização, posição e ligada/desligada ficam como estavam.
  Future<void> saveSource(SourceRow row, String script) => _db.transaction((
    tx,
  ) async {
    final data = {
      'name': row.name,
      'lang': row.lang,
      'origins': jsonEncode(row.origins),
      'version': row.version,
      'script': script,
      'sha256': row.sha256,
      'repo_url': row.repoUrl,
    };
    final updated = await tx.update(
      'sources',
      data,
      where: 'id = ?',
      whereArgs: [row.id],
    );
    if (updated > 0) return;
    final last = await tx.rawQuery(
      // MAX sobre a tabela inteira de propósito: são poucas linhas (as fontes).
      'SELECT COALESCE(MAX(position), 0) AS p FROM sources WHERE position >= 0',
    );
    await tx.insert('sources', {
      ...data,
      'id': row.id,
      'position': (last.first['p'] as int) + 1,
    });
  });

  Future<void> setSourceEnabled(String id, bool enabled) => _db.update(
    'sources',
    {'enabled': enabled ? 1 : 0},
    where: 'id = ?',
    whereArgs: [id],
  );

  /// Grava a ordem de prioridade: [ids] do primeiro ao último.
  Future<void> reorderSources(List<String> ids) => _db.transaction((tx) async {
    for (final (i, id) in ids.indexed) {
      await tx.update(
        'sources',
        {'position': i},
        where: 'id = ?',
        whereArgs: [id],
      );
    }
  });

  /// Remove uma fonte de script; a de fábrica (sem script) nunca sai. As obras
  /// dela ficam na biblioteca, "sem fonte". Devolve se removeu.
  Future<bool> deleteSource(String id) async =>
      await _db.delete(
        'sources',
        where: 'id = ? AND script IS NOT NULL',
        whereArgs: [id],
      ) >
      0;

  /// Quantas obras da biblioteca vêm de cada fonte.
  Future<int> novelsOfSource(String id) async {
    final rows = await _db.rawQuery(
      'SELECT COUNT(*) AS n FROM novels WHERE source = ? AND in_library = 1',
      [id],
    );
    return rows.first['n'] as int;
  }

  // ------------------------------------------------------- registros de erro

  /// Guarda um registro ([level]: ERRO, AVISO ou INFO) e mantém só os 500 mais novos.
  Future<void> addLog(String level, String source, String message) async {
    final id = await _db.insert('logs', {
      'at': DateTime.now().millisecondsSinceEpoch,
      'level': level,
      'source': source,
      'message': message,
    });
    await _db.delete('logs', where: 'id <= ?', whereArgs: [id - 500]);
  }

  /// Os registros mais novos primeiro; [level] filtra por nível.
  Future<List<LogRow>> logs({String? level}) async {
    final rows = await _db.query(
      'logs',
      where: level == null ? 'id > 0' : 'level = ?',
      whereArgs: level == null ? null : [level],
      orderBy: 'id DESC',
      limit: 200,
    );
    return [
      for (final r in rows)
        LogRow(
          DateTime.fromMillisecondsSinceEpoch(r['at'] as int),
          r['level'] as String,
          r['source'] as String,
          r['message'] as String,
        ),
    ];
  }

  /// Quantos erros desde [since] (usa o índice logs_at).
  Future<int> errorsSince(DateTime since) async {
    final rows = await _db.rawQuery(
      "SELECT COUNT(*) AS n FROM logs WHERE at >= ? AND level = 'ERRO'",
      [since.millisecondsSinceEpoch],
    );
    return rows.first['n'] as int;
  }

  /// Limpa todos os registros: é o pedido da tela (botão "Limpar registros").
  Future<void> clearLogs() => _db.delete('logs', where: 'id > 0');

  // ------------------------------------------------------------- categorias

  /// Move as obras de uma categoria para outra (renomear ou apagar a categoria).
  /// Sem índice em shelf: varre novels, que é pequena (a biblioteca do dono).
  Future<void> moveShelf(String from, String to) => _db.update(
    'novels',
    {'shelf': to},
    where: 'shelf = ?',
    whereArgs: [from],
  );

  /// Quantas obras em cada categoria.
  Future<Map<String, int>> shelfCounts() async {
    final rows = await _db.rawQuery(
      // Total da biblioteca inteira, de propósito: novels é pequena e o LIMIT cobre o absurdo.
      'SELECT shelf, COUNT(*) AS n FROM novels WHERE in_library = 1 '
      'GROUP BY shelf LIMIT 200',
    );
    return {for (final r in rows) r['shelf'] as String: r['n'] as int};
  }

  // ---------------------------------------------------------- zona de perigo

  /// Volta os ajustes ao padrão, guardando o que não é "ajuste": categorias,
  /// bloqueio, nome do perfil, apresentação vista e data do último backup.
  Future<void> resetSettings() => _db.delete(
    'settings',
    where:
        "key NOT IN ('shelves', 'hidden_shelves', 'lock_enabled', 'lock_bio', "
        "'profile_name', 'onboarded', 'last_backup', 'seen_version')",
  );

  /// Apaga tudo deste aparelho: biblioteca, progresso, downloads e ajustes.
  /// Sem recorte de propósito — é o "Apagar todos os dados", confirmado na tela.
  Future<void> wipe() async {
    await _db.transaction((t) async {
      for (final table in const [
        'chapters',
        'history',
        'events',
        'logs',
        'novels',
        'settings',
      ]) {
        await t.delete(table, where: '1 = 1');
      }
      await t.delete('sources', where: 'script IS NOT NULL');
    });
    if (files.existsSync()) await files.delete(recursive: true);
  }

  Future<String?> getSetting(String key) async {
    final rows = await _db.query(
      'settings',
      where: 'key = ?',
      whereArgs: [key],
    );
    return rows.isEmpty ? null : rows.first['value'] as String;
  }

  Future<void> deleteSetting(String key) =>
      _db.delete('settings', where: 'key = ?', whereArgs: [key]);

  Future<void> setSetting(String key, String value) => _db.insert('settings', {
    'key': key,
    'value': value,
  }, conflictAlgorithm: ConflictAlgorithm.replace);
}
