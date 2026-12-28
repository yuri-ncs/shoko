import 'package:flutter/services.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:file_picker/file_picker.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'checker.dart' show scheduleAppUpdates;
import 'downloads_page.dart' show formatBytes;
import 'db.dart';
import 'l10n.dart';
import 'main.dart' show db;
import 'shell.dart' show libraryChanged;
import 'settings_widgets.dart';
import 'sources.dart' show loadSources;
import 'theme.dart';
import 'webdav_backup_page.dart';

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

/// A backup as the bytes of its file, without a copy of it as text first.
Uint8List _encode(Map<String, Object?> data) {
  final bytes = JsonUtf8Encoder().convert(data);
  return bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
}

/// Reads a backup file on another isolate: a big one is seconds of work the
/// screen would feel. Top level so the closure carries only [bytes].
Future<Object?> _decode(Uint8List bytes) =>
    Isolate.run(() => utf8.decoder.fuse(json.decoder).convert(bytes));

/// Writes a file to Downloads/Shoko through the system, no permission prompt.
/// With [share], opens the share sheet. Returns whether it was written.
Future<bool> saveToDownloads(
  String name,
  Uint8List bytes, {
  String mime = 'application/octet-stream',
  String prefix = '',
  int keep = 0,
  bool share = false,
}) async {
  try {
    await const MethodChannel('shoko/window').invokeMethod('saveDownload', {
      'name': name,
      'bytes': bytes,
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
/// imported books are included, downloads from online sources are omitted).
Future<void> maybeAutoBackup(Db db) async {
  if (await db.getSetting(autoBackupKey) != '1') return;
  final days = int.tryParse(await db.getSetting(autoBackupDaysKey) ?? '') ?? 7;
  final now = DateTime.now();
  final last = int.tryParse(await db.getSetting(_autoBackupAtKey) ?? '');
  if (!autoBackupDue(now, last, days)) return;
  var ok = false;
  try {
    final data = await db.exportData();
    ok = await saveToDownloads(
      'shoko-auto-${_stamp(now)}.shoko',
      _encode(data),
      mime: 'application/vnd.shoko.backup',
      prefix: 'shoko-auto-',
      keep: 3,
    );
  } on Exception {
    // Keep the last successful timestamp so the next launch retries.
  }
  if (ok) {
    await db.setSetting(_autoBackupAtKey, '${now.millisecondsSinceEpoch}');
    await db.setSetting(lastBackupKey, '${now.millisecondsSinceEpoch}');
    await db.addLog(
      logInfo,
      t('Backup'),
      t('Automatic backup created in Downloads/Shoko'),
    );
    await db.addEvent(
      null,
      'system',
      t('Automatic backup'),
      t('Saved in Downloads/Shoko'),
      now,
    );
  } else {
    await db.addLog(
      logError,
      t('Backup'),
      t("Automatic backup couldn't be written"),
    );
  }
}

Future<bool> confirmBackup(
  BuildContext context,
  String name,
  BackupSummary summary,
) async {
  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(t('Restore backup?')),
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelLarge,
              ),
              const SizedBox(height: 16),
              Text(
                summary.added == 1
                    ? t('1 new work')
                    : t('{n} new works', {'n': summary.added}),
              ),
              Text(t('{n} already in your library', {'n': summary.existing})),
              Text(
                summary.chapters == 1
                    ? t('1 chapter in the backup')
                    : t('{n} chapters in the backup', {'n': summary.chapters}),
              ),
              if (summary.existing > 0) ...[
                const SizedBox(height: 12),
                Text(t('Existing works keep the furthest chapter reached.')),
              ],
              if (summary.settings > 0) ...[
                const SizedBox(height: 12),
                Text(
                  summary.settings == 1
                      ? t('1 setting will replace the corresponding preference.')
                      : t(
                          '{n} settings will replace the corresponding preferences.',
                          {'n': summary.settings},
                        ),
                ),
              ],
              if (summary.sources.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  summary.sources.length == 1
                      ? t('1 new script source')
                      : t('{n} new script sources', {
                          'n': summary.sources.length,
                        }),
                ),
                Text(
                  summary.sources.join(', '),
                  maxLines: 5,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(t('Only restore scripts from a backup you trust.')),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(t('Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(t('Restore')),
            ),
          ],
        ),
      ) ??
      false;
}

Future<void> restoreFile(
  BuildContext context,
  String name,
  Future<Uint8List> Function() read,
) async {
  final messenger = ScaffoldMessenger.of(context);
  void say(String message) {
    if (messenger.mounted) {
      messenger.showSnackBar(SnackBar(content: Text(message)));
    }
  }

  try {
    final data = await _decode(await read());
    var sources = 0;
    final added = await db.restoreBackup(data, DateTime.now(), (summary) async {
      sources = summary.sources.length;
      return context.mounted && await confirmBackup(context, name, summary);
    });
    if (added == null) return;
    await loadSources(db);
    await scheduleAppUpdates(db);
    applyAppearance(
      theme: await db.getSetting(appThemeKey) ?? 'dark',
      accentLabel: await db.getSetting(appAccentKey) ?? 'Coral',
      platform: WidgetsBinding.instance.platformDispatcher.platformBrightness,
    );
    applyTextSize(await db.getSetting(appTextSizeKey));
    libraryChanged.value++;
    say(
      sources > 0
          ? t(
              'Backup restored: {n} novel(s) added and {s} script source(s) — check them in Profile → Sources',
              {'n': added, 's': sources},
            )
          : t('Backup restored: {n} novel(s) added', {'n': added}),
    );
  } on FormatException {
    say(t("That file isn't a Shoko backup"));
  } on Exception {
    say(t("Couldn't read the file"));
  }
}

const backupChannel = MethodChannel('shoko/backup');

Future<void> takeBackup(BuildContext context) async {
  try {
    final file = await backupChannel.invokeMapMethod<String, String>('take');
    if (file == null) return;
    final temp = File(file['path']!);
    try {
      if (context.mounted) {
        await restoreFile(context, file['name']!, temp.readAsBytes);
      }
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  } on PlatformException catch (error) {
    if (!context.mounted) return;
    final message = error.code == 'format'
        ? t("That file isn't a Shoko backup")
        : t("Couldn't read the file");
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  } on MissingPluginException {
    // No Android document provider in desktop tests.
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
        bytes: _encode(data),
        mimeType: 'application/vnd.shoko.backup',
      );
      if (saved == null) return; // the user cancelled the location picker
      await db.setSetting(lastBackupKey, '${now.millisecondsSinceEpoch}');
      if (mounted) {
        setState(() {
          _savedName = name;
          _last = now;
        });
      }
    } on Exception {
      _say(t('Could not save the backup. Check storage and try again.'));
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  Future<void> _restore() async {
    final file = await FilePicker.pickFile();
    if (file == null || !mounted) return;
    setState(() => _running = true);
    try {
      await restoreFile(context, file.name, () => file.xFile.readAsBytes());
      if (mounted) await _load();
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  String get _lastLabel {
    final last = _last;
    if (last == null) return t('No backup yet');
    final days = DateTime.now().difference(last).inDays;
    return days == 0
        ? t('Last backup: today')
        : days == 1
        ? t('Last backup: yesterday')
        : t('Last backup: {n} days ago', {'n': days});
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
            PageHeader(t('Backup and data'), size: 34),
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
                            Text(
                              t('Local backup'),
                              style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              t(
                                'Create or restore a backup file on this device.',
                              ),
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
                    Text(t('Creating backup…'), style: TextStyle(fontSize: 14)),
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
                                  t('Saved in the folder you chose'),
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
                        child: Text(t('Make another')),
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
                            label: Text(t('Create backup')),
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
                            label: Text(t('Restore')),
                            onPressed: _restore,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
            GroupTitle(t('SYNC AND EXTERNAL BACKUP')),
            GroupCard(
              children: [
                SettingRow(
                  Symbols.cloud_upload_rounded,
                  t('WebDAV backup and sync'),
                  subtitle: t('Use your own server'),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const WebDavBackupPage(),
                    ),
                  ),
                ),
              ],
            ),
            GroupTitle(t('AUTOMATIC')),
            GroupCard(
              children: [
                SettingRow(
                  Symbols.schedule_rounded,
                  t('Automatic backup'),
                  subtitle: t(
                    'Keeps the last 3 backups, including imported books and comics',
                  ),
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
                            [t('Daily'), t('Weekly'), t('Monthly')],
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
                              Expanded(
                                child: Text(
                                  t('Folder'),
                                  style: const TextStyle(fontSize: 15),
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
            GroupTitle(t('WHAT GOES IN THE BACKUP')),
            GroupCard(
              children: [
                _include(
                  t('Library'),
                  t('{n} works, including imported books and comics', {
                    'n': _novels,
                  }),
                  true,
                  null,
                ),
                _include(
                  t('Reading progress'),
                  t('Where you stopped in each novel'),
                  _progress,
                  (v) => setState(() => _progress = v),
                ),
                _include(
                  t('Settings and themes'),
                  t('Readers, appearance, notifications'),
                  _settings,
                  (v) => setState(() => _settings = v),
                ),
                _include(
                  t('Downloaded chapters'),
                  t('{size} · makes the file heavy', {
                    'size': formatBytes(_downloadBytes),
                  }),
                  _content,
                  (v) => setState(() => _content = v),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
