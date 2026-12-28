import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha1;
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'l10n.dart';
import 'models.dart';
import 'source_repo.dart' show installedSourceOk;

/// The source id of novels stored before the app had sources: back then its
/// own code read a single site. That code is gone (the app carries no site);
/// the same site is now a script anyone can install, published with this id so
/// those novels keep working.
const legacySourceId = 'freewebnovel';

const _v23 =
    "ALTER TABLE novels ADD COLUMN locked_chapters TEXT NOT NULL DEFAULT '{}'";

const _glossaryTable = '''
CREATE TABLE glossary(novel_id INTEGER NOT NULL, language TEXT NOT NULL,
  term_key TEXT NOT NULL, term TEXT NOT NULL, replacement TEXT NOT NULL,
  PRIMARY KEY(novel_id, language, term_key))''';

/// Where a novel's stored cover is: a file next to its chapters, named in
/// `novels.cover_file` (see [Db.saveCover]).
File? _coverFile(Directory files, int novelId, String? name) =>
    name == null ? null : File('${files.path}/$novelId/$name');

class NovelRow {
  final int id;
  final String slug, title, coverUrl, latestUrl;
  final int pointerOrd;
  final double pointerOffset;
  final DateTime? checkedAt;
  final int unread;

  /// Total chapters and how many already have their text stored.
  final int total, downloaded;

  /// Cover image file, downloaded once; null until then.
  final File? cover;

  /// Notify about new chapters of this novel (the bell on the notifications
  /// screen).
  final bool notify;

  /// The novel's bell: 0 muted, 1 default, 2 priority (sound and highlight).
  final int notifyLevel;

  /// The chapter at the reading point already has its text stored (reading can
  /// continue offline).
  final bool currentDownloaded;

  /// Shelf (category) the novel is on: Reading, Planned, Finished or a custom
  /// one.
  final String shelf;

  /// Id of the source the novel comes from.
  final String source;

  /// Author, status ("OnGoing", "Completed") and synopsis, as the site gives
  /// them.
  final String author, status, synopsis;
  final Map<String, String> lockedChapters;

  /// The novel's address on the site; empty if the source doesn't provide it.
  final String url;

  /// False = preview: opened from search, not added yet. It shows up in no
  /// listing and goes away when its page is closed.
  final bool inLibrary;

  /// The pointer's chapter was read to the end. Opened and dropped halfway
  /// doesn't count as read: it stays among the unread ones.
  final bool pointerDone;

  /// Title of the pointer's chapter (empty when there is none yet), for
  /// [chapterNo] and [chapterName].
  final String pointerTitle;

  /// Title of the newest chapter in the list.
  final String latestTitle;

  /// Chapters that arrived in a check and haven't been opened yet, and when
  /// the newest chapter arrived (null: it was there when the novel was added).
  final int fresh;
  final DateTime? lastAdded;

  /// Release date of the newest chapter, when supplied by the source.
  final DateTime? latestPublished;

  /// Where you stopped in the pointer's chapter: "38%", "Read" or empty if
  /// you haven't started yet (or if the stored position is an old one, in
  /// pixels).
  String get stoppedAt => pointerOrd == 0
      ? ''
      : pointerDone
      ? t('Read')
      : pointerOffset > 0 && pointerOffset <= 1
      ? '${(pointerOffset * 100).round()}%'
      : '';

  /// How far chapter [c] has been read, from 0 to 1 (1 = to the end). A
  /// chapter opened in the reader keeps its own; the others go by the reading
  /// point: read before it, unread after it.
  double progressOf(ChapterRow c) =>
      c.progress ??
      (c.ord < pointerOrd || (c.ord == pointerOrd && pointerDone)
          ? 1
          : c.ord == pointerOrd && pointerOffset <= 1
          ? pointerOffset
          : 0);

  /// Has chapter [c] been read to the end?
  bool isRead(ChapterRow c) => progressOf(c) >= 1;

