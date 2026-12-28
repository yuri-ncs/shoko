import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'app_update.dart';
import 'app_update_worker.dart';
import 'db.dart';
import 'downloads_page.dart' show formatBytes;
import 'l10n.dart';
import 'lock.dart' show appLocked;

const _channel = MethodChannel('shoko/update');
final checkingAppUpdate = ValueNotifier(false);

/// Automatic checks prepare the APK over Wi-Fi. Only a tap can start installation.
Future<void> checkAppUpdate(
  BuildContext context,
  Db db, {
  bool automatic = false,
  UpdateDevice device = const UpdateDevice(),
}) async {
  if (checkingAppUpdate.value || appLocked.value) return;
  checkingAppUpdate.value = true;
  final client = http.Client();
  void message(String text) {
    if (!automatic && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  try {
    if (automatic && await db.getSetting(autoUpdateKey) == '0') return;
    final pending = await db.getSetting(pendingUpdateKey);
    if (automatic &&
        pending == null &&
        !updateCheckDue(
          DateTime.now(),
          await db.getSetting(updateCheckedKey),
        )) {
      return;
    }
    AppUpdate? update;
    if (pending != null) {
      update = await pendingUpdate(
        db,
        device,
        dismissed: automatic ? await db.getSetting(promptedVersionKey) : null,
      );
    }
    var ready = update != null;
    if (automatic) {
      update ??= await fetchAppUpdate(db, device, client);
      ready = update != null;
      if (await db.getSetting(autoUpdateKey) == '0') return;
    } else {
      update ??= await AppUpdate.latest(
        client,
        await device.version,
        await device.abis,
      );
    }
    if (update == null) {
      message(t('No newer Shoko release is available.'));
      return;
    }
    final release = update;
    if (!context.mounted || appLocked.value) return;
    if (automatic &&
        (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
            Navigator.of(context).canPop())) {
      return;
    }
    if (ready) await db.setSetting(promptedVersionKey, release.version);
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => _UpdateDialog(release, device, ready, db),
    );
  } on FormatException {
    message(t('No verified APK is available for this device.'));
  } on Exception {
    message(t('Could not check GitHub for updates. Try again later.'));
  } finally {
    client.close();
    checkingAppUpdate.value = false;
  }
}

class _UpdateDialog extends StatefulWidget {
  final AppUpdate update;
  final UpdateDevice device;
  final bool ready;
  final Db db;
  const _UpdateDialog(this.update, this.device, this.ready, this.db);

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  late bool _ready = widget.ready;
  bool _busy = false;
  http.Client? _downloadClient;

  @override
  void dispose() {
    _downloadClient?.close();
    super.dispose();
  }

  double _progress = 0;
  String? _message;

  Future<void> _download() async {
    setState(() {
      _busy = true;
      _progress = 0;
      _message = null;
    });
    final client = _downloadClient = http.Client();
    try {
      await downloadOnWifi(
        widget.update,
        widget.device,
        client,
        onProgress: (value) {
          if (mounted && value - _progress >= .01) {
            setState(() => _progress = value);
          }
        },
      );
      if (!mounted) return;
      await widget.db.setSetting(
        pendingUpdateKey,
        widget.update.pendingRelease(),
      );
      await widget.db.setSetting(promptedVersionKey, widget.update.version);
      _ready = true;
      _message = t(
        'Download verified. Android will ask you to confirm installation.',
      );
    } on WifiRequired {
      _message = t('Connect to Wi-Fi to download the update.');
    } on FormatException {
      _message = t('The APK failed verification. Download it again.');
    } on Exception {
      _message = t('Download failed. Check your connection and storage.');
    } finally {
      client.close();
      _downloadClient = null;
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _install() async {
    setState(() => _busy = true);
    try {
      final opened = await _channel.invokeMethod<bool>(
        'install',
        widget.update.version,
      );
      if (!mounted) return;
      if (opened == true) {
        Navigator.pop(context);
      } else {
        _message = t(
          'Allow installs from Shoko in Android settings, then tap Install again.',
        );
      }
    } on PlatformException catch (e) {
      if (e.code == 'incompatible') {
        _ready = false;
        await widget.db.deleteSetting(pendingUpdateKey);
        _message = t(
          'The APK version or signature does not match this installation.',
        );
      } else {
        _message = t('Could not open the Android installer.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final update = widget.update;
    final installing = _busy && _ready;
    return PopScope(
      canPop: !installing,
      child: AlertDialog(
        scrollable: true,
        title: Text(
          t('Shoko {version} is available', {'version': update.version}),
        ),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('GitHub Releases · ${formatBytes(update.size)}'),
            if (_ready && _message == null) ...[
              const SizedBox(height: 12),
              Text(
                t(
                  'Download verified. Android will ask you to confirm installation.',
                ),
              ),
            ],
            if (update.notes.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(update.notes),
            ],
            if (_busy) ...[
              const SizedBox(height: 16),
              LinearProgressIndicator(value: _ready ? null : _progress),
            ],
            if (_message != null) ...[
              const SizedBox(height: 12),
              Text(_message!),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: installing ? null : () => Navigator.pop(context),
            child: Text(_busy ? t('Cancel') : t('Not now')),
          ),
          FilledButton(
            onPressed: _busy ? null : (_ready ? _install : _download),
            child: Text(_ready ? t('Install') : t('Download')),
          ),
        ],
      ),
    );
  }
}
