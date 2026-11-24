import 'package:flutter/services.dart';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'downloads_page.dart' show formatBytes;
import 'db.dart';
import 'main.dart' show db;
import 'shell.dart' show libraryChanged;
import 'settings_widgets.dart';
import 'sources.dart' show loadSources;
import 'theme.dart';

/// Screen 15: backup and restore to a file. Everything stays on the device.
/// The automatic backup from the design doesn't exist yet.
/// Automatic backup settings (screen 15).
const autoBackupKey = 'backup_auto',
    autoBackupDaysKey =
        'backup_days', // 1, 7 or 30
    _autoBackupAtKey = 'backup_auto_at';

/// Due once the interval since the last automatic one has passed.
bool autoBackupDue(DateTime now, int? lastMillis, int days) =>
    lastMillis == null ||
    now.difference(DateTime.fromMillisecondsSinceEpoch(lastMillis)).inHours >=
        days * 24;

String _stamp(DateTime t) =>
    '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';

/// Writes a file to Downloads/Shoko through the system, no permission prompt.
/// With [share], opens the share sheet. Returns whether it was written.
Future<bool> saveToDownloads(
  String name,
  List<int> bytes, {
  String mime = 'application/octet-stream',
  String prefix = '',
  int keep = 0,
  bool share = false,
}) async {
  try {
    await const MethodChannel('shoko/window').invokeMethod('saveDownload', {
      'name': name,
      'bytes': Uint8List.fromList(bytes),
      'mime': mime,
      'prefix': prefix,
      'keep': keep,
      'share': share,
    });
    return true;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}

/// Automatic backup: runs when the app opens and the interval is due. Keeps
/// the three most recent in Downloads/Shoko (library, progress and settings;
/// downloaded chapters are left out so the file stays small).
Future<void> maybeAutoBackup(Db db) async {
  if (await db.getSetting(autoBackupKey) != '1') return;
  final days = int.tryParse(await db.getSetting(autoBackupDaysKey) ?? '') ?? 7;
  final now = DateTime.now();
  final last = int.tryParse(await db.getSetting(_autoBackupAtKey) ?? '');
  if (!autoBackupDue(now, last, days)) return;
  final data = await db.exportData(
    progress: true,
    settings: true,
    content: false,
  );
  final ok = await saveToDownloads(
    'shoko-auto-${_stamp(now)}.shoko',
    utf8.encode(jsonEncode(data)),
    prefix: 'shoko-auto-',
    keep: 3,
  );
  if (ok) {
    await db.setSetting(_autoBackupAtKey, '${now.millisecondsSinceEpoch}');
    await db.setSetting(lastBackupKey, '${now.millisecondsSinceEpoch}');
    await db.addLog(
      'INFO',
      'Backup',
      'Backup automático criado em Downloads/Shoko',
    );
    await db.addEvent(
      null,
      'system',
      'Backup automático',
      'Guardado em Downloads/Shoko',
      now,
    );
  } else {
    await db.addLog('ERRO', 'Backup', 'Backup automático não pôde ser gravado');
  }
}

class BackupPage extends StatefulWidget {
  const BackupPage({super.key});

  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  bool _progress = true, _settings = true, _content = false, _running = false;
  bool _auto = false;
  int _autoDays = 7;
  String? _savedName; // file name of the backup just created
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
    final auto = await db.getSetting(autoBackupKey) == '1';
    final autoDays =
        int.tryParse(await db.getSetting(autoBackupDaysKey) ?? '') ?? 7;
    if (!mounted) return;
    setState(() {
      _auto = auto;
      _autoDays = autoDays;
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
      if (saved == null) return; // the user cancelled the location picker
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
      final before = (await db.sources()).length;
      final added = await db.importData(
        jsonDecode(utf8.decode(bytes)),
        DateTime.now(),
      );
      await loadSources(db); // the backup may have brought sources
      final sources = (await db.sources()).length - before;
      libraryChanged.value++;
      await _load();
      // A source is third-party code: the user is told it came in.
      _say(
        'Backup restaurado: $added obra(s) adicionada(s)'
        '${sources > 0 ? ' e $sources fonte(s) de script — confira em Configurações → Fontes' : ''}',
      );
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
            const GroupTitle('AUTOMÁTICO'),
            GroupCard(
              children: [
                SettingRow(
                  Symbols.schedule_rounded,
                  'Backup automático',
                  subtitle: 'Guarda os 3 mais recentes',
                  toggle: _auto,
                  onToggle: (v) async {
                    await db.setSetting(autoBackupKey, v ? '1' : '0');
                    setState(() => _auto = v);
                    if (v) await maybeAutoBackup(db);
                  },
                ),
                AnimatedOpacity(
                  duration: const Duration(milliseconds: 200),
                  opacity: _auto ? 1 : .4,
                  child: IgnorePointer(
                    ignoring: !_auto,
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(8),
                          child: SegBar(
                            const ['Diário', 'Semanal', 'Mensal'],
                            const [1, 7, 30].indexOf(_autoDays).clamp(0, 2),
                            (i) async {
                              final d = const [1, 7, 30][i];
                              await db.setSetting(autoBackupDaysKey, '$d');
                              setState(() => _autoDays = d);
                            },
                            height: 38,
                            fontSize: 13.5,
                          ),
                        ),
                        Container(
                          constraints: const BoxConstraints(minHeight: 56),
                          padding: const EdgeInsets.fromLTRB(16, 8, 14, 8),
                          child: Row(
                            children: [
                              Icon(
                                Symbols.folder_open_rounded,
                                color: shokoSoft,
                              ),
                              const SizedBox(width: 14),
                              const Expanded(
                                child: Text(
                                  'Pasta',
                                  style: TextStyle(fontSize: 15),
                                ),
                              ),
                              Text(
                                'Downloads/Shoko',
                                style: TextStyle(
                                  fontSize: 13.5,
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
              ],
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
