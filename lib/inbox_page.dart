import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'db.dart';
import 'l10n.dart';
import 'main.dart' show db;
import 'notifications_page.dart';
import 'novel_page.dart';
import 'theme.dart';

const _filters = [
  ('Everything', null),
  ('Chapters', 'chapters'),
  ('Downloads', 'download'),
  ('System', 'system'),
];

/// Inbox headers: "Today", "This week" and "Earlier".
String _bucket(DateTime at, DateTime now) {
  final days = DateTime(
    now.year,
    now.month,
    now.day,
  ).difference(DateTime(at.year, at.month, at.day)).inDays;
  return days == 0
      ? t('Today')
      : days < 7
      ? t('This week')
      : t('Earlier');
}

/// Relative time for the row: "now", "12 min", "2 h" or the day of the week.
String _ago(DateTime at) {
  final d = DateTime.now().difference(at);
  if (d.inMinutes < 1) return t('now');
  if (d.inHours < 1) return '${d.inMinutes} min';
  if (d.inHours < 24) return '${d.inHours} h';
  if (d.inDays < 7) {
    return t(
      const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][at.weekday - 1],
    );
  }
  return '${at.day.toString().padLeft(2, '0')}/${at.month.toString().padLeft(2, '0')}';
}

/// "Today", "Yesterday" or the date, for the inbox headers.
String dayLabel(DateTime day, DateTime now) {
  final days = DateTime(
    now.year,
    now.month,
    now.day,
  ).difference(DateTime(day.year, day.month, day.day)).inDays;
  if (days == 0) return t('Today');
  if (days == 1) return t('Yesterday');
  const months = [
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
  return t('{day} {month}', {
    'day': day.day,
    'month': t(months[day.month - 1]),
  });
}

/// Screen 17: everything the app notified about, opened from the Home bell.
class InboxPage extends StatefulWidget {
  const InboxPage({super.key});

  @override
  State<InboxPage> createState() => _InboxPageState();
}

class _InboxPageState extends State<InboxPage> {
  List<EventRow> _events = const [];
  int _filter = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final events = await db.events();
    if (mounted) setState(() => _events = events);
  }

  Future<void> _open(EventRow e) async {
    await db.markEventRead(e.id);
    final novelId = e.novelId;
    if (novelId != null && await db.novel(novelId) != null && mounted) {
      await Navigator.push(
        context,
        MaterialPageRoute<void>(builder: (_) => NovelPage(novelId: novelId)),
      );
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final now = DateTime.now();
    final kind = _filters[_filter].$2;
    final shown = _events.where((e) => kind == null || e.kind == kind).toList();
    final unread = _events.where((e) => !e.read).length;
    final rows = <Widget>[];
    String? lastDay;
    for (final e in shown) {
      final day = _bucket(e.createdAt, now);
      if (day != lastDay) {
        rows.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 18, 22, 6),
            child: Text(day, style: GoogleFonts.instrumentSerif(fontSize: 22)),
          ),
        );
        lastDay = day;
      }
      rows.add(
        InkWell(
          onTap: () => _open(e),
          child: Container(
            color: e.read ? null : accent.withValues(alpha: .06),
            padding: const EdgeInsets.fromLTRB(22, 12, 18, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(switch (e.kind) {
                    'download' => Symbols.download_done_rounded,
                    'system' =>
                      e.title.toLowerCase().contains('backup')
                          ? Symbols.backup_rounded
                          : Symbols.report_rounded,
                    _ => Symbols.new_releases_rounded,
                  }, size: 21),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Expanded(
                            child: Text(
                              e.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              // Unread = bold and a dot, never color alone.
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: e.read
                                    ? FontWeight.w500
                                    : FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            _ago(e.createdAt),
                            style: TextStyle(fontSize: 12, color: shokoDim),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        e.body,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.4,
                          color: palette.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Container(
                  width: 8,
                  height: 8,
                  margin: const EdgeInsets.only(top: 6),
                  decoration: BoxDecoration(
                    color: e.read ? Colors.transparent : accent,
                    shape: BoxShape.circle,
                  ),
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
              size: 34,
              t('Notifications'),
              actions: [
                IconButton(
                  icon: const Icon(Symbols.settings_rounded),
                  tooltip: t('Notification settings'),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => const NotificationsPage(),
                    ),
                  ),
                ),
              ],
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(22, 14, 22, 0),
              child: Row(
                children: [
                  for (final (i, (label, _)) in _filters.indexed)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(
                          t(label),
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        selected: i == _filter,
                        showCheckmark: false,
                        shape: StadiumBorder(
                          side: BorderSide(
                            color: i == _filter ? palette.fg : palette.ink(.2),
                          ),
                        ),
                        backgroundColor: Colors.transparent,
                        selectedColor: palette.fg,
                        labelStyle: TextStyle(
                          color: i == _filter ? palette.bg : palette.fg,
                        ),
                        onSelected: (_) => setState(() => _filter = i),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 8, 10, 0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    unread == 0
                        ? t('All read')
                        : unread == 1
                        ? t('1 unread')
                        : t('{n} unread', {'n': unread}),
                    style: TextStyle(fontSize: 12.5, color: palette.muted),
                  ),
                  TextButton(
                    onPressed: unread == 0
                        ? null
                        : () async {
                            await db.markAllEventsRead();
                            await _load();
                          },
                    child: Text(t('Mark all as read')),
                  ),
                ],
              ),
            ),
            Expanded(
              child: shown.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(40),
                        child: Text(
                          t(
                            'Nothing here yet. New chapters and finished downloads show up in this list.',
                          ),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13.5,
                            height: 1.5,
                            color: palette.muted,
                          ),
                        ),
                      ),
                    )
                  : BackToTop(
                      child: ListView(
                        padding: const EdgeInsets.only(bottom: 40),
                        children: rows,
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
