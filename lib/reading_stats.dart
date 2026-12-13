import 'dart:math' show max;

import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'db.dart';
import 'history_page.dart';
import 'l10n.dart';
import 'library_page.dart' show coverImage;
import 'main.dart' show db;
import 'novel_page.dart';
import 'settings_widgets.dart' show SegBar;
import 'theme.dart';

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];
const _week = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

String _date(DateTime d) => '${d.day} ${t(_months[d.month - 1])}';
String _chapters(int count) =>
    count == 1 ? t('1 chapter') : t('{n} chapters', {'n': count});
String _dayName(DateTime d) => t(_week[d.weekday - 1]);
String _key(DateTime d) => d.toIso8601String().substring(0, 10);

class ReadingStatsPage extends StatefulWidget {
  const ReadingStatsPage({super.key});

  @override
  State<ReadingStatsPage> createState() => _ReadingStatsState();
}

class _ReadingStatsState extends State<ReadingStatsPage> {
  DateTime _now = DateTime.now();
  int _back = 0;
  bool _monthly = false;
  late Future<ReadingStats> _stats = _load();

  // Construct local midnights instead of subtracting 24 hours across DST.
  DateTime get _from => _monthly
      ? DateTime(_now.year, _now.month - _back)
      : DateTime(_now.year, _now.month, _now.day - 6 - 7 * _back);
  DateTime get _until => _monthly
      ? DateTime(_from.year, _from.month + 1)
      : DateTime(_from.year, _from.month, _from.day + 7);
  Future<ReadingStats> _load() => db.readingStats(from: _from, until: _until);

  void _refresh({int? back, bool? monthly}) {
    if (!mounted) return;
    setState(() {
      _now = DateTime.now();
      _back = back ?? _back;
      _monthly = monthly ?? _monthly;
      _stats = _load();
    });
  }

  Future<void> _open(Widget page) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => page),
    );
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final start = _from;
    final end = _until;
    final last = DateTime(end.year, end.month, end.day - 1);
    final range = _monthly
        ? '${t(_months[start.month - 1])} ${start.year}'
        : '${_date(start)}${start.year != last.year ? " ${start.year}" : ""} – ${_date(last)} ${last.year}';
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 660),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PageHeader(
                  t('Reading statistics'),
                  actions: [
                    IconButton(
                      tooltip: t('History'),
                      onPressed: () => _open(const HistoryPage()),
                      icon: const Icon(Symbols.history_rounded),
                    ),
                  ],
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.only(top: 12, bottom: 32),
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: SegBar(
                          [t('7 days'), t('Month')],
                          _monthly ? 1 : 0,
                          (i) => _refresh(back: 0, monthly: i == 1),
                          height: 44,
                          fontSize: 14,
                          track: palette.surface,
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
                        child: Row(
                          children: [
                            IconButton(
                              tooltip: t('Previous period'),
                              onPressed: () => _refresh(back: _back + 1),
                              icon: const Icon(Symbols.chevron_left_rounded),
                            ),
                            Expanded(
                              child: Text(
                                range,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: t('Next period'),
                              onPressed: _back == 0
                                  ? null
                                  : () => _refresh(back: _back - 1),
                              icon: const Icon(Symbols.chevron_right_rounded),
                            ),
                          ],
                        ),
                      ),
                      FutureBuilder<ReadingStats>(
                        future: _stats,
                        builder: (context, snapshot) {
                          if (snapshot.hasError) {
                            return Column(
                              children: [
                                Text(t('Could not load history')),
                                TextButton(
                                  onPressed: () => _refresh(),
                                  child: Text(t('Try again')),
                                ),
                              ],
                            );
                          }
                          final stats = snapshot.data;
                          if (stats == null ||
                              snapshot.connectionState !=
                                  ConnectionState.done) {
                            return const Padding(
                              padding: EdgeInsets.all(42),
                              child: Center(child: CircularProgressIndicator()),
                            );
                          }
                          return _content(stats, start, last);
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _content(ReadingStats stats, DateTime start, DateTime last) {
    final days = List.generate(
      _monthly ? last.day : 7,
      (i) => DateTime(start.year, start.month, start.day + i),
    );
    final counts = [for (final day in days) stats.days[_key(day)] ?? 0];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Activity(
          key: ValueKey((start, _monthly)),
          days: days,
          counts: counts,
          today: _now,
        ),
        if (stats.top.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 24, 22, 0),
            child: Text(
              stats.chapters == 0
                  ? t('Open a chapter to start your reading history.')
                  : t('No chapters opened in this period.'),
              style: TextStyle(color: shokoSoft, height: 1.4),
            ),
          )
        else ...[
          _Heading(t('Most read')),
          for (final book in stats.top) _book(book),
        ],
        _Heading(t('All history')),
        GroupCard(
          children: [
            for (final (label, value) in [
              (t('Books opened'), stats.books),
              (t('Chapters opened'), stats.chapters),
              (t('Chapters finished'), stats.finished),
            ])
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        label,
                        style: TextStyle(color: shokoSoft, fontSize: 14),
                      ),
                    ),
                    Text(
                      '$value',
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 18,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 14, 22, 0),
          child: Text(
            t(
              'Each chapter in history counts once, on the last day you opened it. Anonymous reading is excluded.',
            ),
            style: TextStyle(fontSize: 12.5, height: 1.5, color: shokoSoft),
          ),
        ),
      ],
    );
  }

  Widget _book(RankedBook book) => InkWell(
    onTap: () => _open(NovelPage(novelId: book.id)),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 8),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              width: 42,
              height: 60,
              child: coverImage(book.coverUrl, book.cover, book.source),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  book.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _chapters(book.chapters),
                  style: TextStyle(color: shokoSoft, fontSize: 13),
                ),
              ],
            ),
          ),
          Icon(Symbols.chevron_right_rounded, color: shokoDim),
        ],
      ),
    ),
  );
}

