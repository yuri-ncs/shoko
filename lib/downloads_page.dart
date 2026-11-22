import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'db.dart';
import 'library_page.dart' show coverImage;
import 'main.dart' show db;
import 'novel_page.dart';
import 'shell.dart' show libraryChanged;
import 'theme.dart';

/// "8 MB", "1,4 GB": tamanho legível, com vírgula decimal.
String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  const units = ['KB', 'MB', 'GB'];
  var value = bytes / 1024;
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${value >= 10 ? value.round() : value.toStringAsFixed(1).replaceAll('.', ',')} ${units[unit]}';
}

/// Aba Downloads (tela 09): quanto está guardado, o que foi baixado e os ajustes.
/// A fila pausável do design não existe ainda: os downloads rodam na tela da obra.
class DownloadsPage extends StatefulWidget {
  const DownloadsPage({super.key});

  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<DownloadsPage> {
  List<NovelRow> _novels = [];
  Map<int, int> _sizes = {};
  bool _autoDelete = false;

  @override
  void initState() {
    super.initState();
    _load();
    libraryChanged.addListener(_load);
  }

  @override
  void dispose() {
    libraryChanged.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final novels = await db.novels();
    final sizes = await db.downloadSizes();
    final autoDelete = await db.getSetting(autoDeleteReadKey) == '1';
    if (!mounted) return;
    setState(() {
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
    return SafeArea(
      bottom: false,
      child: ListView(
        padding: EdgeInsets.only(bottom: 130),
        children: [
          ScreenTitle('Downloads'),
          Container(
            margin: EdgeInsets.fromLTRB(18, 14, 18, 0),
            padding: EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: scheme.surfaceContainer,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  formatBytes(total),
                  style: GoogleFonts.instrumentSerif(fontSize: 32, height: 1),
                ),
                Text(
                  '$chapters ${chapters == 1 ? 'capítulo guardado' : 'capítulos guardados'}',
                  style: TextStyle(fontSize: 12.5, color: muted),
                ),
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(22, 26, 22, 8),
            child: Text('Baixados', style: sectionTitle()),
          ),
          if (_novels.isEmpty)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: 22, vertical: 4),
              child: Text(
                'Nada baixado ainda. Use o botão de download na página de uma obra.',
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
                        child: coverImage(n.coverUrl, n.cover),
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
                            'Novel · ${n.downloaded} ${n.downloaded == 1 ? 'capítulo' : 'capítulos'}',
                            style: TextStyle(fontSize: 12.5, color: muted),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      formatBytes(_sizes[n.id] ?? 0),
                      style: TextStyle(
                        fontSize: 12.5,
                        color: muted,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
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
                Symbols.auto_delete_rounded,
                'Apagar capítulos lidos',
                subtitle: 'Libera espaço automaticamente',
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
    );
  }
}
