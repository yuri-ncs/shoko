import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart' show sha256;
import 'package:file_picker/file_picker.dart';
import 'package:html/dom.dart' as html;
import 'package:html/parser.dart' as html_parser;
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as path;
import 'package:xml/xml.dart';

import 'db.dart';
import 'l10n.dart';
import 'main.dart' show db;
import 'models.dart';
import 'novel_page.dart';
import 'shell.dart' show libraryChanged;

const localBookSource = 'local-book', localComicSource = 'local-cbz';
const _mib = 1024 * 1024;
const _archiveLimit = 256 * _mib;
const _textLimit = 16 * _mib;

const _fileExtensions = {'epub', 'txt', 'cbz'};

/// Imports a local file using its content hash as the library identity. An
/// identical file restores missing pages on an existing book after a backup.
Future<int> importLocalBook(Db db, File file, String name) async {
  final type = path.extension(name).toLowerCase().replaceFirst('.', '');
  if (!_fileExtensions.contains(type)) {
    throw _ImportProblem(t('Choose an EPUB, TXT, or CBZ file.'));
  }
  final limit = type == 'txt' ? _textLimit : _archiveLimit;
  if (await file.length() > limit) _tooLarge();
  final hash = await sha256.bind(file.openRead()).single;
  final slug = hash.toString();
  final fallbackTitle = path.basenameWithoutExtension(name);

  if (type == 'txt') {
    final text = _decodeText(await file.readAsBytes());
    return _saveTextBook(db, slug, fallbackTitle, '', [('', text)]);
  }

  final archive = _BookArchive(file.path);
  try {
    if (type == 'epub') {
      final (title, author, chapters) = _readEpub(archive);
      return await _saveTextBook(
        db,
        slug,
        title ?? fallbackTitle,
        author,
        chapters,
      );
    }

    final pages = archive.names.where(_isImage).toList()..sort(_pageOrder);
    if (pages.isEmpty) {
      throw _ImportProblem(t('This comic has no supported images.'));
    }
    final chapters = _chapterRefs(slug, [fallbackTitle]);
    final id = await db.addNovel(
      NovelInfo(slug, fallbackTitle, '', chapters.single.url),
      chapters,
      DateTime.now(),
      source: localComicSource,
      inLibrary: false,
    );
    final chapter = (await db.chapter(id, 1))!;
    if (db.storedPages(chapter) == null) {
      await db.savePages(chapter.id, pages.length, (i) async {
        final bytes = archive.read(pages[i], maxSize: 24 * _mib);
        if (bytes.isEmpty) throw _ImportProblem(t('A comic page is empty.'));
        return bytes;
      });
    }
    await db.addToLibrary(id);
    return id;
  } finally {
    archive.close();
  }
}

class _ImportProblem implements Exception {
  final String message;
  const _ImportProblem(this.message);
}

Never _tooLarge() =>
    throw _ImportProblem(t('This book is too large to import.'));

class _BookArchive {
  final InputFileStream _input;
  final _entries = <String, ZipFileHeader>{};

