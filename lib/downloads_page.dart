import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'checker.dart';
import 'db.dart';
import 'l10n.dart';
import 'library_page.dart' show coverImage;
import 'main.dart' show db;
import 'novel_page.dart';
import 'shell.dart' show aboveIsland, libraryChanged, shellTab;
import 'sources.dart' show readsPages;
import 'storage_page.dart';
import 'theme.dart';

/// "8 MB", "1,4 GB": human-readable size, with a decimal comma.
String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  const units = ['KB', 'MB', 'GB'];
  var value = bytes / 1024;
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${value >= 10 ? value.round() : value.toStringAsFixed(1).replaceAll('.', t('.'))} ${units[unit]}';
}

/// Downloads tab (screen 09): how much is stored, what was downloaded, settings.
/// The queue shows the current download (one at a time); pauses between chapters.
class DownloadsPage extends StatefulWidget {
  const DownloadsPage({super.key});

  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<DownloadsPage> {
  List<NovelRow> _all = [];
  List<NovelRow> _novels = [];
  int? _free;
  bool _wifiOnly = false;

  // Bar segment colors (screen 09): accent, blue, green and neutral.
  static const _segColors = [
    null,
    Color(0xFF7FB6D9),
    Color(0xFFA9C48A),
    Color(0xFFCFC8BC),
  ];

  void _tick() => setState(() {});
  Map<int, int> _sizes = {};
  bool _autoDelete = false;

  @override
  void initState() {
    super.initState();
    _load();
    libraryChanged.addListener(_onChanged);
    downloadStatus.addListener(_tick);
    downloadPaused.addListener(_tick);
  }

  @override
  void dispose() {
    libraryChanged.removeListener(_onChanged);
    downloadStatus.removeListener(_tick);
    downloadPaused.removeListener(_tick);
    super.dispose();
  }

  /// Something changed (a page closed, a check ended): only the tab on
  /// screen reads again now; the others do when they come to the front.
  void _onChanged() {
    if (shellTab.value == 3) _load();
  }

  Future<void> _load() async {
    final novels = await db.novels();
    final sizes = await db.downloadSizes();
    final autoDelete = await db.getSetting(autoDeleteReadKey) == '1';
    final wifiOnly = await db.getSetting(wifiOnlyKey) == '1';
    int? free;
    try {
      free = await const MethodChannel(
        'shoko/window',
      ).invokeMethod<int>('free');
    } on PlatformException {
      free = null;
    } on MissingPluginException {
      free = null;
    }
    if (!mounted) return;
    setState(() {
      _all = novels;
      _free = free;
      _wifiOnly = wifiOnly;
      _novels = novels.where((n) => n.downloaded > 0).toList();
      _sizes = sizes;
      _autoDelete = autoDelete;
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = scheme.onSurfaceVariant;
    final total = _sizes.values.fold<int>(0, (a, b) => a + b);
    final chapters = _novels.fold<int>(0, (a, n) => a + n.downloaded);
    // Bar: the three novels taking up the most space and the rest added up.
    final ranked = [..._novels]
      ..sort((a, b) => (_sizes[b.id] ?? 0).compareTo(_sizes[a.id] ?? 0));
    final segs = [
      for (final n in ranked.take(3)) (n.title, _sizes[n.id] ?? 0),
      if (ranked.length > 3)
        (
          t('Other novels'),
          ranked.skip(3).fold<int>(0, (a, n) => a + (_sizes[n.id] ?? 0)),
        ),
    ].where((s) => s.$2 > 0).toList();
    final dl = downloadStatus.value;
    final paused = downloadPaused.value;
    final dlNovel = dl == null
        ? null
        : _all.where((n) => n.id == dl.novelId).firstOrNull;
    return SafeArea(
      bottom: false,
      child: BackToTop(
        bottom: aboveIsland,
        child: ListView(
          padding: EdgeInsets.only(bottom: 130),
          children: [
            ScreenTitle(
              t('Downloads'),
              actions: [
                PopupMenuButton<int>(
                  icon: Icon(Symbols.more_vert_rounded),
                  tooltip: t('More options'),
                  onSelected: (_) async {
                    final n = await db.clearAllReadContent();
                    libraryChanged.value++;
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          n == 0
                              ? t('No read chapters to delete')
                              : n == 1
                              ? t('1 read chapter deleted')
                              : t('{n} read chapters deleted', {'n': n}),
                        ),
                      ),
                    );
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 0,
                      child: Text(t('Delete read chapters')),
                    ),
                  ],
                ),
              ],
            ),
            Container(
              margin: EdgeInsets.fromLTRB(18, 14, 18, 0),
              padding: EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: scheme.surfaceContainer,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        formatBytes(total),
                        style: GoogleFonts.instrumentSerif(
                          fontSize: 32,
                          height: 1,
                        ),
                      ),
                      Text(
                        _free != null
                            ? t('{size} free on the device', {
                                'size': formatBytes(_free!),
                              })
                            : chapters == 1
                            ? t('1 chapter stored')
                            : t('{n} chapters stored', {'n': chapters}),
                        style: TextStyle(fontSize: 12.5, color: muted),
                      ),
                    ],
                  ),
                  if (segs.isNotEmpty) ...[
                    SizedBox(height: 12),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: SizedBox(
                        height: 8,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 2,
                          children: [
                            for (final (i, s) in segs.indexed)
                              Expanded(
                                flex: (s.$2 * 1000 ~/ total).clamp(10, 1000),
                                child: ColoredBox(
                                  color: _segColors[i] ?? scheme.primary,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    SizedBox(height: 12),
                    Wrap(
                      spacing: 14,
                      runSpacing: 6,
                      children: [
                        for (final (i, s) in segs.indexed)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 8,
                                height: 8,
                                decoration: BoxDecoration(
                                  color: _segColors[i] ?? scheme.primary,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              SizedBox(width: 6),
                              ConstrainedBox(
                                constraints: BoxConstraints(maxWidth: 120),
                                child: Text(
                                  s.$1,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 12, color: muted),
                                ),
                              ),
                              Text(
                                ' ${formatBytes(s.$2)}',
                                style: TextStyle(fontSize: 12, color: muted),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            if (dl != null) ...[
              Padding(
                padding: EdgeInsets.fromLTRB(22, 18, 10, 0),
                child: Row(
                  children: [
                    Expanded(child: Text(t('In queue'), style: sectionTitle())),
                    TextButton(
                      onPressed: () => downloadPaused.value = !paused,
                      child: Text(paused ? t('Resume') : t('Pause all')),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(22, 4, 8, 0),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(5),
                      child: SizedBox(
                        width: 44,
                        height: 62,
                        child: dlNovel == null
                            ? ColoredBox(color: palette.selected)
                            : coverImage(
                                dlNovel.coverUrl,
                                dlNovel.cover,
                                dlNovel.source,
                              ),
                      ),
                    ),
                    SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            dl.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          SizedBox(height: 5),
                          Text(
                            paused
                                ? t('Paused {done} of {total}', {
                                    'done': dl.done,
                                    'total': dl.total,
                                  })
                                : t('Downloading {done} of {total}', {
                                    'done': dl.done,
                                    'total': dl.total,
                                  }),
                            style: TextStyle(fontSize: 12.5, color: muted),
                          ),
                          SizedBox(height: 5),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(2),
                            child: LinearProgressIndicator(
                              value: dl.total == 0 ? 0 : dl.done / dl.total,
                              minHeight: 4,
                              backgroundColor: palette.ink(.12),
                              color: paused ? shokoFaint : scheme.primary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: Icon(
                        paused
                            ? Symbols.play_arrow_rounded
                            : Symbols.pause_rounded,
                        fill: 1,
                      ),
                      tooltip: paused ? t('Resume') : t('Pause'),
                      onPressed: () => downloadPaused.value = !paused,
                    ),
                  ],
                ),
              ),
            ],
            Padding(
              padding: EdgeInsets.fromLTRB(22, 18, 10, 0),
              child: Row(
                children: [
                  Expanded(child: Text(t('Downloaded'), style: sectionTitle())),
                  TextButton(
                    style: TextButton.styleFrom(foregroundColor: muted),
                    onPressed: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => const StoragePage(),
                        ),
                      );
                      await _load();
                    },
                    child: Text(t('Manage')),
                  ),
                ],
              ),
            ),
            if (_novels.isEmpty)
              Padding(
                padding: EdgeInsets.symmetric(horizontal: 22, vertical: 4),
                child: Text(
                  t(
                    'Nothing downloaded yet. Use the download button on a novel page.',
                  ),
                  style: TextStyle(fontSize: 13.5, height: 1.5, color: muted),
                ),
              ),
            for (final n in _novels)
              InkWell(
                onTap: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => NovelPage(novelId: n.id),
                    ),
                  );
                  await _load();
                },
                child: Container(
                  margin: EdgeInsets.only(left: 22, right: 14),
                  padding: EdgeInsets.symmetric(vertical: 9),
                  decoration: BoxDecoration(
                    border: Border(bottom: BorderSide(color: palette.ink(.06))),
                  ),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(5),
                        child: SizedBox(
                          width: 44,
                          height: 62,
                          child: coverImage(n.coverUrl, n.cover, n.source),
                        ),
                      ),
                      SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              n.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            SizedBox(height: 3),
                            Text(
                              readsPages(n.source)
                                  ? n.downloaded == 1
                                        ? t('Manga · 1 chapter')
                                        : t('Manga · {n} chapters', {
                                            'n': n.downloaded,
                                          })
                                  : n.downloaded == 1
                                  ? t('Novel · 1 chapter')
                                  : t('Novel · {n} chapters', {
                                      'n': n.downloaded,
                                    }),
                              style: TextStyle(fontSize: 12.5, color: muted),
                            ),
                          ],
                        ),
                      ),
                      SizedBox(width: 14),
                      Text(
                        formatBytes(_sizes[n.id] ?? 0),
                        style: TextStyle(fontSize: 12.5, color: muted),
                      ),
                      SizedBox(width: 14),
                      Icon(
                        Symbols.chevron_right_rounded,
                        size: 20,
                        color: shokoFaint,
                      ),
                    ],
                  ),
                ),
              ),
            SizedBox(height: 22),
            GroupCard(
              children: [
                SettingRow(
                  Symbols.wifi_rounded,
                  t('Download only on Wi-Fi'),
                  toggle: _wifiOnly,
                  onToggle: (v) async {
                    await db.setSetting(wifiOnlyKey, v ? '1' : '0');
                    setState(() => _wifiOnly = v);
                  },
                ),
                SettingRow(
                  Symbols.auto_delete_rounded,
                  t('Delete read chapters'),
                  subtitle: t('Frees up space automatically'),
                  toggle: _autoDelete,
                  onToggle: (v) async {
                    await db.setSetting(autoDeleteReadKey, v ? '1' : '0');
                    setState(() => _autoDelete = v);
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
