import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'db.dart';
import 'l10n.dart';

const readerGesturesKey = 'reader_gestures';
const readerOverridesKey = 'reader_overrides';

/// Per-book overrides fall back to the app preferences until changed.
class BookPreferences {
  final Db db;
  final String book;
  final Map<String, dynamic> entries;

  BookPreferences._(this.db, this.book, this.entries);
  static Future<BookPreferences> load(Db db, NovelRow? novel) async {
    final raw = await db.getSetting(readerOverridesKey);
    final books = raw == null
        ? <String, dynamic>{}
        : jsonDecode(raw) as Map<String, dynamic>;
    return BookPreferences._(
      db,
      jsonEncode([novel?.source, novel?.slug]),
      books,
    );
  }

  bool get enabled => entries.containsKey(book);
  Future<String?> get(String key) async {
    final prefs = entries[book] as Map?;
    if (prefs != null && prefs.containsKey(key)) return prefs[key] as String?;
    return db.getSetting(key);
  }

  Future<void> enable(bool value) {
    if (value) {
      entries[book] = <String, String?>{};
    } else {
      entries.remove(book);
    }
    return db.setSetting(readerOverridesKey, jsonEncode(entries));
  }

  Future<void> set(String key, String? value) {
    if (!enabled) {
      return value == null ? db.deleteSetting(key) : db.setSetting(key, value);
    }
    entries[book][key] = value;
    return db.setSetting(readerOverridesKey, jsonEncode(entries));
  }
}

int minutesLeft(int words, double fraction) =>
    (words * (1 - fraction.clamp(0, 1)) / 220).ceil();

List<int> matchingParagraphs(List<String> paragraphs, String query) {
  final needle = query.trim().toLowerCase();
  if (needle.isEmpty) return [];
  return [
    for (final (i, text) in paragraphs.indexed)
      if (text.toLowerCase().contains(needle)) i,
  ];
}

class ChapterSearch extends StatefulWidget {
  final List<String> paragraphs;
  const ChapterSearch(this.paragraphs, {super.key});
  @override
  State<ChapterSearch> createState() => _ChapterSearchState();
}

class _ChapterSearchState extends State<ChapterSearch> {
  String query = '';
  @override
  Widget build(BuildContext context) {
    final results = matchingParagraphs(widget.paragraphs, query);
    return Scaffold(
      appBar: AppBar(title: Text(t('Find in chapter'))),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.all(16),
              child: TextField(
                autofocus: true,
                onChanged: (s) => setState(() => query = s.trim()),
                decoration: InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: t('Find in chapter'),
                ),
              ),
            ),
            if (query.isNotEmpty)
              Text(t('{n} matching paragraphs', {'n': results.length})),
            Expanded(
              child: ListView.builder(
                itemCount: results.length,
                itemBuilder: (_, index) {
                  final i = results[index];
                  final text = widget.paragraphs[i];
                  final offset = text.toLowerCase().indexOf(
                    query.toLowerCase(),
                  );
                  return ListTile(
                    leading: Text('${i + 1}'),
                    title: Text(
                      offset > 36 ? '…${text.substring(offset - 36)}' : text,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => Navigator.pop(context, i),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
