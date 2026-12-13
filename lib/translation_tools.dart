import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'checker.dart' show downloadAllowed, translatesSource;
import 'db.dart';
import 'l10n.dart';
import 'source.dart';
import 'sources.dart' show readsPages, sourceRegistry;
import 'translator.dart';

typedef _WarmRequest = (int afterOrd, Future<void> Function()? prefetchNext);
final _warmRequests = <(Db, int), _WarmRequest>{};
final _warmingNovels = <(Db, int)>{};

/// Chapter text fetches shared by the reader and translation ahead.
final prefetchingChapterContent = <int, Future<void>>{};

/// Translates the next configured number of chapters in order. Moving forward
/// while a job is active updates the range after the current chapter finishes.
Future<void> warmTranslations(
  Db db, {
  required int novelId,
  required int afterOrd,
  Future<void> Function()? prefetchNext,
}) async {
  final key = (db, novelId);
  _warmRequests[key] = (afterOrd, prefetchNext);
  if (!_warmingNovels.add(key)) return;
  try {
    for (
      var request = _warmRequests.remove(key);
      request != null;
      request = _warmRequests.remove(key)
    ) {
      try {
        final limit = await translateAhead(db);
        if (limit == 0) continue;
        final translate = await autoTranslator(db, novelId: novelId);
        if (translate == null) continue;
        final novel = await db.novel(novelId);
        if (novel == null) continue;
        final source = sourceRegistry.byId(novel.source);
        if (readsPages(novel.source) ||
            (source != null &&
                !translatesSource(source, await translateTo(db)))) {
          continue;
        }
        await request.$2?.call();
        final chapters = await db.chapterTitles(
          novelId,
          from: request.$1 + 1,
          limit: limit,
        );
        for (final (ord, _) in chapters) {
          if (_warmRequests.containsKey(key)) break;
          if (await db.getSetting(autoTranslateKey) != '1' ||
              await translateAhead(db) == 0) {
            break;
          }
          final row = await db.chapter(novelId, ord);
          if (row == null || row.translated != null) continue;
          final job = inFlightTranslations[row.id];
          if (job != null) {
            await job;
            continue;
          }
          final pending = _warmChapter(db, source, row, translate);
          inFlightTranslations[row.id] = pending;
          try {
            await pending;
          } finally {
            inFlightTranslations.remove(row.id);
          }
        }
      } on Exception catch (e) {
        await db.addLog(
          logWarning,
          t('Translation'),
          t('next chapter: {error}', {'error': e}),
        );
      }
    }
  } finally {
    _warmingNovels.remove(key);
  }
}

Future<void> _warmChapter(
  Db db,
  Source? source,
  ChapterRow row,
  Future<String> Function(String) translate,
) async {
  var content = row.content;
  try {
    if (content == null) {
      if (source == null || !await downloadAllowed(db)) return;
      await (prefetchingChapterContent[row.id] ??= () async {
        try {
          final fetched = await source.chapter(row.url);
          await db.saveContent(row.id, fetched.text, published: fetched.date);
        } on Exception catch (e) {
          // An open reader waiting on the fetch can retry as usual.
          await db.addLog(
            logWarning,
            t('Translation'),
            t('next chapter: {error}', {'error': e}),
          );
        } finally {
          prefetchingChapterContent.remove(row.id);
        }
      }());
      content = (await db.chapter(row.novelId, row.ord))?.content;
      if (content == null) return;
    }
    await db.saveTranslation(row.id, await translate(content));
  } on Exception catch (e) {
    // Readers awaiting this job can still open the original. The log keeps
    // the reason when the chapter was warmed in the background.
    await db.addLog(
      logWarning,
      t('Translation'),
      t('next chapter: {error}', {'error': e}),
    );
  }
}

/// Side-by-side view of an existing chapter translation, with controls for
/// retranslating individual paragraphs when the paragraph counts line up.
class TranslationToolsPage extends StatefulWidget {
  final Db db;
  final ChapterRow chapter;

  const TranslationToolsPage({
    super.key,
    required this.db,
    required this.chapter,
  });

  @override
  State<TranslationToolsPage> createState() => _TranslationToolsPageState();
}

class _TranslationToolsPageState extends State<TranslationToolsPage> {
  late final _original = widget.chapter.content ?? '';
  late final _source = _paragraphs(_original);
  late String _translation = widget.chapter.translated ?? '';
  int? _processing;

  static final _paragraph = RegExp(r'\S[\s\S]*?(?=\n[ \t]*\n|$)');

  static List<Match> _paragraphs(String text) =>
      _paragraph.allMatches(text).toList();

  Future<void> _retranslate(int index, Match current) async {
    if (_processing != null) return;
    setState(() => _processing = index);
    final chapter = widget.chapter;
    final db = widget.db;
    try {
      final translate = await currentTranslator(
        db,
        novelId: chapter.novelId,
        reportProgress: false,
      );
      if (translate == null) {
        _say(t('Choose a translator in Profile › Chapter translation'));
        return;
      }
      final result = await translate(_source[index][0]!.trimRight());
      if (_paragraphs(result).length != 1) {
        _say(t('The translator returned a different paragraph layout'));
        return;
      }
      final latest = await db.chapter(chapter.novelId, chapter.ord);
      if (latest?.id != chapter.id ||
          latest?.content != _original ||
          latest?.translated != _translation) {
        _say(t('This chapter changed. Reopen the comparison to try again.'));
        return;
      }
      final next = _translation.replaceRange(
        current.start,
        current.start + current[0]!.trimRight().length,
        result.trim(),
      );
      await db.saveTranslation(chapter.id, next);
      if (mounted) setState(() => _translation = next);
    } on Exception catch (e) {
      _say(
        t('Could not translate: {error}', {
          'error': e is TranslateException ? e.message : e,
        }),
      );
    } finally {
      if (mounted) setState(() => _processing = null);
    }
  }

  void _say(String message) {
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final translated = _paragraphs(_translation);
    final aligned = _source.length == translated.length;
    final style = Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.5);
    final columns = [t('Original chapter'), t('Translation')];
    return Scaffold(
      appBar: AppBar(title: Text(t('Compare translations'))),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Row(
                spacing: 16,
                children: [
                  for (final title in columns)
                    Expanded(
                      child: Text(
                        title,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                    ),
                ],
              ),
            ),
            const Divider(height: 1),
            if (!aligned)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  t(
                    'Individual retranslation requires matching paragraph counts.',
                  ),
                ),
              ),
            Expanded(
              child: aligned
                  ? ListView.separated(
                      padding: const EdgeInsets.all(16),
                      itemCount: _source.length,
                      separatorBuilder: (_, _) => const Divider(height: 24),
                      itemBuilder: (context, i) => Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 16,
                        children: [
                          Expanded(
                            child: Text(
                              _source[i][0]!.trimRight(),
                              style: style,
                            ),
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  translated[i][0]!.trimRight(),
                                  style: style,
                                ),
                                if (_processing == i)
                                  const Padding(
                                    padding: EdgeInsets.only(top: 8),
                                    child: SizedBox.square(
                                      dimension: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    ),
                                  )
                                else
                                  IconButton(
                                    tooltip: t('Retranslate paragraph'),
                                    icon: const Icon(Symbols.refresh_rounded),
                                    onPressed: _processing == null
                                        ? () => _retranslate(i, translated[i])
                                        : null,
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    )
                  : Row(
                      children: [
                        for (final text in [_original, _translation])
                          Expanded(
                            child: ListView(
                              padding: const EdgeInsets.all(16),
                              children: [Text(text, style: style)],
                            ),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
