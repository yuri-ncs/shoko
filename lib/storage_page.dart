import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'downloads_page.dart' show formatBytes;
import 'l10n.dart';
import 'main.dart' show db;
import 'shell.dart' show libraryChanged, shellTab;
import 'theme.dart';

/// Screen 34: how much space Shoko takes up and what can be freed.
/// The image cache is the covers stored in the database. The design's cache
/// limit and SD card don't exist here: covers total a few MB, the db is internal.
class StoragePage extends StatefulWidget {
  const StoragePage({super.key});

  @override
  State<StoragePage> createState() => _StoragePageState();
}

class _StoragePageState extends State<StoragePage> {
  int _total = 0, _downloads = 0, _read = 0, _chapters = 0;
  int _covers = 0; // stored covers: the image cache

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final total = await db.fileSize();
    final sizes = await db.downloadSizes();
    final read = await db.readDownloadSize();
    final novels = await db.novels();
    final covers = await db.coversSize();
    if (!mounted) return;
    setState(() {
      _covers = covers;
      _downloads = sizes.values.fold(0, (a, b) => a + b);
      // The file may take a while to shrink after deleting; never show less than the downloads.
      _total = total < _downloads ? _downloads : total;
      _read = read;
      _chapters = novels.fold(0, (a, n) => a + n.downloaded);
    });
  }

  Future<void> _clearRead() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(t('Delete the chapters already read?')),
        content: Text(
          t(
            "The text is downloaded again if you reopen one of them. Progress doesn't change.",
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(t('Cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(t('Delete')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final count = await db.clearAllReadContent();
    libraryChanged.value++;
    await _load();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(t('{n} chapter(s) deleted', {'n': count}))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final rest = _total - _downloads - _covers;
    final data = rest < 0 ? 0 : rest;
    const cacheColor = Color(0xFFE3A94F);
    Widget dot(Color color, String label) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(label, style: TextStyle(fontSize: 12, color: palette.muted)),
      ],
    );
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 40),
          children: [
            PageHeader(t('Storage')),
            Container(
              margin: const EdgeInsets.fromLTRB(16, 14, 16, 0),
              padding: const EdgeInsets.all(16),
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
                    children: [
                      Text(
                        formatBytes(_total),
                        style: GoogleFonts.instrumentSerif(
                          fontSize: 36,
                          height: 1,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        t('used by Shoko'),
                        style: TextStyle(fontSize: 13, color: palette.muted),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: SizedBox(
                      height: 8,
                      child: Row(
                        // Unstretched, the segments get zero height (invisible bar).
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            flex: _downloads + 1,
                            child: ColoredBox(color: accent),
                          ),
                          const SizedBox(width: 2),
                          Expanded(
                            flex: _covers + 1,
                            child: const ColoredBox(color: cacheColor),
                          ),
                          const SizedBox(width: 2),
                          Expanded(
                            flex: data + 1,
                            child: ColoredBox(color: palette.muted),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 14,
                    runSpacing: 6,
                    children: [
                      dot(accent, t('Downloads')),
                      dot(cacheColor, t('Cache')),
                      dot(palette.muted, t('Data and backups')),
                    ],
                  ),
                ],
              ),
            ),
            GroupTitle(
              t('IMAGE CACHE'),
              trailing: t('downloaded again if needed'),
            ),
            GroupCard(
              children: [
                Container(
                  constraints: const BoxConstraints(minHeight: 56),
                  padding: const EdgeInsets.fromLTRB(16, 8, 14, 8),
                  child: Row(
                    children: [
                      Icon(Symbols.image_rounded, color: shokoSoft),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              t('Novel covers'),
                              style: TextStyle(fontSize: 15),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              formatBytes(_covers),
                              style: TextStyle(
                                fontSize: 12.5,
                                color: palette.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (_covers > 0)
                        OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 36),
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            foregroundColor: accentText,
                            side: BorderSide(color: palette.ink(.2)),
                            textStyle: uiText(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          onPressed: () async {
                            await db.clearCovers();
                            await _load();
                          },
                          child: Text(t('Clear')),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            GroupTitle(t('DOWNLOADS')),
            GroupCard(
              children: [
                SettingRow(
                  Symbols.download_done_rounded,
                  t('Downloaded chapters'),
                  subtitle: _chapters == 1
                      ? t('{size} · 1 chapter', {
                          'size': formatBytes(_downloads),
                        })
                      : t('{size} · {n} chapters', {
                          'size': formatBytes(_downloads),
                          'n': _chapters,
                        }),
                  onTap: () {
                    shellTab.value = 3;
                    Navigator.popUntil(context, (route) => route.isFirst);
                  },
                ),
                Container(
                  constraints: const BoxConstraints(minHeight: 56),
                  padding: const EdgeInsets.fromLTRB(16, 8, 14, 8),
                  child: Row(
                    children: [
                      Icon(Symbols.auto_delete_rounded, color: shokoSoft),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              t("Delete the ones I've read"),
                              style: TextStyle(fontSize: 15),
                            ),
                            Text(
                              _read == 0
                                  ? t('Nothing to free')
                                  : t('Frees about {size}', {
                                      'size': formatBytes(_read),
                                    }),
                              style: TextStyle(
                                fontSize: 12.5,
                                color: palette.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 36),
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          foregroundColor: accentText,
                          side: BorderSide(color: palette.ink(.2)),
                          textStyle: uiText(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        onPressed: _read == 0 ? null : _clearRead,
                        child: Text(t('Delete')),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            GroupTitle(t('APP DATA')),
            GroupCard(
              children: [
                Container(
                  constraints: const BoxConstraints(minHeight: 56),
                  padding: const EdgeInsets.fromLTRB(16, 8, 14, 8),
                  child: Row(
                    children: [
                      Icon(Symbols.database_rounded, color: shokoSoft),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              t('Library, progress and history'),
                              style: TextStyle(fontSize: 15),
                            ),
                            Text(
                              t("{size} · can't be cleared here — use Backup", {
                                'size': formatBytes(data),
                              }),
                              style: TextStyle(
                                fontSize: 12.5,
                                color: palette.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
