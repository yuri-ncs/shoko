import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'models.dart';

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
      cover = m['cover'] as Uint8List?;
}

class ChapterRow {
  final int id, novelId, ord;
  final String title, url;
  final String? content;

  /// Tradução do texto, quando já foi feita.
  final String? translated;

  /// O texto já está guardado (vale também na listagem, que não traz o texto).
  final bool downloaded;

  ChapterRow.fromMap(Map<String, Object?> m)
    : id = m['id'] as int,
      novelId = m['novel_id'] as int,
      ord = m['ord'] as int,
      title = m['title'] as String,
      url = m['url'] as String,
      content = m['content'] as String?,
      translated = m['translated'] as String?,
      downloaded = m['downloaded'] == 1 || m['content'] != null;
}

class Db {
  final Database _db;
  Db._(this._db);

  static Future<Db> open({String? path, DatabaseFactory? factory}) async {
    final f = factory ?? databaseFactory;
    final db = await f.openDatabase(
      path ?? p.join(await f.getDatabasesPath(), 'shoko.db'),
      options: OpenDatabaseOptions(
        version: 3,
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
        },
        onCreate: (db, _) async {
          await db.execute('''
CREATE TABLE novels(id INTEGER PRIMARY KEY, slug TEXT NOT NULL UNIQUE, title TEXT NOT NULL,
  cover_url TEXT NOT NULL, latest_url TEXT NOT NULL, pointer_ord INTEGER NOT NULL DEFAULT 0,
  pointer_offset REAL NOT NULL DEFAULT 0, checked_at INTEGER, cover BLOB)''');
          // As duas UNIQUE são os índices que atendem todo WHERE novel_id = ?.
          await db.execute('''
CREATE TABLE chapters(id INTEGER PRIMARY KEY, novel_id INTEGER NOT NULL, ord INTEGER NOT NULL,
  title TEXT NOT NULL, url TEXT NOT NULL, content TEXT, translated TEXT,
  UNIQUE(novel_id, ord), UNIQUE(novel_id, url))''');
          await db.execute(
            'CREATE TABLE settings(key TEXT PRIMARY KEY, value TEXT NOT NULL)',
          );
        },
      ),
    );
    return Db._(db);
  }

  Future<void> close() => _db.close();

  static const _novelCols = '''
n.*, (SELECT COUNT(*) FROM chapters c WHERE c.novel_id = n.id AND c.ord > n.pointer_ord) AS unread,
  (SELECT COUNT(*) FROM chapters c WHERE c.novel_id = n.id) AS total,
  (SELECT COUNT(*) FROM chapters c WHERE c.novel_id = n.id AND c.content IS NOT NULL) AS downloaded''';

  /// Insere a novel e seus capítulos. Slug já existente: devolve o id sem alterar nada.
  Future<int> addNovel(
    NovelInfo info,
    List<ChapterRef> chapters,
    DateTime now,
  ) => _db.transaction((tx) async {
    final existing = await tx.query(
      'novels',
      columns: ['id'],
      where: 'slug = ?',
      whereArgs: [info.slug],
    );
    if (existing.isNotEmpty) return existing.first['id'] as int;
    final id = await tx.insert('novels', {
      'slug': info.slug,
      'title': info.title,
      'cover_url': info.coverUrl,
      'latest_url': info.latestChapterUrl,
      'checked_at': now.millisecondsSinceEpoch,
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
      });
      inserted++;
    }
    return inserted;
  }

  Future<List<NovelRow>> novels() async {
    // Biblioteca inteira de um usuário só; LIMIT como teto de segurança.
    final rows = await _db.rawQuery(
      'SELECT $_novelCols FROM novels n ORDER BY n.title LIMIT 500',
    );
    return rows.map(NovelRow.fromMap).toList();
  }

  Future<NovelRow?> novel(int id) async {
    final rows = await _db.rawQuery(
      'SELECT $_novelCols FROM novels n WHERE n.id = ?',
      [id],
    );
    return rows.isEmpty ? null : NovelRow.fromMap(rows.first);
  }

  Future<void> deleteNovel(int id) => _db.transaction((tx) async {
    await tx.delete('chapters', where: 'novel_id = ?', whereArgs: [id]);
    await tx.delete('novels', where: 'id = ?', whereArgs: [id]);
  });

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
        'content IS NOT NULL AS downloaded',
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
    return rows.isEmpty ? null : ChapterRow.fromMap(rows.first);
  }

  /// Próximos capítulos ainda sem texto guardado, depois de [afterOrd].
  Future<List<ChapterRow>> chaptersToDownload(
    int novelId,
    int afterOrd,
    int limit,
  ) async {
    final rows = await _db.query(
      'chapters',
      columns: ['id', 'novel_id', 'ord', 'title', 'url'],
      where: 'novel_id = ? AND ord > ? AND content IS NULL',
      whereArgs: [novelId, afterOrd],
      orderBy: 'ord',
      limit: limit,
    );
    return rows.map(ChapterRow.fromMap).toList();
  }

  /// Bytes aproximados de texto guardado (original + tradução) por obra.
  /// Varre os capítulos baixados de todas as obras: não há índice que ajude,
  /// e é chamado só ao abrir a aba Downloads.
  Future<Map<int, int>> downloadSizes() async {
    final rows = await _db.rawQuery('''
SELECT novel_id, SUM(LENGTH(content) + COALESCE(LENGTH(translated), 0)) AS size
FROM chapters WHERE content IS NOT NULL GROUP BY novel_id''');
    return {for (final r in rows) r['novel_id'] as int: r['size'] as int};
  }

  /// Apaga o texto dos capítulos anteriores ao ponto de leitura. Devolve quantos.
  Future<int> clearReadContent(int novelId) => _db.rawUpdate(
    '''
UPDATE chapters SET content = NULL, translated = NULL
WHERE novel_id = ? AND content IS NOT NULL
  AND ord < (SELECT pointer_ord FROM novels WHERE id = ?)''',
    [novelId, novelId],
  );

  // ---------------------------------------------------------------- backup

  /// Biblioteca, progresso e configurações. Texto dos capítulos e capas ficam
  /// de fora: são grandes e o app baixa de novo.
  Future<Map<String, Object?>> exportData() async {
    // Histórico inteiro de propósito: é um backup. LIMIT como teto de segurança.
    final novels = await _db.query(
      'novels',
      columns: [
        'id',
        'slug',
        'title',
        'cover_url',
        'latest_url',
        'pointer_ord',
        'pointer_offset',
      ],
      orderBy: 'id',
      limit: 500,
    );
    final settings = await _db.query('settings', limit: 200);
    return {
      'app': 'shoko',
      'version': 1,
      'novels': [
        for (final n in novels)
          {
            ...n,
            'chapters': await _db.query(
              'chapters',
              columns: ['title', 'url'],
              where: 'novel_id = ?',
              whereArgs: [n['id']],
              orderBy: 'ord',
            ),
          }..remove('id'),
      ],
      'settings': {for (final s in settings) s['key'] as String: s['value']},
    };
  }

  /// Restaura um backup por cima do que existe: novels novas entram inteiras;
  /// nas que já existem, o ponto de leitura só avança. Devolve quantas entraram.
  /// Lança [FormatException] sem alterar nada se [data] não for um backup válido.
  Future<int> importData(Object? data, DateTime now) async {
    final List<
      ({NovelInfo info, int ord, double offset, List<ChapterRef> chapters})
    >
    novels;
    final Map<String, String> settings;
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
            ),
            ord: n['pointer_ord'] as int,
            offset: (n['pointer_offset'] as num).toDouble(),
            chapters: [
              for (final c in (n['chapters'] as List).cast<Map>())
                ChapterRef(c['title'] as String, c['url'] as String),
            ],
          ),
      ];
      settings = {
        for (final e in ((root['settings'] ?? const {}) as Map).entries)
          e.key as String: e.value as String,
      };
    } on TypeError {
      throw const FormatException('backup com formato inesperado');
    }
    return _db.transaction((tx) async {
      var added = 0;
      for (final n in novels) {
        final existing = await tx.query(
          'novels',
          columns: ['id'],
          where: 'slug = ?',
          whereArgs: [n.info.slug],
        );
        if (existing.isEmpty) {
          final id = await tx.insert('novels', {
            'slug': n.info.slug,
            'title': n.info.title,
            'cover_url': n.info.coverUrl,
            'latest_url': n.info.latestChapterUrl,
            'pointer_ord': n.ord,
            'pointer_offset': n.offset,
            'checked_at': now.millisecondsSinceEpoch,
          });
          await _insertChapters(tx, id, n.chapters, 0);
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

  Future<void> saveCover(int novelId, Uint8List bytes) => _db.update(
    'novels',
    {'cover': bytes},
    where: 'id = ?',
    whereArgs: [novelId],
  );

  Future<void> saveTranslation(int chapterId, String text) => _db.update(
    'chapters',
    {'translated': text},
    where: 'id = ?',
    whereArgs: [chapterId],
  );

  Future<void> saveContent(int chapterId, String text) => _db.update(
    'chapters',
    {'content': text},
    where: 'id = ?',
    whereArgs: [chapterId],
  );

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
    await tx.update(
      'novels',
      {'latest_url': latestUrl, 'checked_at': now.millisecondsSinceEpoch},
      where: 'id = ?',
      whereArgs: [novelId],
    );
    return inserted;
  });

  Future<void> markChecked(int novelId, DateTime now) => _db.update(
    'novels',
    {'checked_at': now.millisecondsSinceEpoch},
    where: 'id = ?',
    whereArgs: [novelId],
  );

  /// O ponteiro só avança sozinho: abrir capítulo anterior não muda nada.
  Future<void> openChapter(int novelId, int ord) => _db.update(
    'novels',
    {'pointer_ord': ord, 'pointer_offset': 0.0},
    where: 'id = ? AND pointer_ord < ?',
    whereArgs: [novelId, ord],
  );

  Future<void> setPointer(int novelId, int ord) => _db.update(
    'novels',
    {'pointer_ord': ord, 'pointer_offset': 0.0},
    where: 'id = ?',
    whereArgs: [novelId],
  );

  Future<void> saveScroll(int novelId, int ord, double offset) => _db.update(
    'novels',
    {'pointer_offset': offset},
    where: 'id = ? AND pointer_ord = ?',
    whereArgs: [novelId, ord],
  );

  Future<String?> getSetting(String key) async {
    final rows = await _db.query(
      'settings',
      where: 'key = ?',
      whereArgs: [key],
    );
    return rows.isEmpty ? null : rows.first['value'] as String;
  }

  Future<void> setSetting(String key, String value) => _db.insert('settings', {
    'key': key,
    'value': value,
  }, conflictAlgorithm: ConflictAlgorithm.replace);
}