  /// [files] is the database's folder of files ([Db.files]).
  NovelRow.fromMap(Map<String, Object?> m, Directory files)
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
      cover = _coverFile(files, m['id'] as int, m['cover_file'] as String?),
      notify = m['notify'] != 0,
      notifyLevel = (m['notify'] as int?) ?? 1,
      currentDownloaded = m['current_downloaded'] == 1,
      shelf = (m['shelf'] as String?) ?? readingShelf,
      pointerDone = m['pointer_done'] != 0,
      pointerTitle = (m['pointer_title'] as String?) ?? '',
      latestTitle = (m['latest_title'] as String?) ?? '',
      fresh = (m['fresh'] as int?) ?? 0,
      latestPublished = m['latest_published'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(m['latest_published'] as int),
      lastAdded = m['last_added'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(m['last_added'] as int),
      author = (m['author'] as String?) ?? '',
      status = (m['status'] as String?) ?? '',
      synopsis = (m['synopsis'] as String?) ?? '',
      lockedChapters = switch (m['locked_chapters']) {
        null || '{}' => const {},
        final String json => Map<String, String>.from(jsonDecode(json) as Map),
        _ => const {},
      },
      url = (m['url'] as String?) ?? '',
      inLibrary = m['in_library'] != 0,
      source = (m['source'] as String?) ?? legacySourceId;
}

class ChapterRow {
  final int id, novelId, ord;
  final String title, url;
  final String? content;

  /// Translation of the text, once it has been made.
  final String? translated;

  /// The text is already stored (also set in the listing, which doesn't carry
  /// the text).
  final bool downloaded;

  /// When the app saw the chapter arrive in a check; null for those that
  /// already existed when the novel was added (the site gives no dates).
  final DateTime? addedAt;

  /// When the chapter came out, according to the source. Some sites only say
  /// it on the chapter's own page: then it is known after opening or
  /// downloading the chapter.
  final DateTime? publishedAt;

  /// Bookmarked by the owner, to find later.
  final bool bookmarked;

  /// Where the reader left this chapter, 0 to 1 (1 = read to the end); null
  /// when it goes by the novel's reading point ([NovelRow.progressOf]).
  final double? progress;

  ChapterRow.fromMap(Map<String, Object?> m)
    : id = m['id'] as int,
      novelId = m['novel_id'] as int,
      ord = m['ord'] as int,
      title = m['title'] as String,
      url = m['url'] as String,
      content = m['content'] as String?,
      translated = m['translated'] as String?,
      downloaded = m['downloaded'] == 1 || m['content'] != null,
      // (content comes from the file: Db.chapter is what reads it)
      addedAt = m['added_at'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(m['added_at'] as int),
      publishedAt = m['published_at'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(m['published_at'] as int),
      bookmarked = m['bookmarked'] == 1,
      progress = (m['progress'] as num?)?.toDouble();

  /// What the chapter is called on screen: see [chapterName].
  String get name => chapterName(ord, title);
}

/// A number that names the chapter: after a chapter word ("Chapter 449",
/// "Cap. 10.5", "第3话") or opening the title ("12 - The Gate").
final _chapterNo = RegExp(
  r'(?<!\p{L})(?:chapter|chap|ch|episode|ep|cap[íi]tulo|cap|глава)\.?\s*(\d+(?:\.\d+)?)'
  r'|第\s*(\d+(?:\.\d+)?)|^\s*(\d+(?:\.\d+)?)(?!\d)',
  caseSensitive: false,
  unicode: true,
);

/// The chapter's number as its source writes it in [title] ("449", "10.5"),
/// or null when the title carries none.
String? chapterNumber(String title) {
  final m = _chapterNo.firstMatch(title);
  return m == null ? null : m.group(1) ?? m.group(2) ?? m.group(3);
}

/// What a chapter is called on screen. The source's title wins when it carries
/// its own number: [ord] is the chapter's place in the list, which drifts from
/// the site's numbering after a prologue or a "10.5", so it only fills in for
/// titles without one.
String chapterName(int ord, String title) {
  final clean = title.trim();
  if (clean.isEmpty) return t('Ch. {n}', {'n': ord});
  return chapterNumber(clean) != null
      ? clean
      : '${t('Ch. {n}', {'n': ord})} · $clean';
}

/// The chapter's number for short labels ("Continue · ch. 449"): the one in
/// its title, else its place in the list.
String chapterNo(int ord, String title) => chapterNumber(title) ?? '$ord';

/// An item in the notification center.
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

// No index: the table keeps only 90 days of events, small enough to scan for
// the listing by date and the cleanup of old ones.
const _eventsTable = '''
CREATE TABLE events(id INTEGER PRIMARY KEY, novel_id INTEGER, kind TEXT NOT NULL,
  title TEXT NOT NULL, body TEXT NOT NULL, created_at INTEGER NOT NULL,
  read INTEGER NOT NULL DEFAULT 0)''';

/// An error or warning log entry (screen 50).
class LogRow {
  final DateTime at;
  final String level, source, message;
  const LogRow(this.at, this.level, this.source, this.message);
}

const _logsTable = '''
CREATE TABLE logs(id INTEGER PRIMARY KEY, at INTEGER NOT NULL, level TEXT NOT NULL,
  source TEXT NOT NULL, message TEXT NOT NULL)''';
const _logsIndex = 'CREATE INDEX logs_at ON logs(at)';

/// Installed sources; `position` is the priority. `script` was NULL for the
/// source the app used to carry (gone since version 17).
const _sourcesTable = '''
CREATE TABLE sources(id TEXT PRIMARY KEY, name TEXT NOT NULL, lang TEXT NOT NULL,
  origins TEXT NOT NULL, version INTEGER NOT NULL, script TEXT, sha256 TEXT,
  repo_url TEXT, enabled INTEGER NOT NULL DEFAULT 1, position INTEGER NOT NULL DEFAULT 0)''';

/// Version 11: the novel's address on the site (for "Copy the novel link"), which
/// script sources provide and which can't be built from the slug.
const _v11 = "ALTER TABLE novels ADD COLUMN url TEXT NOT NULL DEFAULT ''";

/// Version 12: novel opened from search without being in the library
/// (preview). Everything that already existed belongs to the library.
const _v12 =
    'ALTER TABLE novels ADD COLUMN in_library INTEGER NOT NULL DEFAULT 1';

/// Version 13: the chapter's release date, when the source provides it.
const _v13 = 'ALTER TABLE chapters ADD COLUMN published_at INTEGER';

/// Version 14: chapter bookmarked by the owner.
const _v14 =
    'ALTER TABLE chapters ADD COLUMN bookmarked INTEGER NOT NULL DEFAULT 0';

/// Version 15: the chapters' text leaves the database and goes to compressed
/// files. `size` and `tsize` are the on-disk bytes of the original and of the
/// translation; `size` NULL = chapter not downloaded. The old `content` and
/// `translated` columns stay, empty, only so the move can be done gradually.
Future<void> _v15(DatabaseExecutor db) async {
  await db.execute('ALTER TABLE chapters ADD COLUMN size INTEGER');
  await db.execute('ALTER TABLE chapters ADD COLUMN tsize INTEGER');
}

/// Version 18: how far each chapter was read. NULL = by the reading point,
/// which is what every chapter had until now. The index serves the unread
/// count, which looks for chapters left unfinished before the reading point.
Future<void> _v18(DatabaseExecutor db) async {
  await db.execute('ALTER TABLE chapters ADD COLUMN progress REAL');
  await db.execute(
    'CREATE INDEX chapters_unfinished ON chapters(novel_id, ord) '
    'WHERE progress < 1',
  );
}

/// Version 19: the library counts each novel's downloaded and read chapters
/// on every return to it; with thousands of chapters per novel, reading every
/// row for that took a while. These indexes hold only those rows, so the
/// counts come from them alone.
Future<void> _v19(DatabaseExecutor db) async {
  await db.execute(
    'CREATE INDEX chapters_downloaded ON chapters(novel_id) '
    'WHERE size IS NOT NULL',
  );
  await db.execute(
    'CREATE INDEX chapters_read ON chapters(novel_id, ord) '
    'WHERE progress >= 1',
  );
}

/// Version 20: Home's "Latest chapters" counts, per novel, the chapters that
/// arrived in a check and haven't been opened; this index holds only those
/// rows, so the count doesn't read every chapter after the reading point.
Future<void> _v20(DatabaseExecutor db) => db.execute(
  'CREATE INDEX chapters_fresh ON chapters(novel_id, ord) '
  'WHERE added_at IS NOT NULL AND progress IS NULL',
);

/// Version 21: covers leave the database for files next to the chapters
/// (see [Db.saveCover]); the bytes already stored move when the app opens
/// ([Db._moveCoversToFiles]). The old `cover` column stays, empty: Android
/// 11's SQLite can't drop a column.
Future<void> _v21(DatabaseExecutor db) =>
    db.execute('ALTER TABLE novels ADD COLUMN cover_file TEXT');

/// Leaves out the chapters opened and left unfinished: the "read" ones are
/// those before the reading point that weren't.
const _notUnfinished = 'AND (progress IS NULL OR progress >= 1)';

/// Whether a chapter counts as read, as SQL over its `ord` and `progress`:
/// [NovelRow.isRead]'s rule, for every query that asks it (test/db_test.dart
/// checks they agree). [po], [pd] and [pf] name the novel's pointer_ord,
/// pointer_done and pointer_offset in the query. The unread count in
/// [Db._novelCols] is written apart, to count by index ranges.
String _isRead(String po, String pd, String pf) =>
    'CASE WHEN progress IS NULL '
    'THEN ord < $po OR (ord = $po AND ($pd = 1 OR $pf = 1)) '
    'ELSE progress >= 1 END';

/// The settings "Reset settings" keeps: what isn't a setting (categories,
/// lock and privacy, profile name, onboarding seen, last backup, the version
/// seen, a finished migration) and what the app applies only once (language
/// and launcher icon), which would otherwise stay on while the screens show
/// the default. Every key is either here or in the reset list of
/// test/settings_keys_test.dart.
const keptOnReset = [
  'text_in_files',
  'shelves',
  'hidden_shelves',
  'lock_enabled',
  'lock_bio',
  'lock_after',
  'hide_in_recents',
  'always_anonymous',
  'profile_name',
  'onboarded',
  'last_backup',
  'seen_version',
  'app_lang',
  'app_icon',
];

/// Stored values that were Portuguese words until version 15, and their
/// English replacements.
const _renamedShelves = {
  'Lendo': readingShelf,
  'Planejo': plannedShelf,
  'Concluídos': finishedShelf,
};
const _renamedSettings = {
  'reader_theme': {'Claro': 'Light', 'Sépia': 'Sepia', 'Escuro': 'Dark'},
  'app_accent': {'Âmbar': 'Amber', 'Azul': 'Blue', 'Lavanda': 'Lavender'},
  'app_icon': {'Marcador': 'Bookmark'},
};

/// Renames categories ([names]: old name → new name, or null to delete it) in
/// every place that stores a category name: the novels, the owner's list,
/// "add new novels to" and the lists of hidden and downloaded categories. A
/// deleted one sends its novels and "add new novels to" back to Reading and
/// leaves the lists. A new setting that names a category is rewritten here
/// too, and goes in the rename test in test/db_test.dart.
Future<void> _renameShelves(
  DatabaseExecutor db,
  Map<String, String?> names,
) async {
  for (final MapEntry(key: from, value: to) in names.entries) {
    await db.update(
      'novels',
      {'shelf': to ?? readingShelf},
      where: 'shelf = ?',
      whereArgs: [from],
    );
    await db.update(
      'settings',
      {'value': to ?? readingShelf},
      where: "key = 'add_shelf' AND value = ?",
      whereArgs: [from],
    );
  }
  // Lists of shelf names stored as JSON.
  final lists = await db.query(
    'settings',
    where: "key IN ('shelves', 'hidden_shelves', 'dl_new_shelves')",
  );
  for (final row in lists) {
    final Object? stored;
    try {
      stored = jsonDecode(row['value'] as String);
    } on FormatException {
      continue; // corrupted setting: the reader of it already ignores it
    }
    if (stored is! List) continue;
    await db.update(
      'settings',
      {
        'value': jsonEncode([
          for (final n in stored)
            if (names.containsKey(n)) ?names[n] else n, // null: deleted
        ]),
      },
      where: 'key = ?',
      whereArgs: [row['key']],
    );
  }
}

/// Version 16: the values stored in Portuguese (fixed shelves, log levels,
/// theme, accent and icon names, the file "repository") become the English
/// ones the code uses. Only updates rows that hold an old value, so it is
/// also run after restoring a backup made before this version. No index
/// serves `shelf`, `level` or `repo_url`: the three tables are small (the
/// owner's library, 500 log rows, the installed sources) and this runs once.
Future<void> _v16(DatabaseExecutor db) async {
  await _renameShelves(db, _renamedShelves);
  for (final e in const {'ERRO': logError, 'AVISO': logWarning}.entries) {
    await db.update(
      'logs',
      {'level': e.value},
      where: 'level = ?',
      whereArgs: [e.key],
    );
  }
  await db.update(
    'sources',
    {'repo_url': 'file'},
    where: 'repo_url = ?',
    whereArgs: ['arquivo'],
  );
  for (final s in _renamedSettings.entries) {
    for (final e in s.value.entries) {
      final changed = await db.update(
        'settings',
        {'value': e.value},
        where: 'key = ? AND value = ?',
        whereArgs: [s.key, e.key],
      );
      // The launcher icon is an Android component with the old name: the app
      // has to enable the renamed one (see reapplyIconKey in main.dart).
      if (changed > 0 && s.key == 'app_icon') {
        await db.insert('settings', {
          'key': reapplyIconKey,
          'value': '1',
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    }
  }
}

/// Set by version 16 when the chosen launcher icon was renamed.
const reapplyIconKey = 'reapply_icon';

/// The folder of the chapter files, next to the database. It was called
/// `.capitulos` until version 15: the first open after that renames it.
Future<Directory> _chaptersDir(String where) async {
  final dir = Directory('$where.chapters'), old = Directory('$where.capitulos');
  if (await old.exists() && !await dir.exists()) {
    try {
      await old.rename(dir.path);
    } on FileSystemException {
      // The other isolate (screen or background check) renamed it first.
    }
  }
  return dir;
}

const _novelColumns =
    'id, slug, title, cover_url, latest_url, pointer_ord, pointer_offset, '
    'checked_at, cover, notify, shelf, pointer_done, author, status, synopsis';

/// Version 10: sources. Each novel now says which source it came from, and
/// uniqueness changes from `slug` to `(source, slug)`. In SQLite that requires
/// recreating the table; the ids don't change, so chapters, history and
/// notifications keep pointing to the right novel.
Future<void> _v10(DatabaseExecutor db) async {
  await db.execute(_sourcesTable);
  // `source` comes first in the UNIQUE: it's the index serving
  // WHERE source = ?.
  await db.execute('''
CREATE TABLE novels_new(id INTEGER PRIMARY KEY,
  source TEXT NOT NULL DEFAULT 'freewebnovel', slug TEXT NOT NULL, title TEXT NOT NULL,
  cover_url TEXT NOT NULL, latest_url TEXT NOT NULL, pointer_ord INTEGER NOT NULL DEFAULT 0,
  pointer_offset REAL NOT NULL DEFAULT 0, checked_at INTEGER, cover BLOB,
  notify INTEGER NOT NULL DEFAULT 1, shelf TEXT NOT NULL DEFAULT 'Lendo',
  pointer_done INTEGER NOT NULL DEFAULT 1, author TEXT NOT NULL DEFAULT '',
  status TEXT NOT NULL DEFAULT '', synopsis TEXT NOT NULL DEFAULT '',
  UNIQUE(source, slug))''');
  // No WHERE on purpose: it copies the whole table, just once, when the app
  // is updated. Every old novel gets the DEFAULT source ([legacySourceId]).
  await db.execute(
    'INSERT INTO novels_new($_novelColumns) SELECT $_novelColumns FROM novels',
  );
  await db.execute('DROP TABLE novels');
  await db.execute('ALTER TABLE novels_new RENAME TO novels');
}

/// An installed source (without the script, which is only read to run it).
/// A row with unreadable origins must not keep the app from opening: it ends
/// up with no origins, and the source simply isn't built.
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

  /// The languages the source offers. Usually one; a site in several
  /// languages lists them all ([lang] holds them separated by commas) and
  /// becomes one source per language, see [sourceIdFor].
  List<String> get langs => [
    for (final l in lang.split(','))
      if (l.trim().isNotEmpty) l.trim(),
  ];

  /// The id of this source in language [l]: the row's own id when it has a
  /// single language (so nothing changes for those), and the id plus the
  /// language otherwise ("someone/site-en"). The short code is used
  /// ("pt" for "pt-BR") unless two of the languages share it.
  String sourceIdFor(String l) {
    final all = langs;
    if (all.length < 2) return id;
    String short(String x) => x.split(RegExp('[-_]')).first.toLowerCase();
    final shared = all.where((x) => short(x) == short(l)).length > 1;
    return '$id-${shared ? l.toLowerCase() : short(l)}';
  }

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
      enabled = m['enabled'] != 0;
}

/// Version 9: data from the novel's page and when each new chapter arrived.
Future<void> _v9(DatabaseExecutor db) async {
  for (final column in const ['author', 'status', 'synopsis']) {
    await db.execute(
      "ALTER TABLE novels ADD COLUMN $column TEXT NOT NULL DEFAULT ''",
    );
  }
  await db.execute('ALTER TABLE chapters ADD COLUMN added_at INTEGER');
}

/// A reading recorded in the history.
class HistoryRow {
  final int id, novelId, ord;
  final String title, novelTitle, coverUrl, source;
  final File? cover;
  final DateTime readAt;

  /// "finished", "38%" or empty: how far this chapter was read.
  final String progress;

  HistoryRow.fromMap(Map<String, Object?> m, Directory files)
    : id = m['id'] as int,
      novelId = m['novel_id'] as int,
      ord = m['ord'] as int,
      title = m['title'] as String,
      novelTitle = m['novel_title'] as String,
      coverUrl = m['cover_url'] as String,
      source = (m['source'] as String?) ?? '',
      cover = _coverFile(
        files,
        m['novel_id'] as int,
        m['cover_file'] as String?,
      ),
      readAt = DateTime.fromMillisecondsSinceEpoch(m['read_at'] as int),
      progress = (m['progress'] as String?) ?? '';
}

// UNIQUE(novel_id, ord): rereading the same chapter updates the row instead
// of duplicating it.
const _historyTable = '''
CREATE TABLE history(id INTEGER PRIMARY KEY, novel_id INTEGER NOT NULL, ord INTEGER NOT NULL,
  title TEXT NOT NULL, read_at INTEGER NOT NULL, UNIQUE(novel_id, ord))''';

typedef RankedBook = ({
  int id,
  String title,
  String coverUrl,
  File? cover,
  String source,
  int chapters,
});

typedef ReadingStats = ({
  int books,
  int chapters,
  int finished,
  Map<String, int> days,
  List<RankedBook> top,
});

typedef BackupSummary = ({
  int added,
  int existing,
  int chapters,
  int settings,
  List<String> sources,
});

class Db {
  final Database _db;

  /// Folder of the downloaded chapters: `<novel>/<chapter>.gz` (original) and
  /// `<chapter>.pt.gz` (translation), UTF-8 text compressed with gzip.
  final Directory files;
  Db._(this._db, this.files);

  File _text(int novelId, int chapterId, {bool translated = false}) =>
      File('${files.path}/$novelId/$chapterId${translated ? '.pt' : ''}.gz');

  /// Where the pictures of a downloaded chapter of pictures live, one file
  /// per page ("0", "1"…). Its text file holds the page count.
  Directory _pages(int novelId, int chapterId) =>
      Directory('${files.path}/$novelId/$chapterId');

  /// Writes [text] compressed and returns the bytes on disk.
  static Future<int> _write(File file, String text) async {
    await file.parent.create(recursive: true);
    final bytes = gzip.encode(utf8.encode(text));
    await file.writeAsBytes(bytes, flush: true);
    return bytes.length;
  }

  /// Null if the file doesn't exist or can't be read.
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
      final pages = _pages(r['novel_id'] as int, r['id'] as int);
      if (pages.existsSync()) await pages.delete(recursive: true);
    }
  }

  Future<void> _dropNovel(int novelId) async {
    final dir = Directory('${files.path}/$novelId');
    if (dir.existsSync()) await dir.delete(recursive: true);
  }

  /// How many chapters still have text inside the database (0 after the move).
  Future<int> textStillInDatabase() async {
    final rows = await _db.rawQuery(
      'SELECT COUNT(*) AS n FROM chapters WHERE content IS NOT NULL',
    );
    return rows.first['n'] as int;
  }

  /// Moves to files the text that is still in the database (for those
  /// updating the app). Gradual and resumable: each chapter only loses its
  /// text in the database after the file has been written.
  Future<void> _moveTextToFiles() async {
    const doneKey = 'text_in_files';
    if (await getSetting(doneKey) == '1') return;
    var moved = 0;
    while (true) {
      // No index on content: scans chapters, only once in the database's life.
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
    await setSetting(doneKey, '1');
    // The database only gives the space back to the system once compacted.
    if (moved > 0) await _db.execute('VACUUM');
  }

  /// Moves to files the covers still inside the database (version 21), one
  /// row at a time; a row only loses its cover after the file is written. A
  /// cover too big for Android to read back (it failed every library listing)
  /// is dropped instead: the Library downloads it again. Finds nothing to do
  /// once they're all out.
  Future<void> _moveCoversToFiles() async {
    // Android reads a row through a 2 MB window, shared with the row's other
    // columns. LENGTH runs inside SQLite: these rows never cross that window.
    await _db.update(
      'novels',
      {'cover': null},
      where: 'LENGTH(cover) > ?',
      whereArgs: [1536 * 1024],
    );
    final ids = [
      for (final r in await _db.query(
        'novels',
        columns: ['id'],
        where: 'cover IS NOT NULL',
      ))
        r['id'] as int,
    ];
    for (final id in ids) {
      final rows = await _db.query(
        'novels',
        columns: ['cover'],
        where: 'id = ?',
        whereArgs: [id],
      );
      if (rows.firstOrNull?['cover'] case final Uint8List bytes) {
        await saveCover(id, bytes);
      }
      await _db.update(
        'novels',
        {'cover': null},
        where: 'id = ?',
        whereArgs: [id],
      );
    }
    // The database only gives the space back to the system once compacted.
    if (ids.isNotEmpty) await _db.execute('VACUUM');
  }

  /// [files] is the chapters folder; by default it sits next to the database
  /// (and in a temporary folder when the database is in memory, in tests).
  static Future<Db> open({
    String? path,
    DatabaseFactory? factory,
    Directory? files,
  }) async {
    final f = factory ?? databaseFactory;
    final where = path ?? p.join(await f.getDatabasesPath(), 'shoko.db');
    files ??= where == inMemoryDatabasePath
        ? await Directory.systemTemp.createTemp('shoko-chapters')
        : await _chaptersDir(where);
    final db = await f.openDatabase(
      where,
      options: OpenDatabaseOptions(
        version: 23,
        // The UI and the daily task open the same file; with a single instance,
        // one's close() would close the other's connection.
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
            // Existing users: the pointer's chapter used to count as read.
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
          if (from < 16) await _v16(db);
          // Version 17: the app no longer carries a source of its own. The row
          // of the one it had (the only one without a script) goes; its
          // novels stay, and work again once a source with that id is
          // installed.
          if (from < 17) {
            await db.execute('DELETE FROM sources WHERE script IS NULL');
          }
          if (from < 18) await _v18(db);
          if (from < 19) await _v19(db);
          if (from < 20) await _v20(db);
          if (from < 21) await _v21(db);
          if (from < 22) await db.execute(_glossaryTable);
          if (from < 23) await db.execute(_v23);
        },
        onCreate: (db, _) async {
          await db.execute('''
CREATE TABLE novels(id INTEGER PRIMARY KEY, slug TEXT NOT NULL UNIQUE, title TEXT NOT NULL,
  cover_url TEXT NOT NULL, latest_url TEXT NOT NULL, pointer_ord INTEGER NOT NULL DEFAULT 0,
  pointer_offset REAL NOT NULL DEFAULT 0, checked_at INTEGER, cover BLOB,
  notify INTEGER NOT NULL DEFAULT 1, shelf TEXT NOT NULL DEFAULT 'Lendo',
  pointer_done INTEGER NOT NULL DEFAULT 1)''');
          // The two UNIQUEs are the indexes serving every WHERE novel_id = ?.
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
          await _v16(db);
          await _v18(db);
          await _v19(db);
          await _v20(db);
          await _v21(db);
          await db.execute(_glossaryTable);
          await db.execute(_v23);
        },
      ),
    );
    final opened = Db._(db, files);
    try {
      await opened._moveTextToFiles();
      await opened._moveCoversToFiles();
    } on Object catch (e) {
      // Disk full, for example: the app opens anyway; what wasn't moved stays
      // in the database and the move resumes the next time the app opens.
      await opened.addLog(
        logError,
        t('Storage'),
        t('move to files: {e}', {'e': e}),
      );
    }
    return opened;
  }

  Future<void> close() => _db.close();

  static const _novelCols = '''
n.*, (SELECT COUNT(*) FROM chapters c WHERE c.novel_id = n.id AND c.ord > n.pointer_ord)
    - (SELECT COUNT(*) FROM chapters c WHERE c.novel_id = n.id AND c.ord > n.pointer_ord
      AND c.progress >= 1)
    + (SELECT COUNT(*) FROM chapters c WHERE c.novel_id = n.id AND c.ord = n.pointer_ord
      AND CASE WHEN c.progress IS NULL THEN NOT (n.pointer_done = 1 OR n.pointer_offset = 1)
        ELSE c.progress < 1 END)
    + (SELECT COUNT(*) FROM chapters c WHERE c.novel_id = n.id AND c.ord < n.pointer_ord
      AND c.progress < 1) AS unread,
  (SELECT COUNT(*) FROM chapters c WHERE c.novel_id = n.id) AS total,
  (SELECT COUNT(*) FROM chapters c WHERE c.novel_id = n.id AND c.size IS NOT NULL) AS downloaded,
  EXISTS(SELECT 1 FROM chapters c WHERE c.novel_id = n.id AND c.ord = MAX(n.pointer_ord, 1)
    AND c.size IS NOT NULL) AS current_downloaded,
  (SELECT c.title FROM chapters c WHERE c.novel_id = n.id AND c.ord = n.pointer_ord)
    AS pointer_title,
  last.title AS latest_title, last.added_at AS last_added,
  last.published_at AS latest_published,
  (SELECT COUNT(*) FROM chapters c WHERE c.novel_id = n.id AND c.ord > n.pointer_ord
    AND c.added_at IS NOT NULL AND c.progress IS NULL) AS fresh''';

  // Fetch the latest chapter once, including for novels with no chapters yet.
  static const _novelSelect =
      '''
SELECT $_novelCols FROM novels n LEFT JOIN chapters last ON last.id =
  (SELECT c.id FROM chapters c WHERE c.novel_id = n.id ORDER BY c.ord DESC LIMIT 1)''';

  /// Inserts the novel and its chapters. Slug already exists: returns the id
  /// without changing anything.
  Future<int> addNovel(
    NovelInfo info,
    List<ChapterRef> chapters,
    DateTime now, {
    String source = legacySourceId,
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
      'locked_chapters': jsonEncode(info.lockedChapters),
      'url': info.url,
      'in_library': inLibrary ? 1 : 0,
      'shelf': readingShelf, // explicit: old databases default to 'Lendo'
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
    // One read and one write for the whole list: a query and an insert per
    // chapter took seconds on a novel with thousands of them.
    final known = {
      for (final row in await tx.query(
        'chapters',
        columns: ['url'],
        where: 'novel_id = ?',
        whereArgs: [novelId],
      ))
        row['url'] as String,
    };
    // In batches of 1,000: one batch of 20,000 rows is packed for the
    // database in one go, a long pause for the screen.
    var batch = tx.batch();
    var ord = lastOrd, inserted = 0;
    for (final r in refs) {
      if (!known.add(r.url)) continue; // already stored, or repeated in refs
      batch.insert('chapters', {
        'novel_id': novelId,
        'ord': ++ord,
        'title': r.title,
        'url': r.url,
        'published_at': r.date?.millisecondsSinceEpoch,
      });
      if (++inserted % 1000 == 0) {
        await batch.commit(noResult: true);
        batch = tx.batch();
      }
    }
    await batch.commit(noResult: true);
    return inserted;
  }

  /// Stores [refs] as chapters number [first] onwards, each in its own place.
  /// It only reads the chapters in those places, not the whole novel: this
  /// runs once per piece of a list that can have thousands of chapters.
  ///
  /// [correct]: [refs] is what the source really has, so it replaces a title or
  /// a link stored from a guess. Without it, [refs] only fills empty places.
  Future<void> _placeChapters(
    Transaction tx,
    int novelId,
    List<ChapterRef> refs,
    int first, {
    required bool correct,
  }) async {
    final end = first + refs.length;
    final there = {
      for (final row in await tx.query(
        'chapters',
        columns: [
          'id',
          'novel_id',
          'ord',
          'url',
          'title',
          'added_at',
          'bookmarked',
          'progress',
          'size',
        ],
        where: 'novel_id = ? AND ord >= ? AND ord < ?',
        whereArgs: [novelId, first, end],
      ))
        row['ord'] as int: row,
    };
    // Rows whose downloaded files no longer belong to them.
    final stale = <Map<String, Object?>>[];
    if (correct) {
      // A link this piece places that is stored outside it: that row gives
      // way below, and its files go with it.
      final moving = [
        for (final (i, r) in refs.indexed)
          if (there[first + i]?['url'] != r.url) r.url,
      ];
      for (final part in _chunks(moving)) {
        stale.addAll(
          await tx.query(
            'chapters',
            columns: ['id', 'novel_id'],
            where:
                'novel_id = ? AND (ord < ? OR ord >= ?) '
                'AND url IN (${_marks(part)})',
            whereArgs: [novelId, first, end, ...part],
          ),
        );
      }
    }
    final batch = tx.batch();
    for (final (i, r) in refs.indexed) {
      final ord = first + i;
      final had = there[ord];
      if (had == null || (correct && had['url'] != r.url)) {
        // An empty place, or one holding a guessed link that was wrong. The
        // same link stored under another number gives way to the real list;
        // a guess leaves it alone. A corrected place keeps its row's id, and
        // so its progress and bookmark (also when giving its link away to an
        // earlier place deleted it); the text downloaded from the wrong link
        // goes. (No UPSERT: Android before 11 has an older SQLite.)
        batch.insert(
          'chapters',
          {
            if (had != null)
              for (final k in const [
                'id',
                'added_at',
                'bookmarked',
                'progress',
              ])
                k: had[k],
            'novel_id': novelId,
            'ord': ord,
            'title': r.title,
            'url': r.url,
            'published_at': r.date?.millisecondsSinceEpoch,
          },
          conflictAlgorithm: correct
              ? ConflictAlgorithm.replace
              : ConflictAlgorithm.ignore,
        );
        if (had?['size'] != null) stale.add(had!);
      } else if (correct && had['title'] != r.title) {
        batch.update(
          'chapters',
          {'title': r.title},
          where: 'novel_id = ? AND ord = ?',
          whereArgs: [novelId, ord],
        );
      }
    }
    await batch.commit(noResult: true);
    await _drop(stale);
  }

  Future<bool> inLibrary(int id) async => (await _db.rawQuery(
    'SELECT 1 FROM novels WHERE id = ? AND in_library = 1',
    [id],
  )).isNotEmpty;

  Future<List<NovelRow>> novels() async {
    // A single user's whole library. No index on in_library: the table has a few hundred rows at most and
    // nearly all are in the library; an index wouldn't filter anything.
    final rows = await _db.rawQuery(
      '$_novelSelect WHERE n.in_library = 1 '
      'ORDER BY n.title',
    );
    return rows.map((m) => NovelRow.fromMap(m, files)).toList();
  }

  /// Switches the source of novel [id]: the chapter list becomes the new
  /// source's; category, notifications, history and reading point stay (the
  /// point, by chapter position, moving back if the new source has fewer). The
  /// downloaded text and the cover belonged to the old source and are dropped.
  ///
  /// Throws [StateError] if the target is already another stored novel.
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
        throw StateError(
          t('this novel, from this source, is already in the library'),
        );
      }
      await tx.delete('chapters', where: 'novel_id = ?', whereArgs: [id]);
      final count = await _insertChapters(tx, id, chapters, 0);
      await tx.rawUpdate(
        '''
UPDATE novels SET source = ?, slug = ?, title = ?, cover_url = ?, cover = NULL,
  latest_url = ?, url = ?, author = ?, status = ?, synopsis = ?, locked_chapters = ?,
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
          jsonEncode(info.lockedChapters),
          count,
          count,
          id,
        ],
      );
    });
    await _dropNovel(id);
  }

  /// Another novel in the library with the same title as [id] (the same novel
  /// from another source, almost always). Null if there is none.
  Future<NovelRow?> duplicateOf(int id) async {
    // ponytail: compares the title ignoring case and surrounding spaces;
    // SQLite's LOWER only handles ASCII. A title spelled differently across
    // sources slips through.
    final rows = await _db.rawQuery(
      '''
$_novelSelect
WHERE n.in_library = 1 AND n.id != ?
  AND LOWER(TRIM(n.title)) = (SELECT LOWER(TRIM(title)) FROM novels WHERE id = ?)
LIMIT 1''',
      [id, id],
    );
    return rows.isEmpty ? null : NovelRow.fromMap(rows.first, files);
  }

  /// The preview becomes a library novel; what was already read in it stays.
  Future<void> addToLibrary(int id) =>
      _db.update('novels', {'in_library': 1}, where: 'id = ?', whereArgs: [id]);

  /// Takes a novel out of the library but keeps it as a preview, so its open
  /// page still works: the chapter list and the cover stay; progress,
  /// downloads, history and glossary go. Not for imported books: their files
  /// are the only copy, so there would be nothing left to read.
  Future<void> removeFromLibrary(int id) async {
    await _db.transaction((tx) async {
      for (final table in const ['history', 'events', 'glossary']) {
        await tx.delete(table, where: 'novel_id = ?', whereArgs: [id]);
      }
      await tx.update(
        'chapters',
        {
          'content': null,
          'translated': null,
          'size': null,
          'tsize': null,
          'progress': null,
          'added_at': null,
          'bookmarked': 0,
        },
        where: 'novel_id = ?',
        whereArgs: [id],
      );
      await tx.update(
        'novels',
        {
          'in_library': 0,
          'pointer_ord': 0,
          'pointer_offset': 0.0,
          'pointer_done': 1,
          'notify': 1,
          'shelf': readingShelf,
        },
        where: 'id = ?',
        whereArgs: [id],
      );
    });
    final dir = Directory('${files.path}/$id');
    if (!dir.existsSync()) return;
    final cover = (await novel(id))?.cover?.uri.pathSegments.last;
    await for (final f in dir.list()) {
      if (f.uri.pathSegments.lastWhere((s) => s.isNotEmpty) == cover) continue;
      await f.delete(recursive: true);
    }
  }

  /// Deletes the previews left behind (novel opened and not added), with
  /// chapters and history. Returns how many there were.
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
    final rows = await _db.rawQuery('$_novelSelect WHERE n.id = ?', [id]);
    return rows.isEmpty ? null : NovelRow.fromMap(rows.first, files);
  }

  Future<void> deleteNovel(int id) async {
    await _db.transaction((tx) async {
      await tx.delete('chapters', where: 'novel_id = ?', whereArgs: [id]);
      await tx.delete('history', where: 'novel_id = ?', whereArgs: [id]);
      await tx.delete('events', where: 'novel_id = ?', whereArgs: [id]);
      await tx.delete('glossary', where: 'novel_id = ?', whereArgs: [id]);
      await tx.delete('novels', where: 'id = ?', whereArgs: [id]);
    });
    await _dropNovel(id);
  }

  Future<Map<String, String>> translationGlossary(
    int novelId,
    String to,
  ) async {
    final rows = await _db.query(
      'glossary',
      columns: ['term', 'replacement'],
      where: 'novel_id = ? AND language = ?',
      whereArgs: [novelId, to],
      orderBy: 'term_key',
    );
    return {
      for (final row in rows)
        row['term'] as String: row['replacement'] as String,
    };
  }

  Future<void> saveGlossaryTerm(
    int novelId,
    String to,
    String term,
    String replacement, {
    String? previousTerm,
  }) async {
    term = term.trim();
    replacement = replacement.trim();
    if (term.isEmpty || replacement.isEmpty) {
      throw ArgumentError('Glossary terms and replacements must be nonempty');
    }
    await _db.transaction((tx) async {
      final novel = await tx.query(
        'novels',
        columns: ['id'],
        where: 'id = ?',
        whereArgs: [novelId],
      );
      if (novel.isEmpty) return;
      if (previousTerm != null &&
          previousTerm.toLowerCase() != term.toLowerCase()) {
        await _removeGlossaryTerm(tx, novelId, to, previousTerm);
      }
      await tx.insert('glossary', {
        'novel_id': novelId,
        'language': to,
        'term_key': term.toLowerCase(),
        'term': term,
        'replacement': replacement,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  static Future<void> _removeGlossaryTerm(
    DatabaseExecutor db,
    int novelId,
    String to,
    String term,
  ) => db.delete(
    'glossary',
    where: 'novel_id = ? AND language = ? AND term_key = ?',
    whereArgs: [novelId, to, term.trim().toLowerCase()],
  );

  Future<void> removeGlossaryTerm(int novelId, String to, String term) =>
      _removeGlossaryTerm(_db, novelId, to, term);

  /// Newest first, without the text (it can be large).
  Future<List<ChapterRow>> chapters(int novelId) async {
    final rows = await _db.query(
      'chapters',
      columns: _listColumns,
      where: 'novel_id = ?',
      whereArgs: [novelId],
      orderBy: 'ord DESC',
    );
    return rows.map(ChapterRow.fromMap).toList();
  }

  static const _listColumns = [
    'id',
    'novel_id',
    'ord',
    'title',
    'url',
    'added_at',
    'published_at',
    'bookmarked',
    'progress',
    'size IS NOT NULL AS downloaded',
  ];

  /// The newest chapter (the highest number), without its text; null when
  /// the novel has none.
  Future<ChapterRow?> latestChapter(int novelId) async {
    final rows = await _db.query(
      'chapters',
      columns: _listColumns,
      where: 'novel_id = ?',
      whereArgs: [novelId],
      orderBy: 'ord DESC',
      limit: 1,
    );
    return rows.isEmpty ? null : ChapterRow.fromMap(rows.first);
  }

  /// Chapters number [from] (inclusive) to [to] (exclusive), newest first:
  /// one piece of the list, without reading the rest.
  Future<List<ChapterRow>> chaptersBetween(
    int novelId,
    int from,
    int to,
  ) async {
    final rows = await _db.query(
      'chapters',
      columns: _listColumns,
      where: 'novel_id = ? AND ord >= ? AND ord < ?',
      whereArgs: [novelId, from, to],
      orderBy: 'ord DESC',
    );
    return rows.map(ChapterRow.fromMap).toList();
  }

  /// The chapters that list filter [filter] keeps (0 all, 1 unread,
  /// 2 downloaded, 3 favorites: the novel page's tabs), as the SQL after FROM
  /// and its arguments. Unread follows [NovelRow.isRead]: a chapter without
  /// its own progress goes by the reading point.
  static (String, List<Object?>) _kept(int novelId, int filter) => (
    'chapters, (SELECT pointer_ord AS po, pointer_done AS pd, '
        'pointer_offset AS pf FROM novels WHERE id = ?) '
        'WHERE novel_id = ? ${switch (filter) {
          1 => 'AND NOT (${_isRead('po', 'pd', 'pf')})',
          2 => 'AND size IS NOT NULL',
          3 => 'AND bookmarked = 1',
          _ => '',
        }}',
    [novelId, novelId],
  );

  /// How many chapters filter [filter] keeps (see [_kept]).
  Future<int> chapterCount(int novelId, {int filter = 0}) async {
    final (from, args) = _kept(novelId, filter);
    final rows = await _db.rawQuery('SELECT COUNT(*) AS n FROM $from', args);
    return rows.first['n'] as int;
  }

  /// [limit] chapters from position [offset] of the list that filter [filter]
  /// keeps, newest first or ([desc] false) oldest first: one page of a list
  /// too long to read whole.
  Future<List<ChapterRow>> chapterPage(
    int novelId, {
    int filter = 0,
    bool desc = true,
    required int offset,
    required int limit,
  }) async {
    final (from, args) = _kept(novelId, filter);
    final rows = await _db.rawQuery(
      'SELECT ${_listColumns.join(', ')} FROM $from '
      'ORDER BY ord ${desc ? 'DESC' : ''} LIMIT ? OFFSET ?',
      [...args, limit, offset],
    );
    return rows.map(ChapterRow.fromMap).toList();
  }

  /// Where chapter [ord] is in that list: how many chapters it keeps before
  /// it (also when [ord] itself is filtered out).
  Future<int> chapterPosition(
    int novelId,
    int ord, {
    int filter = 0,
    bool desc = true,
  }) async {
    final (from, args) = _kept(novelId, filter);
    final rows = await _db.rawQuery(
      'SELECT COUNT(*) AS n FROM $from AND ord ${desc ? '>' : '<'} ?',
      [...args, ord],
    );
    return rows.first['n'] as int;
  }

  /// (number, title) of up to [limit] chapters (null: all) from number [from]
  /// on, in reading order: what the gap detector needs, without the rest of
  /// each row.
  Future<List<(int, String)>> chapterTitles(
    int novelId, {
    required int from,
    int? limit = 500,
  }) async {
    final rows = await _db.query(
      'chapters',
      columns: ['ord', 'title'],
      where: 'novel_id = ? AND ord >= ?',
      whereArgs: [novelId, from],
      orderBy: 'ord',
      limit: limit,
    );
    return [for (final r in rows) (r['ord'] as int, r['title'] as String)];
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
      // The file vanished outside the app: back to "not downloaded".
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

  /// Chapters without text after [afterOrd], in order; with [ords], only the
  /// chosen ones.
  Future<List<ChapterRow>> chaptersToDownload(
    int novelId,
    int afterOrd,
    int limit, {
    Set<int>? ords,
  }) async {
    final rows = <Map<String, Object?>>[];
    // The chosen ones in order and in pieces: each piece's chapters all come
    // before the next piece's, so the pieces' rows add up already in order.
    for (final part
        in ords == null ? const [<int>[]] : _chunks(ords.toList()..sort())) {
      if (rows.length >= limit) break;
      rows.addAll(
        await _db.query(
          'chapters',
          columns: ['id', 'novel_id', 'ord', 'title', 'url'],
          where:
              'novel_id = ? AND ord > ? AND size IS NULL'
              '${ords == null ? '' : ' AND ord IN (${_marks(part)})'}',
          whereArgs: [novelId, afterOrd, ...part],
          orderBy: 'ord',
          limit: limit - rows.length,
        ),
      );
    }
    return rows.map(ChapterRow.fromMap).toList();
  }

  Future<void> setBookmarked(int novelId, List<int> ords, bool value) =>
      _db.transaction((tx) async {
        for (final part in _chunks(ords)) {
          await tx.update(
            'chapters',
            {'bookmarked': value ? 1 : 0},
            where: 'novel_id = ? AND ord IN (${_marks(part)})',
            whereArgs: [novelId, ...part],
          );
        }
      });

  /// Deletes the downloaded text (and the translation) of the chosen chapters.
  /// Returns how many had text.
  Future<int> clearContentOf(int novelId, List<int> ords) async {
    var cleared = 0;
    for (final part in _chunks(ords)) {
      cleared += await _clear(
        'novel_id = ? AND size IS NOT NULL AND ord IN (${_marks(part)})',
        [novelId, ...part],
      );
    }
    return cleared;
  }

  /// Deletes the files of the chapters matching [where] and marks them as not
  /// downloaded. Returns how many there were.
  Future<int> _clear(String where, List<Object?> args) async {
    final rows = await _db.query(
      'chapters',
      columns: ['id', 'novel_id'],
      // Imported files cannot be fetched again by the download queue.
      where:
          "($where) AND novel_id NOT IN (SELECT id FROM novels WHERE source IN ('local-book','local-cbz'))",
      whereArgs: args,
    );
    if (rows.isEmpty) return 0;
    await _drop(rows);
    for (final part in _chunks([for (final r in rows) r['id'] as int])) {
      await _db.update(
        'chapters',
        {'size': null, 'tsize': null},
        where: 'id IN (${_marks(part)})',
        whereArgs: part,
      );
    }
    return rows.length;
  }

  /// On-disk bytes of the stored chapters (original + translation) per novel.
  /// Scans the downloaded chapters of every novel: no index would help, and
  /// it is only called when the Downloads tab opens.
  Future<Map<int, int>> downloadSizes() async {
    final rows = await _db.rawQuery('''
SELECT novel_id, SUM(size + COALESCE(tsize, 0)) AS size
FROM chapters WHERE size IS NOT NULL GROUP BY novel_id''');
    return {for (final r in rows) r['novel_id'] as int: r['size'] as int};
  }

  /// Deletes the text of the chapters already read, except the last [keep]
  /// before the reading point (to go back a bit without downloading again).
  /// Returns how many.
  Future<int> clearReadContent(int novelId, {int keep = 3}) => _clear(
    'novel_id = ? AND size IS NOT NULL $_notUnfinished '
    'AND ord < (SELECT pointer_ord FROM novels WHERE id = ?) - ?',
    [novelId, novelId, keep],
  );

  // ---------------------------------------------------------------- backup

  /// Estimate of the encoded size, before reading any images into memory.
  Future<int> comicBackupBytes() async {
    final rows = await _db.rawQuery('''
      SELECT SUM(c.size) AS bytes FROM chapters c JOIN novels n ON n.id = c.novel_id
      WHERE n.in_library = 1 AND n.source = 'local-cbz'
    ''');
    return ((rows.single['bytes'] as int?) ?? 0) * 4 ~/ 3;
  }

  Future<List<String>> _exportPages(int novel, int chapter) async {
    final dir = _pages(novel, chapter);
    final count = int.parse((await _read(_text(novel, chapter))) ?? '');
    return [
      for (var i = 0; i < count; i++)
        base64Encode(await File('${dir.path}/$i').readAsBytes()),
    ];
  }

  /// Backup as a JSON map. The library (novels with their category and bell,
  /// chapter list and bookmarks) always goes in; [progress] carries the reading
  /// point and how far each chapter was read, [settings] the settings and
  /// [content] the text of the downloaded chapters, which makes the file heavy.
  /// Covers are left out: the app downloads them again.
  /// Local books and comics always include their readable content.
  Future<Map<String, Object?>> exportData({
    bool progress = true,
    bool settings = true,
    bool content = false,
  }) async {
    // The whole library on purpose: it's a backup.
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
        'pointer_done',
        'shelf',
        'notify',
      ],
      where: 'in_library = 1', // previews don't go into the backup
      orderBy: 'id',
    );
    final saved = settings
        ? await _db.query(
            'settings',
            where: "key NOT GLOB 'app_update_*' OR key = 'app_update_auto'",
            limit: 200,
          )
        : const <Map<String, Object?>>[];
    final glossaries = <int, Map<String, Map<String, String>>>{};
    for (final row in await _db.query('glossary')) {
      final byLanguage = glossaries.putIfAbsent(
        row['novel_id'] as int,
        () => {},
      );
      final terms = byLanguage.putIfAbsent(row['language'] as String, () => {});
      terms[row['term'] as String] = row['replacement'] as String;
    }
    return {
      'app': 'shoko',
      'version': 4,
      'novels': [
        for (final n in novels)
          {
            ...n,
            'glossary': ?glossaries[n['id']],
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
                  'progress',
                  'bookmarked',
                ],
                where: 'novel_id = ?',
                whereArgs: [n['id']],
                orderBy: 'ord',
              ))
                {
                  'title': c['title'],
                  'url': c['url'],
                  'published_at': c['published_at'],
                  if (progress && c['progress'] != null)
                    'progress': c['progress'],
                  if (c['bookmarked'] == 1) 'bookmarked': 1,
                  // The text lives in a file; in the backup it goes in full.
                  // Imported files have no remote copy to fetch after restore.
                  if (n['source'] == 'local-cbz' && c['size'] != null)
                    'pages': await _exportPages(n['id'] as int, c['id'] as int),
                  if ((content || n['source'] == 'local-book') &&
                      c['size'] != null &&
                      !_pages(n['id'] as int, c['id'] as int).existsSync()) ...{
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
      // The installed script sources go along, with the script: restoring on
      // another device doesn't leave their novels "no source".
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

  /// Restores a backup on top of what exists: new novels go in whole; for
  /// those that already exist, the reading point only moves forward. Returns
  /// how many went in. Throws [FormatException] without changing anything if
  /// [data] isn't a valid backup.
  Future<int> importData(Object? data, DateTime now) async =>
      (await restoreBackup(data, now, (_) async => true))!;

  /// Preview the validated input before any database or library file writes.
  /// A null result means the user cancelled.
  Future<int?> restoreBackup(
    Object? data,
    DateTime now,
    Future<bool> Function(BackupSummary) confirm,
  ) async {
    final List<
      ({
        NovelInfo info,
        String source,
        int ord,
        double offset,
        int done,
        String shelf,
        int notify,
        Map<String, Map<String, String>> glossary,
        List<ChapterRef> chapters,
        // How far each chapter was read and whether it is bookmarked, by
        // chapter URL: only those with their own.
        Map<String, (double?, int)> marks,
        // Text stored in the backup, by chapter URL (original, translation).
        Map<String, List<String>> pages,
        Map<String, (String, String?)> texts,
      })
    >
    novels;
    final Map<String, String> settings;
    final List<Map<String, Object?>> sources;
    try {
      final root = data as Map;
      if (root['app'] != 'shoko') {
        throw FormatException(t('not a Shoko backup'));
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
            // Old backups (version 2) have no source.
            source: (n['source'] as String?) ?? legacySourceId,
            ord: n['pointer_ord'] as int,
            offset: (n['pointer_offset'] as num).toDouble(),
            // Backups before version 4 have none of these: the defaults.
            done: (n['pointer_done'] as int?) ?? 1,
            shelf: (n['shelf'] as String?) ?? readingShelf,
            notify: (n['notify'] as int?) ?? 1,
            glossary: {
              for (final entry in ((n['glossary'] ?? const {}) as Map).entries)
                entry.key as String: Map<String, String>.from(
                  entry.value as Map,
                ),
            },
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
            marks: {
              for (final c in (n['chapters'] as List).cast<Map>())
                if (c['progress'] != null || c['bookmarked'] != null)
                  c['url'] as String: (
                    (c['progress'] as num?)?.toDouble(),
                    (c['bookmarked'] as int?) ?? 0,
                  ),
            },
            pages: {
              if (n['source'] == 'local-cbz')
                for (final c in (n['chapters'] as List).cast<Map>())
                  if (c['pages'] != null)
                    c['url'] as String: List<String>.from(c['pages'] as List),
            },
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
          if (!(e.key as String).startsWith('app_update_') ||
              e.key == 'app_update_auto')
            e.key as String: e.value as String,
      };
      sources = [
        for (final m in ((root['sources'] ?? const []) as List).cast<Map>())
          // The file is external: a source failing the checks is left out.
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
      throw FormatException(t('backup has an unexpected format'));
    } on RangeError {
      throw FormatException(t('backup has an unexpected format'));
    }
    // Validate all embedded pages before changing the library.
    final pendingPages = <(int, String, List<String>)>[];
    for (final novel in novels) {
      for (final pages in novel.pages.values) {
        if (pages.isEmpty) {
          throw FormatException(t('backup has an unexpected format'));
        }
        for (final page in pages) {
          if (page.isEmpty || page.length > 32 * 1024 * 1024) {
            throw FormatException(t('backup has an unexpected format'));
          }
          base64Decode(page);
        }
      }
    }
    final keys = {for (final n in novels) (n.source, n.info.slug)};
    final stored = await _db.query('novels', columns: ['source', 'slug']);
    final existing = stored
        .where((row) => keys.contains((row['source'], row['slug'])))
        .length;
    final sourceIds = {
      for (final row in await _db.query('sources', columns: ['id'])) row['id'],
    };
    if (!await confirm((
      added: keys.length - existing,
      existing: existing,
      chapters: novels.fold<int>(0, (sum, n) => sum + n.chapters.length),
      settings: settings.length,
      sources: [
        for (final s in sources)
          if (sourceIds.add(s['id'])) s['name'] as String,
      ],
    ))) {
      return null;
    }

    final pendingTexts = <(int, String, String, String?)>[];
    final added = await _db.transaction((tx) async {
      var added = 0;
      // A source that already exists here stays as is (it may be newer).
      for (final source in sources) {
        await tx.insert(
          'sources',
          source,
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
      for (final n in novels) {
        final int id;
        final existing = await tx.query(
          'novels',
          columns: ['id'],
          where: 'source = ? AND slug = ?',
          whereArgs: [n.source, n.info.slug],
        );
        if (existing.isEmpty) {
          id = await tx.insert('novels', {
            'source': n.source,
            'slug': n.info.slug,
            'title': n.info.title,
            'cover_url': n.info.coverUrl,
            'url': n.info.url,
            'latest_url': n.info.latestChapterUrl,
            'pointer_ord': n.ord,
            'pointer_offset': n.offset,
            'pointer_done': n.done,
            'shelf': n.shelf,
            'notify': n.notify,
            'checked_at': now.millisecondsSinceEpoch,
          });
          await _insertChapters(tx, id, n.chapters, 0);
          final marks = tx.batch();
          for (final MapEntry(key: url, value: (progress, bookmarked))
              in n.marks.entries) {
            marks.update(
              'chapters',
              {'progress': progress, 'bookmarked': bookmarked},
              where: 'novel_id = ? AND url = ?',
              whereArgs: [id, url],
            );
          }
          await marks.commit(noResult: true);
          added++;
        } else {
          id = existing.first['id'] as int;
          await tx.update(
            'novels',
            {
              'pointer_ord': n.ord,
              'pointer_offset': n.offset,
              'pointer_done': n.done,
            },
            where: 'id = ? AND pointer_ord < ?',
            whereArgs: [id, n.ord],
          );
        }
        for (final entry in n.pages.entries) {
          pendingPages.add((id, entry.key, entry.value));
        }
        if (existing.isEmpty || n.source == 'local-book') {
          for (final t in n.texts.entries) {
            pendingTexts.add((id, t.key, t.value.$1, t.value.$2));
          }
        }
        final glossary = tx.batch();
        for (final entry in n.glossary.entries) {
          for (final MapEntry(key: term, value: replacement)
              in entry.value.entries) {
            if (term.trim().isEmpty || replacement.trim().isEmpty) continue;
            glossary.insert('glossary', {
              'novel_id': id,
              'language': entry.key,
              'term_key': term.trim().toLowerCase(),
              'term': term.trim(),
              'replacement': replacement.trim(),
            }, conflictAlgorithm: ConflictAlgorithm.ignore);
          }
        }
        if (glossary.length > 0) await glossary.commit(noResult: true);
      }
      for (final e in settings.entries) {
        await tx.insert('settings', {
          'key': e.key,
          'value': e.value,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      await _v16(tx); // a backup from before version 16 brings the old values
      return added;
    });
    for (final (novelId, url, pages) in pendingPages) {
      final rows = await _db.query(
        'chapters',
        columns: ['id'],
        where: 'novel_id = ? AND url = ? AND size IS NULL',
        whereArgs: [novelId, url],
      );
      if (rows.isEmpty) continue;
      await savePages(
        rows.first['id'] as int,
        pages.length,
        (i) async => base64Decode(pages[i]),
      );
    }
    for (final (novelId, url, text, translated) in pendingTexts) {
      final rows = await _db.query(
        'chapters',
        columns: ['id'],
        where: 'novel_id = ? AND url = ? AND size IS NULL',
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

  // --------------------------------------------------------------- shelves

  static String _marks(List<Object?> ids) =>
      List.filled(ids.length, '?').join(', ');

  /// [ids] in pieces small enough for one statement each: SQLite on Android
  /// 11 and older takes at most 999 values per statement.
  static Iterable<List<T>> _chunks<T>(List<T> ids) sync* {
    for (var i = 0; i < ids.length; i += 400) {
      yield ids.sublist(i, i + 400 > ids.length ? ids.length : i + 400);
    }
  }

  Future<void> setShelf(List<int> novelIds, String shelf) async {
    if (novelIds.isEmpty) return;
    await _db.rawUpdate(
      'UPDATE novels SET shelf = ? WHERE id IN (${_marks(novelIds)})',
      [shelf, ...novelIds],
    );
  }

  /// Puts the reading point on the last chapter of each novel; every chapter
  /// then goes by it, so all count as read.
  // shortcut: the undo ([restorePointer]) brings back the reading point, not
  // the chapters left halfway before it; keep a copy of them if that matters.
  Future<void> markNovelsRead(List<int> novelIds) async {
    if (novelIds.isEmpty) return;
    await _db.transaction((tx) async {
      await tx.rawUpdate('''
UPDATE novels SET pointer_offset = 0, pointer_done = 1,
  pointer_ord = COALESCE((SELECT MAX(ord) FROM chapters WHERE chapters.novel_id = novels.id), 0)
WHERE id IN (${_marks(novelIds)})''', novelIds);
      await tx.rawUpdate(
        'UPDATE chapters SET progress = NULL '
        'WHERE novel_id IN (${_marks(novelIds)}) AND progress IS NOT NULL',
        novelIds,
      );
    });
  }

  /// Marks chapters [ords] as read to the end, or as not started.
  Future<void> markChapters(int novelId, List<int> ords, {required bool read}) {
    if (ords.isEmpty) return Future.value();
    return _db.transaction((tx) async {
      for (final part in _chunks(ords)) {
        await tx.rawUpdate(
          'UPDATE chapters SET progress = ? '
          'WHERE novel_id = ? AND ord IN (${_marks(part)})',
          [read ? 1.0 : 0.0, novelId, ...part],
        );
        // The reading point's own chapter: its flag and position follow.
        await tx.rawUpdate(
          'UPDATE novels SET pointer_done = ?, '
          'pointer_offset = CASE WHEN ? THEN pointer_offset ELSE 0 END '
          'WHERE id = ? AND pointer_ord IN (${_marks(part)})',
          [read ? 1 : 0, read ? 1 : 0, novelId, ...part],
        );
      }
    });
  }

  /// Puts a reading point back as it was: the undo of [markNovelsRead].
  Future<void> restorePointer(NovelRow was) => _db.update(
    'novels',
    {
      'pointer_ord': was.pointerOrd,
      'pointer_offset': was.pointerOffset,
      'pointer_done': was.pointerDone ? 1 : 0,
    },
    where: 'id = ?',
    whereArgs: [was.id],
  );

  Future<void> deleteNovels(List<int> novelIds) async {
    for (final id in novelIds) {
      await deleteNovel(id);
    }
  }

  // --------------------------------------------------------------- history

  Future<void> addHistory(int novelId, int ord, String title, DateTime now) =>
      _db.insert('history', {
        'novel_id': novelId,
        'ord': ord,
        'title': title,
        'read_at': now.millisecondsSinceEpoch,
      }, conflictAlgorithm: ConflictAlgorithm.replace);

  /// One history row per chapter. Rereading moves it to the latest day.
  /// Overall totals include the entire history. The daily counts and
  /// ranking use the requested local interval [from, until).
  Future<ReadingStats> readingStats({DateTime? from, DateTime? until}) async {
    final bounds = [
      from?.millisecondsSinceEpoch ?? 0,
      until?.millisecondsSinceEpoch ?? 8640000000000000,
    ];
    final totals = (await _db.rawQuery('''
SELECT COUNT(*) AS chapters, COUNT(DISTINCT h.novel_id) AS books,
  SUM(CASE WHEN c.progress >= 1 OR (c.progress IS NULL AND
    (h.ord < n.pointer_ord OR (h.ord = n.pointer_ord AND (n.pointer_done = 1 OR n.pointer_offset = 1)))) THEN 1 ELSE 0 END) AS finished
FROM history h JOIN novels n ON n.id = h.novel_id
JOIN chapters c ON c.novel_id = h.novel_id AND c.ord = h.ord
''')).single;
    final days = await _db.rawQuery('''
SELECT date(h.read_at/1000,'unixepoch','localtime') AS day, COUNT(*) AS count
FROM history h JOIN chapters c ON c.novel_id = h.novel_id AND c.ord = h.ord
JOIN novels n ON n.id = h.novel_id
WHERE h.read_at >= ? AND h.read_at < ? GROUP BY day
''', bounds);
    final top = await _db.rawQuery('''
SELECT n.id, n.title, n.cover_url, n.cover_file, n.source, COUNT(*) AS count
FROM history h JOIN novels n ON n.id = h.novel_id
JOIN chapters c ON c.novel_id = h.novel_id AND c.ord = h.ord
WHERE h.read_at >= ? AND h.read_at < ?
GROUP BY n.id ORDER BY count DESC, MAX(h.read_at) DESC, n.id LIMIT 3
''', bounds);
    return (
      top: [
        for (final row in top)
          (
            id: row['id'] as int,
            title: row['title'] as String,
            coverUrl: row['cover_url'] as String,
            cover: _coverFile(
              files,
              row['id'] as int,
              row['cover_file'] as String?,
            ),
            source: row['source'] as String? ?? '',
            chapters: row['count'] as int,
          ),
      ],
      books: totals['books'] as int,
      chapters: totals['chapters'] as int,
      finished: totals['finished'] as int? ?? 0,
      days: {for (final row in days) row['day'] as String: row['count'] as int},
    );
  }

  /// Most recent readings first.
  Future<List<HistoryRow>> history() async {
    final rows = await _db.rawQuery('''
SELECT h.id, h.novel_id, h.ord, h.title, h.read_at,
  n.title AS novel_title, n.cover_url, n.cover_file, n.source,
  CASE
    WHEN c.progress >= 1 THEN 'finished'
    WHEN c.progress > 0 THEN CAST(ROUND(c.progress * 100) AS INTEGER) || '%'
    WHEN c.progress IS NOT NULL THEN ''
    WHEN h.ord < n.pointer_ord OR (h.ord = n.pointer_ord AND n.pointer_done = 1)
      THEN 'finished'
    WHEN h.ord = n.pointer_ord AND n.pointer_offset > 0 AND n.pointer_offset <= 1
      THEN CAST(ROUND(n.pointer_offset * 100) AS INTEGER) || '%'
    ELSE ''
  END AS progress
FROM history h JOIN novels n ON n.id = h.novel_id
LEFT JOIN chapters c ON c.novel_id = h.novel_id AND c.ord = h.ord
ORDER BY h.read_at DESC, h.id DESC LIMIT 300''');
    return rows.map((m) => HistoryRow.fromMap(m, files)).toList();
  }

  /// Id and title of the [limit] library novels read most recently, newest
  /// first, leaving out the categories in [except]: the launcher shortcuts,
  /// without the counts every library listing carries.
  Future<List<({int id, String title})>> recentlyRead(
    int limit, {
    Set<String> except = const {},
  }) async {
    final rows = await _db.rawQuery(
      '''
SELECT n.id, n.title FROM history h JOIN novels n ON n.id = h.novel_id
WHERE n.in_library = 1 AND n.shelf NOT IN (${_marks(except.toList())})
GROUP BY n.id ORDER BY MAX(h.read_at) DESC, MAX(h.id) DESC LIMIT ?''',
      [...except, limit],
    );
    return [
      for (final r in rows) (id: r['id'] as int, title: r['title'] as String),
    ];
  }

  Future<void> deleteHistory(int id) =>
      _db.delete('history', where: 'id = ?', whereArgs: [id]);

  /// Deletes the whole history, on purpose: it's the "Clear history" button.
  Future<void> clearHistory() => _db.delete('history', where: 'read_at >= 0');

  // ----------------------------------------------------- notification center

  /// Records a notification in the center and discards those older than 90
  /// days.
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

  /// Bytes of text stored in chapters already read, summed over all novels.
  /// Scans the downloaded chapters; only called when the storage screen opens.
  Future<int> readDownloadSize() async {
    final rows = await _db.rawQuery(
      'SELECT SUM(c.size + COALESCE(c.tsize, 0)) AS size $_readDownloaded',
    );
    return (rows.first['size'] as int?) ?? 0;
  }

  /// Deletes the text of everything already read, in every novel. Returns how
  /// many chapters.
  Future<int> clearAllReadContent() =>
      _clear('id IN (SELECT c.id $_readDownloaded)', const []);

  /// The downloaded chapters already read, in every novel.
  static final _readDownloaded =
      'FROM chapters c JOIN novels n ON n.id = c.novel_id '
      "WHERE n.source NOT IN ('local-book','local-cbz') AND c.size IS NOT NULL AND "
      '${_isRead('n.pointer_ord', 'n.pointer_done', 'n.pointer_offset')}';

  /// Space taken by the database plus the chapters and covers in files.
  Future<int> fileSize() async {
    final rows = await _db.rawQuery(
      'SELECT SUM(size + COALESCE(tsize, 0)) AS n FROM chapters '
      'WHERE size IS NOT NULL',
    );
    final inFiles = ((rows.first['n'] as int?) ?? 0) + await coversSize();
    try {
      return await File(_db.path).length() + inFiles;
    } on FileSystemException {
      return inFiles;
    }
  }

  /// The stored covers' files. No index on cover_file: scans novels, which is
  /// small.
  Future<List<File>> _covers() async => [
    for (final r in await _db.query(
      'novels',
      columns: ['id', 'cover_file'],
      where: 'cover_file IS NOT NULL',
    ))
      _coverFile(files, r['id'] as int, r['cover_file'] as String)!,
  ];

  /// How much the stored covers take up (the "image cache" of screen 34).
  Future<int> coversSize() async {
    var size = 0;
    for (final f in await _covers()) {
      try {
        size += await f.length();
      } on FileSystemException {
        // gone: takes nothing
      }
    }
    return size;
  }

  /// Deletes the stored covers; the Library downloads them again when needed.
  Future<void> clearCovers() async {
    final covers = await _covers();
    await _db.update('novels', {
      'cover_file': null,
    }, where: 'cover_file IS NOT NULL');
    for (final f in covers) {
      await _deleteFile(f);
    }
  }

  /// Stores the cover as a file next to the novel's chapters, out of the
  /// database: every library listing reads the novels' rows, and a cover in
  /// them cost megabytes per listing (and one over 2 MB failed every listing
  /// on Android). The name comes from the bytes, so a new cover gets a new
  /// name and a screen showing the old one (images are cached by path) picks
  /// it up.
  Future<void> saveCover(int novelId, Uint8List bytes) async {
    final name = 'cover-${sha1.convert(bytes).toString().substring(0, 16)}';
    final file = _coverFile(files, novelId, name)!;
    await file.parent.create(recursive: true);
    // Written whole or not at all: a half picture must not look stored.
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(file.path);
    final before = await _db.query(
      'novels',
      columns: ['cover_file'],
      where: 'id = ?',
      whereArgs: [novelId],
    );
    final changed = await _db.update(
      'novels',
      {'cover_file': name},
      where: 'id = ?',
      whereArgs: [novelId],
    );
    final old = before.firstOrNull?['cover_file'] as String?;
    if (changed == 0) {
      await _deleteFile(file); // the novel went meanwhile
    } else if (old != null && old != name) {
      await _deleteFile(_coverFile(files, novelId, old)!);
    }
  }

  static Future<void> _deleteFile(File file) async {
    try {
      await file.delete();
    } on FileSystemException {
      // already gone, or held: a cover is only a copy of the site's
    }
  }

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

  /// Deletes the stored translations (the original stays). Used when the
  /// translator changes: otherwise the reader would keep showing the old
  /// translator's translation. No index on translated: scans chapters; only
  /// runs when the translator is switched.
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

  /// [published] = the date the chapter's page gave, if it gave one.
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

  /// Stores a chapter made of pictures: [count] pages, each fetched by [fetch]
  /// and written as it comes. Half a chapter isn't kept: if a page fails,
  /// what was written goes and the error goes on.
  Future<void> savePages(
    int chapterId,
    int count,
    Future<Uint8List> Function(int index) fetch,
  ) async {
    final novelId = await _novelOf(chapterId);
    if (novelId == null) return;
    final dir = _pages(novelId, chapterId);
    try {
      await dir.create(recursive: true);
      var size = 0;
      for (var i = 0; i < count; i++) {
        final bytes = await fetch(i);
        await File('${dir.path}/$i').writeAsBytes(bytes, flush: true);
        size += bytes.length;
      }
      size += await _write(_text(novelId, chapterId), '$count');
      await _db.update(
        'chapters',
        {'size': size},
        where: 'id = ?',
        whereArgs: [chapterId],
      );
    } on Object {
      if (dir.existsSync()) await dir.delete(recursive: true);
      rethrow;
    }
  }

  /// The downloaded pictures of [chapter], in page order; null when it isn't
  /// downloaded whole (or is a chapter of text).
  List<File>? storedPages(ChapterRow chapter) {
    final count = int.tryParse(chapter.content ?? '');
    if (count == null) return null;
    final dir = _pages(chapter.novelId, chapter.id).path;
    final pages = [for (var i = 0; i < count; i++) File('$dir/$i')];
    return pages.every((f) => f.existsSync()) ? pages : null;
  }

  /// Stores a piece of a novel's first chapter list: [refs] in order, the first
  /// being chapter number [first]. Pieces may come in any order. [guessed]
  /// pieces (see [ChapterPage]) only fill what is missing; the others also
  /// correct titles and links stored from a guess. Not news: no arrival date,
  /// so no "NEW" mark. Returns false if the novel is gone (a preview closed
  /// while its list was arriving).
  Future<bool> addChapterPage(
    int novelId,
    List<ChapterRef> refs, {
    int first = 1,
    bool guessed = false,
  }) => _db.transaction((tx) async {
    final alive = await tx.query(
      'novels',
      columns: ['id'],
      where: 'id = ?',
      whereArgs: [novelId],
    );
    if (alive.isEmpty) return false;
    await _placeChapters(tx, novelId, refs, first, correct: !guessed);
    return true;
  });

  /// The newest chapter the app knows the novel has. Empty while its first
  /// chapter list hasn't finished arriving.
  Future<void> setLatestUrl(int novelId, String url) => _db.update(
    'novels',
    {'latest_url': url},
    where: 'id = ?',
    whereArgs: [novelId],
  );

  /// Appends chapters not known yet and returns how many went in.
  Future<int> appendChapters(
    int novelId,
    List<ChapterRef> refs,
    String latestUrl,
    DateTime now, {
    bool requireLibrary = false,
  }) => _db.transaction((tx) async {
    // Novel removed during the check: don't leave orphan chapters.
    final alive = await tx.query(
      'novels',
      columns: ['id'],
      where: requireLibrary ? 'id = ? AND in_library = 1' : 'id = ?',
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
    // Those that just went in get the arrival date (NEW badge and date in
    // the list).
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

  /// Refresh availability even when the latest readable chapter is unchanged.
  Future<void> saveMeta(int novelId, NovelInfo info) => _db.update(
    'novels',
    {
      'author': info.author,
      'status': info.status,
      'synopsis': info.synopsis,
      'locked_chapters': jsonEncode(info.lockedChapters),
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

  /// The pointer only moves forward on its own: opening an earlier chapter
  /// changes nothing. A chapter just opened hasn't been read yet: only
  /// [finishChapter] marks it. Moving on reads nothing that is left behind:
  /// the chapter you were in keeps where you stopped, and the ones jumped
  /// over stay unread ("Read to here" marks them).
  Future<void> openChapter(int novelId, int ord) => _db.transaction((tx) async {
    final rows = await tx.query(
      'novels',
      columns: ['pointer_ord', 'pointer_offset', 'pointer_done'],
      where: 'id = ?',
      whereArgs: [novelId],
    );
    if (rows.isEmpty) return;
    final at = rows.first['pointer_ord'] as int;
    if (ord <= at) return;
    final offset = (rows.first['pointer_offset'] as num).toDouble();
    final left = rows.first['pointer_done'] != 0
        ? 1.0
        : offset <= 1
        ? offset
        : 0.0; // an old position, in pixels: how far is unknown
    await tx.rawUpdate(
      'UPDATE chapters SET progress = CASE WHEN ord = ? THEN ? ELSE 0 END '
      'WHERE novel_id = ? AND ord >= ? AND ord < ? AND progress IS NULL',
      [at, left, novelId, at, ord],
    );
    await tx.update(
      'novels',
      {'pointer_ord': ord, 'pointer_offset': 0.0, 'pointer_done': 0},
      where: 'id = ?',
      whereArgs: [novelId],
    );
  });

  /// Reached the end of chapter [ord]: now it counts as read.
  Future<void> finishChapter(int novelId, int ord) =>
      _db.transaction((tx) async {
        await tx.update(
          'chapters',
          {'progress': 1.0},
          where: 'novel_id = ? AND ord = ?',
          whereArgs: [novelId, ord],
        );
        await tx.update(
          'novels',
          {'pointer_done': 1},
          where: 'id = ? AND pointer_ord = ?',
          whereArgs: [novelId, ord],
        );
      });

  /// "Read to here": earlier chapters count as read, [ord] and later ones as
  /// unread. Every chapter goes by the reading point again.
  Future<void> setPointer(int novelId, int ord) => _db.transaction((tx) async {
    await tx.update(
      'novels',
      {'pointer_ord': ord, 'pointer_offset': 0.0, 'pointer_done': 0},
      where: 'id = ?',
      whereArgs: [novelId],
    );
    await tx.update(
      'chapters',
      {'progress': null},
      where: 'novel_id = ? AND progress IS NOT NULL',
      whereArgs: [novelId],
    );
  });

  /// Where you are in chapter [ord] ([offset] from 0 to 1). A chapter already
  /// read to the end stays read when you scroll back in it.
  Future<void> saveScroll(int novelId, int ord, double offset) =>
      _db.transaction((tx) async {
        await tx.update(
          'novels',
          {'pointer_offset': offset},
          where: 'id = ? AND pointer_ord = ?',
          whereArgs: [novelId, ord],
        );
        if (offset > 1) return; // an old position, in pixels
        await tx.rawUpdate(
          '''
UPDATE chapters SET progress = CASE
  WHEN progress >= 1 THEN 1
  WHEN progress IS NULL AND EXISTS(SELECT 1 FROM novels n WHERE n.id = chapters.novel_id
    AND (chapters.ord < n.pointer_ord OR (chapters.ord = n.pointer_ord AND n.pointer_done = 1)))
    THEN 1
  ELSE ? END
WHERE novel_id = ? AND ord = ?''',
          [offset, novelId, ord],
        );
      });

  /// Progress for novels in the library, keyed by portable source and chapter
  /// identifiers. Chapters before the reading point can have implicit progress.
  Future<Map<(String, String), Map<String, ({double fraction, bool pointer})>>>
  readingProgress() async {
    final rows = await _db.rawQuery('''
SELECT n.source, n.slug, c.url, c.ord = n.pointer_ord AS at_pointer,
  COALESCE(c.progress, CASE
    WHEN c.ord < n.pointer_ord OR (c.ord = n.pointer_ord AND n.pointer_done = 1) THEN 1.0
    WHEN c.ord = n.pointer_ord AND n.pointer_offset BETWEEN 0 AND 1 THEN n.pointer_offset
    ELSE 0.0 END) AS fraction
FROM novels n JOIN chapters c ON c.novel_id = n.id
WHERE n.in_library = 1 AND (c.ord <= n.pointer_ord OR c.progress > 0)''');
    final progress =
        <(String, String), Map<String, ({double fraction, bool pointer})>>{};
    for (final row in rows) {
      final fraction = (row['fraction'] as num).toDouble().clamp(0.0, 1.0);
      final pointer = row['at_pointer'] == 1;
      if (fraction > 0 || pointer) {
        final key = (row['source'] as String, row['slug'] as String);
        (progress[key] ??= {})[row['url'] as String] = (
          fraction: fraction,
          pointer: pointer,
        );
      }
    }
    return progress;
  }

  /// Merges forward-only progress using this device's chapter ordering. Moving
  /// the pointer must preserve unread chapters that the reader skipped.
  Future<void> mergeReadingProgress(
    Map<(String, String), Map<String, ({double fraction, bool pointer})>>
    incoming,
  ) => _db.transaction((tx) async {
    for (final MapEntry(key: (source, slug), value: progress)
        in incoming.entries) {
      final novels = await tx.query(
        'novels',
        columns: ['id', 'pointer_ord', 'pointer_offset', 'pointer_done'],
        where: 'source = ? AND slug = ? AND in_library = 1',
        whereArgs: [source, slug],
      );
      if (novels.isEmpty) continue;
      final novel = novels.single;
      final novelId = novel['id'] as int;
      final oldOrd = novel['pointer_ord'] as int;
      final oldOffset = (novel['pointer_offset'] as num).toDouble();
      final oldDone = novel['pointer_done'] == 1;
      final oldFraction = oldDone
          ? 1.0
          : oldOffset <= 1
          ? oldOffset
          : 0.0;
      final chapters = await tx.query(
        'chapters',
        columns: ['id', 'url', 'ord', 'progress'],
        where: 'novel_id = ?',
        whereArgs: [novelId],
        orderBy: 'ord',
      );
      var nextOrd = oldOrd;
      for (final chapter in chapters) {
        final ord = chapter['ord'] as int;
        if (ord > nextOrd && progress[chapter['url']]?.pointer == true) {
          nextOrd = ord;
        }
      }
      var nextFraction = nextOrd == oldOrd ? oldFraction : 0.0;
      final batch = tx.batch();
      for (final chapter in chapters) {
        final ord = chapter['ord'] as int;
        final explicit = (chapter['progress'] as num?)?.toDouble();
        final local =
            explicit ??
            (ord < oldOrd
                ? 1.0
                : ord == oldOrd
                ? oldFraction
                : 0.0);
        final remote = progress[chapter['url']]?.fraction ?? 0.0;
        final merged = remote > local ? remote : local;
        if (ord == nextOrd && merged > nextFraction) nextFraction = merged;
        if (merged > local ||
            (explicit == null && ord >= oldOrd && ord < nextOrd)) {
          batch.update(
            'chapters',
            {'progress': merged},
            where: 'id = ?',
            whereArgs: [chapter['id']],
          );
        }
      }
      if (nextOrd > oldOrd || nextFraction > oldFraction) {
        batch.update(
          'novels',
          {
            'pointer_ord': nextOrd,
            'pointer_offset': nextFraction,
            'pointer_done': nextFraction >= 1 ? 1 : 0,
          },
          where: 'id = ?',
          whereArgs: [novelId],
        );
      }
      await batch.commit(noResult: true);
    }
  });

  // ----------------------------------------------------------------- sources

  /// The sources in priority order, without the script.
  Future<List<SourceRow>> sources() async {
    final rows = await _db.rawQuery('''
SELECT id, name, lang, origins, version, sha256, repo_url, enabled, position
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

  /// Installs or updates a script source. A new source goes to the end of the
  /// list; on an update, position and enabled/disabled stay as they were.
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
      // MAX over the whole table on purpose: it's few rows (the sources).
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

  /// Saves the priority order: [ids] from first to last.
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

  /// Removes a source. Its novels stay in the library, "no source". Returns
  /// whether it was removed.
  Future<bool> deleteSource(String id) async =>
      await _db.delete('sources', where: 'id = ?', whereArgs: [id]) > 0;

  /// How many library novels come from a source: [ids] are its ids, one per
  /// language it offers.
  Future<int> novelsOfSource(List<String> ids) async {
    if (ids.isEmpty) return 0;
    final rows = await _db.rawQuery(
      'SELECT COUNT(*) AS n FROM novels '
      'WHERE source IN (${List.filled(ids.length, '?').join(',')}) '
      'AND in_library = 1',
      ids,
    );
    return rows.first['n'] as int;
  }

  // -------------------------------------------------------------- error logs

  /// Stores a log entry ([level]: ERRO, AVISO or INFO) and keeps only the 500
  /// newest.
  Future<void> addLog(String level, String source, String message) async {
    final id = await _db.insert('logs', {
      'at': DateTime.now().millisecondsSinceEpoch,
      'level': level,
      'source': source,
      'message': message,
    });
    await _db.delete('logs', where: 'id <= ?', whereArgs: [id - 500]);
  }

  /// Newest log entries first; [level] filters by level.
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

  /// How many errors since [since] (uses the logs_at index).
  Future<int> errorsSince(DateTime since) async {
    final rows = await _db.rawQuery(
      "SELECT COUNT(*) AS n FROM logs WHERE at >= ? AND level = 'ERROR'",
      [since.millisecondsSinceEpoch],
    );
    return rows.first['n'] as int;
  }

  /// Clears every log entry: it's what the screen asks for (the "Clear
  /// logs" button).
  Future<void> clearLogs() => _db.delete('logs', where: 'id > 0');

  // ------------------------------------------------------------- categories

  /// Renames category [from] to [to] everywhere it is stored, or deletes it
  /// when [to] is null (see [_renameShelves]). No index on shelf: scans
  /// novels, which is small (the owner's library).
  Future<void> renameShelf(String from, String? to) =>
      _db.transaction((tx) => _renameShelves(tx, {from: to}));

  /// How many novels in each category.
  Future<Map<String, int>> shelfCounts() async {
    final rows = await _db.rawQuery(
      // Total over the whole library, on purpose: novels is small and the
      // LIMIT covers the absurd case.
      'SELECT shelf, COUNT(*) AS n FROM novels WHERE in_library = 1 '
      'GROUP BY shelf LIMIT 200',
    );
    return {for (final r in rows) r['shelf'] as String: r['n'] as int};
  }

  // ------------------------------------------------------------- danger zone

  /// Resets the settings to default, keeping [keptOnReset].
  Future<void> resetSettings() => _db.delete(
    'settings',
    where: 'key NOT IN (${_marks(keptOnReset)})',
    whereArgs: keptOnReset,
  );

  /// Deletes everything from this device: library, progress, downloads and
  /// settings. Unfiltered on purpose — it's "Delete all data",
  /// confirmed on screen.
  Future<void> wipe() async {
    await _db.transaction((t) async {
      for (final table in const [
        'chapters',
        'glossary',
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

  /// Competing foreground and background requests can only claim one interval.
  Future<bool> claimInterval(
    String key,
    DateTime now,
    Duration interval,
  ) async {
    final stamp = now.millisecondsSinceEpoch;
    // On Android both connections share a SQLite worker. Keep the check and
    // write in one statement so neither connection blocks the other's commit.
    final changes = await _db.rawUpdate(
      'INSERT OR REPLACE INTO settings (key, value) SELECT ?, ? '
      'WHERE NOT EXISTS (SELECT 1 FROM settings WHERE key = ? '
      'AND CAST(value AS INTEGER) > ? AND CAST(value AS INTEGER) <= ?)',
      [key, '$stamp', key, stamp - interval.inMilliseconds, stamp],
    );
    return changes == 1;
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