class _Heading extends StatelessWidget {
  final String label;
  const _Heading(this.label);
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(22, 22, 22, 8),
    child: Text(
      label,
      style: GoogleFonts.instrumentSerif(fontSize: 28, height: 1.12),
    ),
  );
}

class _Activity extends StatefulWidget {
  final List<DateTime> days;
  final List<int> counts;
  final DateTime today;
  const _Activity({
    super.key,
    required this.days,
    required this.counts,
    required this.today,
  });
  @override
  State<_Activity> createState() => _ActivityState();
}

class _ActivityState extends State<_Activity> {
  int? _selected;
  Widget _spine(
    DateTime day,
    int count,
    bool picked,
    double strength,
    Color fill,
  ) => Column(
    mainAxisAlignment: MainAxisAlignment.end,
    children: [
      SizedBox(
        height:
            (widget.counts.any((n) => n > 0) ? 112 : 24) +
            MediaQuery.textScalerOf(context).scale(16),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                '$count',
                style: TextStyle(
                  fontSize: 13,
                  color: picked ? accentText : shokoSoft,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(height: 6),
            // A pair of binding lines makes the seven bars read like book spines.
            TweenAnimationBuilder<double>(
              tween: Tween(begin: .25, end: 1),
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 420),
              curve: Curves.easeOutCubic,
              builder: (_, v, _) => Container(
                width: 26,
                height: count == 0 ? 3 : max(7.0, strength * 96 * v),
                decoration: BoxDecoration(
                  color: count == 0
                      ? palette.ink(.18)
                      : picked
                      ? accent
                      : fill,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(5),
                  ),
                ),
                child: strength * v > .26
                    ? Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Column(
                          children: [
                            for (var j = 0; j < 2; j++)
                              Container(
                                height: 1.5,
                                margin: const EdgeInsets.only(bottom: 2),
                                color: palette.surface.withValues(alpha: .55),
                              ),
                          ],
                        ),
                      )
                    : null,
              ),
            ),
          ],
        ),
      ),
      Container(height: 1, color: palette.ink(.2)),
      Padding(
        padding: const EdgeInsets.only(top: 8),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            _dayName(day),
            style: TextStyle(
              fontSize: 12,
              color: picked ? accentText : shokoSoft,
            ),
          ),
        ),
      ),
      FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          '${day.day}',
          style: TextStyle(
            fontWeight: FontWeight.w600,
            color: picked ? accentText : palette.fg,
          ),
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final days = widget.days;
    final counts = widget.counts;
    final weekly = days.length == 7;
    final peak = counts.reduce(max);
    final active = counts.where((n) => n > 0).length;
    final total = counts.fold(0, (a, b) => a + b);
    final selected = _selected;
    final offset = weekly ? 0 : days.first.weekday - 1;
    final summary = t('{chapters} in {days}', {
      'chapters': _chapters(total),
      'days': active == 1 ? t('1 day') : t('{n} days', {'n': active}),
    });
    Widget cell(int i) {
      final day = days[i];
      final count = counts[i];
      final future = day.isAfter(widget.today);
      final picked = selected == i;
      final strength = peak == 0 ? 0.0 : count / peak;
      final label = '${_dayName(day)}, ${_date(day)} · ${_chapters(count)}';
      final fill = count == 0
          ? palette.ink(.07)
          : Color.lerp(palette.surface, accent, .28 + .72 * strength)!;
      return Semantics(
        label: future ? _date(day) : label,
        selected: picked,
        button: !future,
        child: InkWell(
          onTap: future
              ? null
              : () => setState(() => _selected = picked ? null : i),
          borderRadius: BorderRadius.circular(10),
          child: ExcludeSemantics(
            child: weekly
                ? _spine(day, count, picked, strength, fill)
                : Container(
                    margin: const EdgeInsets.all(2),
                    height: max(
                      44.0,
                      MediaQuery.textScalerOf(context).scale(18),
                    ),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: future ? null : fill,
                      borderRadius: BorderRadius.circular(9),
                      border: picked
                          ? Border.all(color: palette.fg, width: 2)
                          : DateUtils.isSameDay(day, widget.today)
                          ? Border.all(color: accentText, width: 1.5)
                          : null,
                    ),
                    child: Text(
                      '${day.day}',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: future
                            ? shokoDim
                            : count == 0
                            ? shokoSoft
                            : fill.computeLuminance() > .18
                            ? Colors.black
                            : Colors.white,
                      ),
                    ),
                  ),
          ),
        ),
      );
    }

    return GroupCard(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 18, 14, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Text(
                  peak == 0 ? t('No activity yet') : summary,
                  style: GoogleFonts.instrumentSerif(
                    fontSize: 30,
                    height: 1.15,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              if (!weekly)
                Row(
                  children: [
                    for (final day in _week)
                      Expanded(
                        child: Center(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              t(day),
                              style: TextStyle(color: shokoSoft, fontSize: 12),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              for (var row = 0; row < days.length + offset; row += 7)
                Row(
                  children: [
                    for (var col = 0; col < 7; col++)
                      Expanded(
                        child:
                            row + col < offset ||
                                row + col >= offset + days.length
                            ? const SizedBox()
                            : cell(row + col - offset),
                      ),
                  ],
                ),
              if (!weekly && peak > 0)
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 10, 6, 0),
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 4,
                    children: [
                      Text(
                        t('Fewer'),
                        style: TextStyle(fontSize: 12, color: shokoSoft),
                      ),
                      for (final level in [.28, .52, .76, 1.0])
                        Container(
                          width: 12,
                          height: 12,
                          decoration: BoxDecoration(
                            color: Color.lerp(palette.surface, accent, level),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      Text(
                        t('More'),
                        style: TextStyle(fontSize: 12, color: shokoSoft),
                      ),
                    ],
                  ),
                ),
              if (peak > 0 || selected != null) ...[
                const SizedBox(height: 16),
                Builder(
                  builder: (_) {
                    final i = selected ?? counts.lastIndexOf(peak);
                    return Semantics(
                      liveRegion: true,
                      child: Row(
                        children: [
                          const SizedBox(width: 6),
                          Icon(
                            selected == null
                                ? Symbols.trending_up_rounded
                                : Symbols.calendar_today_rounded,
                            color: accentText,
                            size: 19,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              selected == null
                                  ? t('Peak on {date} · {chapters}', {
                                      'date': _date(days[i]),
                                      'chapters': _chapters(peak),
                                    })
                                  : '${_dayName(days[i])}, ${_date(days[i])} · ${_chapters(counts[i])}',
                              style: TextStyle(color: shokoSoft, fontSize: 13),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
