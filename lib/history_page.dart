import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'db.dart';
import 'inbox_page.dart' show dayLabel;
import 'l10n.dart';
import 'library_page.dart' show coverImage;
import 'main.dart' show db;
import 'reader_page.dart';
import 'shell.dart' show pageRoutes;
import 'shelves.dart';
import 'theme.dart';

/// Screen 25: what was read, by day, and the incognito mode switch.
class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> with RouteAware {
  List<HistoryRow> _rows = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute) pageRoutes.subscribe(this, route);
  }

  /// Back from the reader, after however many chapters (it replaces itself,
  /// so the page it pushed is gone long before).
  @override
  void didPopNext() => _load();

  @override
  void dispose() {
    pageRoutes.unsubscribe(this);
    super.dispose();
  }

  Future<void> _load() async {
    final rows = await db.history();
    if (mounted) setState(() => _rows = rows);
  }

  Future<void> _clear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(t('Clear the history?')),
        content: Text(t('The reading progress of the novels does not change.')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(t('Cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(t('Clear')),
          ),
        ],
      ),
    );
    if (ok == true) {
      await db.clearHistory();
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final now = DateTime.now();
    final anon = anonymous.value;
    final items = <Widget>[];
    String? lastDay;
    for (final h in _rows) {
      final day = dayLabel(h.readAt, now);
      if (day != lastDay) {
        items.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 20, 22, 6),
            child: Text(day, style: GoogleFonts.instrumentSerif(fontSize: 22)),
          ),
        );
        lastDay = day;
      }
      items.add(
        InkWell(
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => ReaderPage(novelId: h.novelId, ord: h.ord),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 8, 8, 8),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: SizedBox(
                    width: 40,
                    height: 56,
                    child: coverImage(h.coverUrl, h.cover, h.source),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        h.novelTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        // The query answers 'finished' for a chapter read to the end.
                        '${t('Ch. {n}', {'n': chapterNo(h.ord, h.title)})}${h.progress.isEmpty ? '' : ' · ${h.progress == 'finished' ? t('finished') : h.progress}'} · ${h.readAt.hour.toString().padLeft(2, '0')}:${h.readAt.minute.toString().padLeft(2, '0')}',
                        style: TextStyle(fontSize: 12.5, color: palette.muted),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: Icon(Symbols.close_rounded, size: 20, color: shokoDim),
                  tooltip: t('Remove from history'),
                  onPressed: () async {
                    await db.deleteHistory(h.id);
                    await _load();
                  },
                ),
              ],
            ),
          ),
        ),
      );
    }
    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PageHeader(
              t('History'),
              actions: [
                IconButton(
                  icon: const Icon(Symbols.delete_sweep_rounded),
                  tooltip: t('Clear history'),
                  onPressed: _rows.isEmpty ? null : _clear,
                ),
              ],
            ),
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              margin: const EdgeInsets.fromLTRB(16, 14, 16, 0),
              padding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
              decoration: BoxDecoration(
                color: anon
                    ? accent.withValues(alpha: .14)
                    : scheme.surfaceContainer,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(
                children: [
                  const Icon(Symbols.visibility_off_rounded),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          t('Anonymous mode'),
                          style: const TextStyle(fontSize: 15),
                        ),
                        Text(
                          t('Saves neither history nor progress'),
                          style: TextStyle(
                            fontSize: 12.5,
                            color: palette.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  ShokoSwitch(
                    value: anon,
                    onChanged: (v) => setState(() => anonymous.value = v),
                  ),
                ],
              ),
            ),
            if (anon)
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 10, 22, 0),
                child: Text(
                  t(
                    'On — what you read now does not go in here. It turns itself off when the app closes.',
                  ),
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.45,
                    color: accentText,
                  ),
                ),
              ),
            Expanded(
              child: AnimatedOpacity(
                opacity: anon ? .4 : 1,
                duration: const Duration(milliseconds: 200),
                child: _rows.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(30, 70, 30, 0),
                        child: Column(
                          children: [
                            Icon(
                              Symbols.history_rounded,
                              size: 34,
                              color: shokoFaint,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              t('History is clear'),
                              style: GoogleFonts.instrumentSerif(fontSize: 24),
                            ),
                          ],
                        ),
                      )
                    : BackToTop(
                        child: ListView(
                          padding: const EdgeInsets.only(bottom: 40),
                          children: items,
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
