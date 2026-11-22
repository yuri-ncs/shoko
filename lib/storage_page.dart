import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'downloads_page.dart' show formatBytes;
import 'main.dart' show db;
import 'shell.dart' show libraryChanged, shellTab;
import 'theme.dart';

/// Tela 34: quanto o Shoko ocupa e o que dá para liberar.
/// Não há cache de imagens em disco (as capas ficam no banco), nem cartão SD.
class StoragePage extends StatefulWidget {
  const StoragePage({super.key});

  @override
  State<StoragePage> createState() => _StoragePageState();
}

class _StoragePageState extends State<StoragePage> {
  int _total = 0, _downloads = 0, _read = 0, _chapters = 0;
  int _deviceFree = 0, _deviceTotal = 0; // do armazenamento do aparelho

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
    var free = 0, deviceTotal = 0;
    try {
      const channel = MethodChannel('shoko/window');
      free = await channel.invokeMethod<int>('free') ?? 0;
      deviceTotal = await channel.invokeMethod<int>('total') ?? 0;
    } on PlatformException {
      // sem a informação, o bloco "No aparelho" não aparece
    } on MissingPluginException {
      // idem (testes, outra plataforma)
    }
    if (!mounted) return;
    setState(() {
      _deviceFree = free;
      _deviceTotal = deviceTotal;
      _downloads = sizes.values.fold(0, (a, b) => a + b);
      // O arquivo pode demorar a encolher depois de apagar; nunca mostrar menos que os downloads.
      _total = total < _downloads ? _downloads : total;
      _read = read;
      _chapters = novels.fold(0, (a, n) => a + n.downloaded);
    });
  }

  Future<void> _clearRead() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Apagar os capítulos já lidos?'),
        content: const Text(
          'O texto é baixado de novo se você reabrir um deles. O progresso não muda.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Apagar'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final count = await db.clearAllReadContent();
    libraryChanged.value++;
    await _load();
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('$count capítulo(s) apagado(s)')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final data = _total - _downloads;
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
            const PageHeader('Armazenamento'),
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
                        'usados pelo Shoko',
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
                        // Sem esticar, os segmentos ficam com altura zero (barra invisível).
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            flex: _downloads + 1,
                            child: ColoredBox(color: accent),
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
                      dot(accent, 'Downloads'),
                      dot(palette.muted, 'Dados'),
                    ],
                  ),
                  if (_deviceTotal > 0) ...[
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'No aparelho',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          '${formatBytes(_deviceFree)} livres de ${formatBytes(_deviceTotal)}',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: palette.muted,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Semantics(
                      label:
                          '${((_deviceTotal - _deviceFree) * 100 / _deviceTotal).round()}% do aparelho em uso',
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: (_deviceTotal - _deviceFree) / _deviceTotal,
                          minHeight: 8,
                          backgroundColor: palette.ink(.12),
                          color: shokoSoft,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const GroupTitle('DOWNLOADS'),
            GroupCard(
              children: [
                SettingRow(
                  Symbols.download_done_rounded,
                  'Capítulos baixados',
                  subtitle:
                      '${formatBytes(_downloads)} · $_chapters ${_chapters == 1 ? 'capítulo' : 'capítulos'}',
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
                            const Text(
                              'Apagar os que já li',
                              style: TextStyle(fontSize: 15),
                            ),
                            Text(
                              _read == 0
                                  ? 'Nada para liberar'
                                  : 'Libera cerca de ${formatBytes(_read)}',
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
                          textStyle: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        onPressed: _read == 0 ? null : _clearRead,
                        child: const Text('Apagar'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const GroupTitle('DADOS DO APP'),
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
                            const Text(
                              'Biblioteca, progresso e capas',
                              style: TextStyle(fontSize: 15),
                            ),
                            Text(
                              '${formatBytes(data)} · não dá para limpar aqui — use Backup',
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