  _BookArchive(String file) : _input = InputFileStream(file) {
    try {
      final directory = ZipDirectory();
      var count = 0;
      var bytes = 0;
      for (final entry in directory.headers(_input, verify: true)) {
        if (++count > 5000 || entry.uncompressedSize < 0) _tooLarge();
        bytes += entry.uncompressedSize;
        if (bytes > 512 * _mib) _tooLarge();
        if (entry.externalFileAttributes >> 16 & 0xf000 == 0xa000) continue;
        final name = _entryName(entry.filename);
        if (name == null ||
            entry.filename.endsWith('/') ||
            entry.filename.endsWith(r'\')) {
          continue;
        }
        _entries[name] = entry;
      }
      if (directory.filePosition < 0) {
        throw const FormatException('Invalid ZIP archive');
      }
    } on Object {
      close();
      rethrow;
    }
  }

  Iterable<String> get names => _entries.keys;

  Uint8List read(String name, {required int maxSize}) {
    final entry = _entries[name];
    if (entry == null) throw const FormatException('Missing archive entry');
    if (entry.uncompressedSize > maxSize) _tooLarge();
    final file = entry.file!;
    if (file.uncompressedSize < 0 || file.uncompressedSize > maxSize) {
      _tooLarge();
    }
    if (file.uncompressedSize != entry.uncompressedSize) {
      throw const FormatException('Archive entry size mismatch');
    }
    if (file.compressionMethod != CompressionType.none &&
        file.compressionMethod != CompressionType.deflate) {
      throw const FormatException('Unsupported ZIP compression');
    }
    file.verify = true;
    file.throwOnError = true;
    final out = OutputMemoryStream(size: file.uncompressedSize);
    file.decompress(out);
    return out.getBytes();
  }

  void close() => _input.closeSync();
}

String? _entryName(String raw) {
  final name = path.posix.normalize(raw.replaceAll(r'\', '/'));
  if (name == '.' ||
      name == '..' ||
      name.startsWith('../') ||
      name.startsWith('/')) {
    return null;
  }
  return name;
}

String _decodeText(Uint8List bytes) {
  if (bytes.length >= 2) {
    final prefix = ByteData.sublistView(bytes).getUint16(0);
    if (prefix == 0xfffe || prefix == 0xfeff) {
      if (bytes.length.isOdd) throw const FormatException('Invalid UTF-16');
      final endian = prefix == 0xfffe ? Endian.little : Endian.big;
      final data = ByteData.sublistView(bytes);
      return String.fromCharCodes([
        for (var i = 2; i < bytes.length; i += 2) data.getUint16(i, endian),
      ]);
    }
  }
  return utf8.decode(bytes);
}

Iterable<XmlElement> _elements(XmlNode node, String name) => node.descendants
    .whereType<XmlElement>()
    .where((element) => element.name.local == name);

(String?, String, List<(String, String)>) _readEpub(_BookArchive archive) {
  XmlDocument xml(String name) =>
      XmlDocument.parse(_decodeText(archive.read(name, maxSize: 2 * _mib)));
  final container = xml('META-INF/container.xml');
  final rootPath = _elements(
    container,
    'rootfile',
  ).firstOrNull?.getAttribute('full-path');
  final opf = rootPath == null ? null : _entryName(rootPath);
  if (opf == null) throw const FormatException('EPUB package is missing');
  final book = xml(opf);
  final metadata = _elements(book, 'metadata').firstOrNull;
  final title = metadata == null
      ? null
      : _elements(metadata, 'title').firstOrNull?.innerText.trim();
  final author = metadata == null
      ? ''
      : _elements(metadata, 'creator').firstOrNull?.innerText.trim() ?? '';
  final manifest = _elements(book, 'manifest').firstOrNull;
  final spine = _elements(book, 'spine').firstOrNull;
  if (manifest == null || spine == null) {
    throw const FormatException('EPUB reading order is missing');
  }
  final hrefs = {
    for (final item in _elements(manifest, 'item'))
      if (item.getAttribute('media-type') == 'application/xhtml+xml' ||
          item.getAttribute('media-type') == 'text/html')
        item.getAttribute('id'): item.getAttribute('href'),
  };
  final chapters = <(String, String)>[];
  var total = 0;
  for (final item in _elements(spine, 'itemref')) {
    if (item.getAttribute('linear') == 'no') continue;
    final href = hrefs[item.getAttribute('idref')];
    if (href == null) continue;
    final uri = Uri.parse(href);
    if (uri.hasScheme || uri.hasAuthority) continue;
    final chapterName = _entryName(
      path.posix.join(path.posix.dirname(opf), Uri.decodeComponent(uri.path)),
    );
    if (chapterName == null) continue;
    final bytes = archive.read(chapterName, maxSize: 4 * _mib);
    total += bytes.length;
    if (total > _textLimit) _tooLarge();
    final doc = html_parser.parse(_decodeText(bytes));
    final body = doc.body;
    if (body == null) continue;
    final heading =
        (body.querySelector('h1, h2, h3') ?? doc.querySelector('title'))?.text
            .trim() ??
        '';
    final text = _htmlText(body);
    if (text.isNotEmpty) chapters.add((heading, text));
  }
  return (title?.isEmpty == true ? null : title, author, chapters);
}

String _htmlText(html.Element body) {
  const ignore = {'script', 'style', 'noscript', 'svg', 'template'};
  const blocks = {
    'address',
    'article',
    'aside',
    'blockquote',
    'dd',
    'div',
    'dl',
    'dt',
    'figcaption',
    'h1',
    'h2',
    'h3',
    'h4',
    'h5',
    'h6',
    'li',
    'p',
    'pre',
    'section',
    'tr',
  };
  final whitespace = RegExp(r'\s+');
  final result = StringBuffer();
  final stack = <(html.Node, bool)>[(body, false)];
  while (stack.isNotEmpty) {
    final (node, closing) = stack.removeLast();
    if (node is html.Text) {
      result.write(node.data.replaceAll(whitespace, ' '));
    } else if (node is html.Element) {
      final tag = node.localName;
      if (ignore.contains(tag) || node.attributes.containsKey('hidden')) {
        continue;
      }
      if (blocks.contains(tag)) result.write('\n\n');
      if (tag == 'br') result.write('\n');
      if (closing) continue;
      if (blocks.contains(tag)) stack.add((node, true));
      for (final child in node.nodes.reversed) {
        stack.add((child, false));
      }
    }
  }
  return result
      .toString()
      .split(RegExp(r'\n\s*\n'))
      .map(
        (part) => part.split('\n').map((line) => line.trim()).join('\n').trim(),
      )
      .where((part) => part.isNotEmpty)
      .join('\n\n');
}

List<ChapterRef> _chapterRefs(String slug, List<String> titles) => [
  for (final (i, title) in titles.indexed)
    ChapterRef(
      title.isEmpty ? t('Chapter {n}', {'n': i + 1}) : title,
      'local:$slug/${i + 1}',
    ),
];

Iterable<String> _textSections(String raw) sync* {
  final text = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
  const sectionSize = 32000;
  var start = 0;
  while (text.length - start > sectionSize) {
    final limit = start + sectionSize;
    var end = text.lastIndexOf('\n\n', limit);
    if (end <= start) end = text.lastIndexOf('\n', limit);
    if (end <= start) end = text.lastIndexOf(' ', limit);
    if (end <= start) {
      end = limit;
      final next = text.codeUnitAt(end);
      if (next >= 0xdc00 && next <= 0xdfff) end--;
    }
    final section = text.substring(start, end).trim();
    if (section.isNotEmpty) yield section;
    start = end;
  }
  final tail = text.substring(start).trim();
  if (tail.isNotEmpty) yield tail;
}

Future<int> _saveTextBook(
  Db db,
  String slug,
  String title,
  String author,
  List<(String, String)> originals,
) async {
  final chapters = <(String, String)>[];
  for (final (heading, text) in originals) {
    var name = heading;
    for (final section in _textSections(text)) {
      chapters.add((name, section));
      name = '';
    }
  }
  if (chapters.isEmpty) {
    throw _ImportProblem(t('This book has no readable text.'));
  }
  final refs = _chapterRefs(slug, [for (final (name, _) in chapters) name]);
  final id = await db.addNovel(
    NovelInfo(slug, title, '', refs.last.url, author: author),
    refs,
    DateTime.now(),
    source: localBookSource,
    inLibrary: false,
  );
  for (final (i, (_, text)) in chapters.indexed) {
    final chapter = (await db.chapter(id, i + 1))!;
    if (chapter.content == null) await db.saveContent(chapter.id, text);
  }
  await db.addToLibrary(id);
  return id;
}

bool _isImage(String name) {
  const extensions = {'.jpg', '.jpeg', '.png', '.webp', '.gif', '.bmp'};
  return !name
          .split('/')
          .any((part) => part.startsWith('.') || part == '__MACOSX') &&
      extensions.contains(path.posix.extension(name).toLowerCase());
}

final _numberOrText = RegExp(r'[0-9]+|[^0-9]+');
final _leadingZeros = RegExp(r'^0+(?=[0-9])');

int _pageOrder(String first, String second) {
  final a = _numberOrText.allMatches(first.toLowerCase()).iterator;
  final b = _numberOrText.allMatches(second.toLowerCase()).iterator;
  while (a.moveNext()) {
    if (!b.moveNext()) return 1;
    var left = a.current[0]!, right = b.current[0]!;
    final l = left.codeUnitAt(0), r = right.codeUnitAt(0);
    if (l >= 48 && l <= 57 && r >= 48 && r <= 57) {
      left = left.replaceFirst(_leadingZeros, '');
      right = right.replaceFirst(_leadingZeros, '');
      final digits = left.length.compareTo(right.length);
      if (digits != 0) return digits;
    }
    final comparison = left.compareTo(right);
    if (comparison != 0) return comparison;
  }
  return b.moveNext() ? -1 : first.compareTo(second);
}

class BookImportPage extends StatefulWidget {
  const BookImportPage({super.key});

  @override
  State<BookImportPage> createState() => _BookImportPageState();
}

class _BookImportPageState extends State<BookImportPage> {
  bool _busy = false;
  int? _novelId;
  String? _error;

  Future<void> _import() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _novelId = null;
      _error = null;
    });
    Directory? scratch;
    try {
      final picked = await FilePicker.pickFile();
      if (picked == null) return;
      if (!_fileExtensions.contains(picked.extension?.toLowerCase())) {
        throw _ImportProblem(t('Choose an EPUB, TXT, or CBZ file.'));
      }
      final localPath = picked.path;
      final File file;
      if (localPath == null) {
        final limit = picked.extension?.toLowerCase() == 'txt'
            ? _textLimit
            : _archiveLimit;
        scratch = await Directory.systemTemp.createTemp('shoko-book-');
        file = File(path.join(scratch.path, 'book'));
        final output = await file.open(mode: FileMode.write);
        var size = 0;
        try {
          await for (final bytes in picked.readAsByteStream()) {
            size += bytes.length;
            if (size > limit) _tooLarge();
            await output.writeFrom(bytes);
          }
        } finally {
          await output.close();
        }
      } else {
        file = File(localPath);
      }
      final id = await importLocalBook(db, file, picked.name);
      libraryChanged.value++;
      if (mounted) setState(() => _novelId = id);
    } on _ImportProblem catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on Exception {
      if (mounted) setState(() => _error = t('Could not read this book file.'));
    } finally {
      try {
        await scratch?.delete(recursive: true);
      } on FileSystemException {
        // The temporary file can also be cleaned up by the system.
      }
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(t('Import a local book'))),
    body: ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text(
          t('Add an EPUB, TXT, or CBZ file from this device to your library.'),
        ),
        const SizedBox(height: 20),
        FilledButton.icon(
          onPressed: _busy ? null : _import,
          icon: const Icon(Symbols.upload_file_rounded),
          label: Text(_busy ? t('Importing book…') : t('Choose file')),
        ),
        if (_busy) const LinearProgressIndicator(),
        if (_error case final error?)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Text(
              error,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (_novelId case final id?)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: OutlinedButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(builder: (_) => NovelPage(novelId: id)),
              ),
              child: Text(t('Open imported book')),
            ),
          ),
      ],
    ),
  );
}
