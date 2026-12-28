import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'l10n.dart';
import 'main.dart' show db;
import 'settings_widgets.dart';
import 'shell.dart' show libraryChanged;
import 'sources.dart' show loadSources;
import 'theme.dart';
import 'webdav_backup.dart';

class WebDavBackupPage extends StatefulWidget {
  const WebDavBackupPage({super.key});

  @override
  State<WebDavBackupPage> createState() => _WebDavBackupPageState();
}

class _WebDavBackupPageState extends State<WebDavBackupPage> {
  final _endpoint = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _passphrase = TextEditingController();
  WebDavConfig? _config;
  bool _busy = true, _dirty = false;
  bool get _ready => !_busy && !_dirty && _config != null;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _endpoint.dispose();
    _username.dispose();
    _password.dispose();
    _passphrase.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final config = await WebDavConfig.read();
      if (!mounted || config == null) return;
      _config = config;
      _endpoint.text = '${config.folder}';
      _username.text = config.username;
      _password.text = config.password;
      _passphrase.text = config.passphrase;
    } on Exception {
      _say(t('Could not read the WebDAV connection'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _say(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _save() async {
    if (_passphrase.text.trim().isEmpty) {
      _say(t('Enter an encryption passphrase'));
      return;
    }
    final WebDavConfig config;
    try {
      config = WebDavConfig(
        _endpoint.text,
        _username.text.trim(),
        _password.text,
        _passphrase.text,
      );
    } on FormatException {
      _say(t('Enter an HTTPS WebDAV folder URL'));
      return;
    }
    setState(() => _busy = true);
    try {
      await config.save();
      if (!mounted) return;
      _config = config;
      _dirty = false;
      _say(t('WebDAV connection saved'));
    } on Exception {
      _say(t('Could not save the WebDAV connection'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _forget() async {
    setState(() => _busy = true);
    try {
      await WebDavConfig.forget();
      if (!mounted) return;
      _endpoint.clear();
      _username.clear();
      _password.clear();
      _passphrase.clear();
      _config = null;
      _dirty = false;
    } on Exception {
      _say(t('Could not save the WebDAV connection'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _failure(WebDavException exception) => switch (exception.failure) {
    WebDavFailure.unauthorized => t(
      'WebDAV denied access. Check your login and folder permissions.',
    ),
    WebDavFailure.conflict => t(
      'The WebDAV file changed. Check the folder and try again.',
    ),
    WebDavFailure.noValidator => t(
      'This server did not provide a strong ETag for a safe overwrite.',
    ),
    WebDavFailure.invalid => t(
      'Could not open the encrypted file. Check your passphrase.',
    ),
    WebDavFailure.tooLarge => t('The encrypted file is too large.'),
    WebDavFailure.server => t('The WebDAV server returned HTTP {status}.', {
      'status': exception.status,
    }),
  };

  Future<void> _run(Future<String> Function(WebDavBackup) operation) async {
    if (!_ready) return;
    final client = WebDavBackup(_config!);
    setState(() => _busy = true);
    try {
      _say(await operation(client));
    } on WebDavException catch (exception) {
      _say(_failure(exception));
    } on FormatException {
      _say(t("That file isn't a Shoko backup"));
    } on Exception {
      _say(
        t(
          'Could not complete the WebDAV operation. Check the connection and try again.',
        ),
      );
    } finally {
      client.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirm(String title, String detail, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(detail),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(t('Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _upload() async {
    if (!await _confirm(
          t('Upload encrypted backup?'),
          t(
            'This backup includes imported books and comics and replaces the existing backup in this folder.',
          ),
          t('Upload'),
        ) ||
        !mounted) {
      return;
    }
    await _run((client) async {
      await client.uploadBackup(db);
      return t('Encrypted backup uploaded');
    });
  }

  Future<void> _restore() async {
    if (!await _confirm(
          t('Restore encrypted backup?'),
          t(
            'Merge the backup into this library. The backup may include script sources.',
          ),
          t('Restore'),
        ) ||
        !mounted) {
      return;
    }
    await _run((client) async {
      final data = await client.downloadBackup();
      if (data == null) {
        return t('There is no encrypted backup in this folder.');
      }
      final added = await db.importData(data, DateTime.now());
      await loadSources(db);
      libraryChanged.value++;
      return t('Backup restored: {n} novel(s) added', {'n': added});
    });
  }

  Future<void> _sync() => _run((client) async {
    await client.syncProgress(db);
    libraryChanged.value++;
    return t('Reading progress synced');
  });

  Widget _field(
    TextEditingController controller,
    String label, {
    TextInputType? keyboard,
    bool secret = false,
  }) => TextField(
    controller: controller,
    enabled: !_busy,
    onChanged: (_) => setState(() => _dirty = true),
    keyboardType: keyboard,
    autocorrect: false,
    enableSuggestions: false,
    obscureText: secret,
    decoration: InputDecoration(labelText: label),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          PageHeader(t('WebDAV backup and sync')),
          SettingNote(
            t(
              'Use the same WebDAV folder and a strong, separate encryption passphrase on each device.',
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              spacing: 12,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _field(
                  _endpoint,
                  t('HTTPS WebDAV folder URL'),
                  keyboard: TextInputType.url,
                ),
                _field(_username, t('WebDAV username')),
                _field(_password, t('WebDAV password'), secret: true),
                _field(_passphrase, t('Encryption passphrase'), secret: true),
                FilledButton(
                  onPressed: _dirty && !_busy ? _save : null,
                  child: Text(t('Save connection')),
                ),
                if (_config != null)
                  TextButton(
                    onPressed: _busy ? null : _forget,
                    child: Text(t('Forget connection on this device')),
                  ),
              ],
            ),
          ),
          if (_busy) const LinearProgressIndicator(),
          GroupCard(
            children: [
              SettingRow(
                Symbols.sync_rounded,
                t('Sync reading progress'),
                subtitle: t(
                  'Keeps the furthest progress for chapters in both libraries.',
                ),
                onTap: _ready ? _sync : null,
              ),
              SettingRow(
                Symbols.cloud_upload_rounded,
                t('Upload encrypted backup'),
                subtitle: t(
                  'Includes the library, reading progress, bookmarks and script sources.',
                ),
                onTap: _ready ? _upload : null,
              ),
              SettingRow(
                Symbols.settings_backup_restore_rounded,
                t('Restore encrypted backup'),
                onTap: _ready ? _restore : null,
              ),
            ],
          ),
        ],
      ),
    ),
  );
}
