import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'downloads_page.dart' show formatBytes;
import 'main.dart' show db;
import 'shell.dart' show libraryChanged;
import 'theme.dart';

/// Tela 15: backup e restauração em arquivo. Tudo fica no aparelho.
/// O backup automático do design ainda não existe.
class BackupPage extends StatefulWidget {
  const BackupPage({super.key});

  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  bool _progress = true, _settings = true, _content = false, _running = false;
  String? _savedName; // nome do arquivo do backup recém-criado
  DateTime? _last;
  int _novels = 0, _downloadBytes = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final last = int.tryParse(await db.getSetting(lastBackupKey) ?? '');
    final novels = await db.novels();
    final sizes = await db.downloadSizes();
    if (!mounted) return;
    setState(() {
      _last = last == null ? null : DateTime.fromMillisecondsSinceEpoch(last);
      _novels = novels.length;
      _downloadBytes = sizes.values.fold(0, (a, b) => a + b);
    });
  }

  void _say(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _create() async {
    setState(() => _running = true);
    try {
      final data = await db.exportData(
        progress: _progress,
        settings: _settings,
        content: _content,
      );
      final now = DateTime.now();
      final name =
          'shoko-${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}.shoko';
      final saved = await FilePicker.saveFile(
        fileName: name,
        bytes: Uint8List.fromList(utf8.encode(jsonEncode(data))),
        mimeType: 'application/json',
      );
      if (saved == null) return; // o dono cancelou a escolha do local
      await db.setSetting(lastBackupKey, '${now.millisecondsSinceEpoch}');
      if (mounted) {
        setState(() {
          _savedName = name;
          _last = now;
        });
      }
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  Future<void> _restore() async {
    final file = await FilePicker.pickFile();
    if (file == null) return;
    try {
      final bytes = await file.xFile.readAsBytes();
      final added = await db.importData(
        jsonDecode(utf8.decode(bytes)),
        DateTime.now(),
      );
      libraryChanged.value++;
      await _load();
      _say('Backup restaurado: $added obra(s) adicionada(s)');
    } on FormatException {
      _say('Esse arquivo não é um backup do Shoko');
    } on FileSystemException {
      _say('Não deu para ler o arquivo');
    }
  }

  String get _lastLabel {
    final last = _last;
    if (last == null) return 'Nenhum backup ainda';
    final days = DateTime.now().difference(last).inDays;
    return 'Último backup: ${days == 0
        ? 'hoje'
        : days == 1
        ? 'ontem'
        : 'há $days dias'}';
  }

  Widget _include(
    String label,
    String sub,
    bool on,
    ValueChanged<bool>? onChanged,
  ) => Semantics(
    checked: on,
    child: InkWell(
      onTap: onChanged == null ? null : () => onChanged(!on),
      child: Container(
        constraints: const BoxConstraints(minHeight: 58),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: palette.ink(.05))),
        ),
        child: Row(
          children: [
            Icon(
              on
                  ? Symbols.check_box_rounded
                  : Symbols.check_box_outline_blank_rounded,
              fill: on ? 1 : 0,
              color: on ? accentText : shokoFaint,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: const TextStyle(fontSize: 15)),
                  Text(
                    sub,
                    style: TextStyle(fontSize: 12.5, color: palette.muted),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final savedName = _savedName;
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 40),
          children: [
            const PageHeader('Backup e dados', size: 34),
            Container(
              margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: scheme.surfaceContainer,
                borderRadius: BorderRadius.circular(22),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerHigh,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(Symbols.smartphone_rounded),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Tudo fica neste aparelho',
                              style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              'Sem conta e sem nuvem por enquanto. Faça backup para não perder nada ao trocar de celular.',
                              style: TextStyle(
                                fontSize: 13,
                                height: 1.45,
                                color: palette.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Icon(
                        Symbols.history_rounded,
                        size: 16,
                        color: palette.muted,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        _lastLabel,
                        style: TextStyle(fontSize: 12.5, color: palette.muted),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  if (_running) ...[
                    const Text(
                      'Criando backup…',
                      style: TextStyle(fontSize: 14),
                    ),
                    const SizedBox(height: 10),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: LinearProgressIndicator(
                        minHeight: 6,
                        backgroundColor: palette.ink(.12),
                      ),
                    ),
                  ] else if (savedName != null) ...[
                    Container(
                      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                      decoration: BoxDecoration(
                        color: scheme.surface,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Symbols.check_circle_rounded,
                            fill: 1,
                            color: shokoSuccess,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  savedName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    fontFamily: 'monospace',
                                  ),
                                ),
                                Text(
                                  'Salvo na pasta que você escolheu',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: palette.muted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: () => setState(() => _savedName = null),
                        child: const Text('Fazer outro'),
                      ),
                    ),
                  ] else
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 48),
                            ),
                            icon: const Icon(Symbols.backup_rounded, size: 20),
                            label: const Text('Criar backup'),
                            onPressed: _create,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 48),
                              shape: const StadiumBorder(),
                              foregroundColor: scheme.onSurface,
                              side: BorderSide(color: palette.ink(.22)),
                            ),
                            icon: const Icon(
                              Symbols.settings_backup_restore_rounded,
                              size: 20,
                            ),
                            label: const Text('Restaurar'),
                            onPressed: _restore,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
            const GroupTitle('O QUE ENTRA NO BACKUP'),
            GroupCard(
              children: [
                _include(
                  'Biblioteca',
                  '$_novels ${_novels == 1 ? 'obra' : 'obras'}',
                  true,
                  null,
                ),
                _include(
                  'Progresso de leitura',
                  'Onde você parou em cada obra',
                  _progress,
                  (v) => setState(() => _progress = v),
                ),
                _include(
                  'Configurações e temas',
                  'Leitores, aparência, notificações',
                  _settings,
                  (v) => setState(() => _settings = v),
                ),
                _include(
                  'Capítulos baixados',
                  '${formatBytes(_downloadBytes)} · deixa o arquivo pesado',
                  _content,
                  (v) => setState(() => _content = v),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
              child: CustomPaint(
                painter: DashedBorder(palette.ink(.18), radius: 20),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Symbols.cloud_upload_rounded, color: accentText),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Text(
                                  'Conta Shoko',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: accent.withValues(alpha: .14),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    'EM BREVE',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: .8,
                                      color: accentText,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Sincronizar entre aparelhos. Quando chegar, você entra e sua biblioteca local sobe junto — nada se perde.',
                              style: TextStyle(
                                fontSize: 13,
                                height: 1.45,
                                color: palette.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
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
