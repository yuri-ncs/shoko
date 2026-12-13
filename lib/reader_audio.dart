import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

enum ReaderAudioCommand { play, pause, stop }

/// Connects the current reader's narration to Android media controls.
class ReaderAudio {
  static const _channel = MethodChannel('shoko/reader_audio');
  static ReaderAudio? _owner;
  void Function(ReaderAudioCommand)? _onCommand;

  static bool get _android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  void attach(void Function(ReaderAudioCommand) onCommand) {
    _onCommand = onCommand;
    if (!_android) return;
    _owner = this;
    _channel.setMethodCallHandler((call) async {
      for (final command in ReaderAudioCommand.values) {
        if (call.method == command.name) _owner?._onCommand?.call(command);
      }
    });
  }

  Future<bool> play({
    required String label,
    String? playLabel,
    String? pauseLabel,
    String? stopLabel,
  }) async {
    if (!_android) return true;
    if (!identical(_owner, this)) return false;
    try {
      return await _channel.invokeMethod<bool>('play', {
            'label': label,
            'play': playLabel,
            'pause': pauseLabel,
            'stop': stopLabel,
          }) ??
          false;
    } on MissingPluginException {
      return true;
    }
  }

  Future<void> pause() => _control('pause');

  Future<void> stop() => _control('stop');

  Future<void> _control(String method) async {
    if (!identical(_owner, this)) return;
    try {
      await _channel.invokeMethod<void>(method);
    } on MissingPluginException {
      // Widget tests can use narration without the Android service.
    } on PlatformException {
      // The engine or the playback service may already be gone.
    }
  }

  void dispose() {
    _onCommand = null;
    if (identical(_owner, this)) {
      _owner = null;
      _channel.setMethodCallHandler(null);
    }
  }
}
