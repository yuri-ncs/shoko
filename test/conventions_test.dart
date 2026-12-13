import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shoko/l10n/pt.dart' show pt;
import 'package:shoko/settings_pages.dart' show readerColorChoices;
import 'package:shoko/theme.dart' show readerThemes;

/// Mistakes that already reached the app once, looked for in the source text
/// so they don't come back. A text search doesn't understand code: when a
/// rule is wrong about a file, add the file to that rule's exceptions, with
/// the reason.
void main() {
  final files = {
    for (final f in Directory('lib').listSync(recursive: true))
      if (f is File && f.path.endsWith('.dart'))
        f.path.replaceAll(r'\', '/').replaceFirst('lib/', ''): f
            .readAsStringSync(),
  };

  String where(String path, String src, int at) =>
      'lib/$path:${'\n'.allMatches(src.substring(0, at)).length + 1}';

  /// Where [pattern] shows up, outside the files in [except].
  List<String> found(RegExp pattern, {Map<String, String> except = const {}}) =>
      [
        for (final MapEntry(key: path, value: src) in files.entries)
          if (!except.containsKey(path))
            for (final m in pattern.allMatches(src)) where(path, src, m.start),
      ];

  test('every text in t() has its Portuguese', () {
    // A text changed in English silently lost its translation: the English
    // text is the lookup key.
    const literal = r'''(?:'(?:[^'\\\n]|\\.)*'|"(?:[^"\\\n]|\\.)*")''';
    final call = RegExp(r'\bt\(\s*((?:' + literal + r'\s*)+)[,)]');
    final interpolated = RegExp(r'(?<!\\)\$');
    final missing = <String>[];
    for (final MapEntry(key: path, value: src) in files.entries) {
      if (path.startsWith('l10n/')) continue;
      for (final m in call.allMatches(src)) {
        final raw = m[1]!;
        if (interpolated.hasMatch(raw)) continue; // built at run time
        final text = [
          for (final part in RegExp(literal).allMatches(raw))
            part[0]!
                .substring(1, part[0]!.length - 1)
                .replaceAllMapped(
                  RegExp(r'\\(.)'),
                  (e) => switch (e[1]) {
                    'n' => '\n',
                    't' => '\t',
                    _ => e[1]!,
                  },
                ),
        ].join();
        if (!pt.containsKey(text)) {
          missing.add('${where(path, src, m.start)}: $text');
        }
      }
    }
    expect(
      missing,
      isEmpty,
      reason: 'add each to the matching lib/l10n/pt_*.dart table',
    );
  });

  test('names shown through t(variable) have their Portuguese too', () {
    // The search above only sees t('literal'); these lists reach t() through
    // a variable.
    final names = [
      for (final p in readerThemes(null, null)) p.label,
      for (final (name, _) in readerColorChoices) name,
    ];
    expect(names.where((n) => !pt.containsKey(n)), isEmpty);
  });

  test('no screen reloads by waiting for a page it pushed, when it is a tab '
      'or the page is the reader', () {
    // The reader replaces itself chapter after chapter, so the page that
    // pushed it hears "closed" at the first next chapter and reloads too
    // early (the History screen showed nothing read after that). Use
    // RouteAware's didPopNext, as NovelPage and HistoryPage do. A tab
    // already reloads when any page closes (libraryChanged, main.dart): a
    // reload of its own runs a second time.
    final reload = RegExp(
      r'await Navigator\.push\w*\(([^;]*?)\);\s*(?:await )?'
      r'(?:_load\(\)|libraryChanged\.value\+\+)',
    );
    final wrong = [
      for (final MapEntry(key: path, value: src) in files.entries)
        for (final m in reload.allMatches(src))
          if (src.contains('libraryChanged.addListener') ||
              m[1]!.contains('ReaderPage'))
            where(path, src, m.start),
    ];
    expect(wrong, isEmpty);
  });

  test('both readers record an opened chapter through chapterOpened', () {
    // Each reader kept its own copy, and the manga one lacked "delete after
    // reading".
    expect(
      found(
        RegExp(r'\bdb\.(openChapter|addHistory|clearReadContent)\('),
        except: {'reader_page.dart': 'chapterOpened lives there'},
      ),
      isEmpty,
    );
  });

  test("the History screen's query stays on the History screen", () {
    // It is per chapter, stops at 300 rows and carries a cover in each: the
    // Library sorted by it lost every novel after a long binge on one. Use
    // db.recentlyRead.
    expect(
      found(
        RegExp(r'\bdb\.history\('),
        except: {'history_page.dart': 'its own screen'},
      ),
      isEmpty,
    );
  });

  test('nothing is read from the network without a size limit', () {
    // Pictures come from any HTTPS host a source names: a wrong address that
    // answered with something huge was held whole in memory. Read with
    // readUpTo (source_repo.dart).
    expect(
      found(
        RegExp(r'\.bodyBytes\b(?!\s*=)|\bhttp\.(get|post|read|readBytes)\('),
        except: {
          'translator.dart':
              "the owner's own translation server or ML Kit, not a site",
        },
      ),
      isEmpty,
    );
  });

  test('pictures stay out of the database', () {
    // Covers lived in the novels' rows: every library listing carried them
    // (megabytes per return to a tab), and one over 2 MB failed every listing
    // on Android. Pictures are files next to the chapters (Db.saveCover). The
    // only BLOB column is the old cover one, emptied by version 21.
    final sql = files['db.dart']!;
    expect(
      {for (final m in RegExp(r'(\w+) BLOB\b').allMatches(sql)) m[1]},
      {'cover'},
      reason: 'store pictures as files, not in a BLOB column',
    );
    expect(
      RegExp(r"'cover':(?!\s*null\b)").allMatches(sql),
      isEmpty,
      reason: 'the old cover column is only ever emptied',
    );
  });
}
