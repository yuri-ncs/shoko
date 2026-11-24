import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'db.dart';
import 'l10n.dart';
import 'main.dart' show db;
import 'models.dart';
import 'settings_widgets.dart';
import 'shell.dart' show libraryChanged;
import 'sources.dart';
import 'theme.dart';

/// Screen 32: switch a novel's source without losing its place in the library.
/// Searches the title on every enabled source; the user picks the result and
/// the app swaps the chapter list. Left out from the design: "keep on the old
/// source too" and "undo": the novel is the same, only its origin changes.
class MigratePage extends StatefulWidget {
  final int novelId;
  const MigratePage({super.key, required this.novelId});

  @override
  State<MigratePage> createState() => _MigrateState();
}

class _MigrateState extends State<MigratePage> {
  NovelRow? _novel;
  List<SourceResults>? _groups;
  SearchResult? _choice;
  bool _moving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _search();
  }

  Future<void> _search() async {
    final novel = await db.novel(widget.novelId);
    if (novel == null || !mounted) return;
    setState(() {
      _novel = novel;
      _groups = null;
      _error = null;
    });
    final groups = await searchAll(novel.title);
    if (!mounted) return;
    setState(
      () => _groups = [
        for (final g in groups)
          SourceResults(
            g.source,
            // The novel itself, on its current source, is not a destination.
            results: [
              for (final r in g.results)
                if (!(r.sourceId == novel.source && r.slug == novel.slug)) r,
            ],
            error: g.error,
            blocked: g.blocked,
          ),
      ],
    );
  }

  Future<void> _migrate() async {
    final to = _choice;
    final source = to == null ? null : sourceRegistry.byId(to.sourceId);
    if (to == null || source == null) return;
    setState(() {
      _moving = true;
      _error = null;
    });
    try {
      final info = await source.novel(to.slug);
      final chapters = await source.chapters(to.slug);
      await db.migrateNovel(widget.novelId, to.sourceId, info, chapters);
      final image = await source.cover(info.coverUrl);
      if (image != null) await db.saveCover(widget.novelId, image);
      libraryChanged.value++;
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            t('Now comes from {source}: {n} chapters', {
              'source': source.name,
              'n': chapters.length,
            }),
          ),
        ),
      );
      Navigator.pop(context, true);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _moving = false;
        _error = switch (e) {
          FetchException(:final message) => message,
          ParseException(:final message) => message,
          StateError(:final message) => message,
          _ => '$e',
        };
      });
    }
  }

  Widget _option(SearchResult r) {
    final on = identical(r, _choice);
    return InkWell(
      onTap: _moving ? null : () => setState(() => _choice = r),
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.fromLTRB(14, 8, 16, 8),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: palette.ink(.05))),
        ),
        child: Row(
          children: [
            Icon(
              on
                  ? Symbols.radio_button_checked_rounded
                  : Symbols.radio_button_unchecked_rounded,
              color: on ? accent : shokoFaint,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                r.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 15),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final novel = _novel;
    final groups = _groups;
    final current = novel == null ? null : sourceRegistry.byId(novel.source);
    final any = groups?.any((g) => g.results.isNotEmpty) ?? false;
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 44),
          children: [
            PageHeader(t('Migrate novel'), size: 32),
            if (novel != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 10, 22, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      novel.title,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Icon(
                          current == null
                              ? Symbols.error_rounded
                              : Symbols.public_rounded,
                          size: 16,
                          color: current == null ? accentText : palette.muted,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          current == null
                              ? t('No source · the current one was removed')
                              : t('Currently comes from {source}', {
                                  'source': current.name,
                                }),
                          style: TextStyle(fontSize: 13, color: palette.muted),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            GroupTitle(t('WHERE TO'), trailing: t('searched on every source')),
            if (groups == null)
              for (var i = 0; i < 3; i++) const SkeletonRow()
            else if (!any)
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 6, 22, 0),
                child: Text(
                  groups.isEmpty
                      ? t('No enabled source to search.')
                      : t('No other source has this novel under this title.'),
                  style: TextStyle(fontSize: 14, color: shokoSoft),
                ),
              )
            else
              for (final g in groups)
                if (g.results.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 8, 22, 6),
                    child: Text(
                      '${g.source.name} · ${g.source.lang.toUpperCase()}',
                      style: TextStyle(fontSize: 12.5, color: palette.muted),
                    ),
                  ),
                  GroupCard(
                    children: [for (final r in g.results.take(6)) _option(r)],
                  ),
                ],
            for (final g in groups ?? const <SourceResults>[])
              if (g.error != null)
                SettingNote(
                  g.blocked
                      ? t('{source} asked for browser verification.', {
                          'source': g.source.name,
                        })
                      : t('{source} did not respond.', {
                          'source': g.source.name,
                        }),
                ),
            SettingNote(
              t(
                'These come along: category, alerts, history and the reading position (by chapter position). The downloaded chapters were from the old source and are deleted; download them again from the new one.',
              ),
            ),
            if (_error != null)
              SettingNote(t('Could not migrate: {error}', {'error': _error})),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 20, 22, 0),
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                ),
                onPressed: _choice == null || _moving ? null : _migrate,
                icon: const Icon(Symbols.swap_horiz_rounded, size: 20),
                label: Text(
                  _moving
                      ? t('Migrating and checking chapters…')
                      : t('Migrate'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
