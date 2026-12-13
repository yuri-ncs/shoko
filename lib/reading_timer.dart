import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'l10n.dart';

enum ReadingLimit {
  off,
  chapter,
  minutes15,
  minutes30,
  minutes60;

  int? get minutes => switch (this) {
    minutes15 => 15,
    minutes30 => 30,
    minutes60 => 60,
    _ => null,
  };

  String get label => switch (this) {
    off => t('Off'),
    chapter => t('End of chapter'),
    _ => t('{n} min', {'n': minutes!}),
  };
}

/// One countdown for the entire reading session, including chapter changes.
class ReadingTimer {
  ReadingLimit limit = ReadingLimit.off;
  Timer? _timer;
  VoidCallback? onElapsed;
  bool expired = false;

  void select(ReadingLimit value) {
    _timer?.cancel();
    limit = value;
    expired = false;
    final minutes = value.minutes;
    if (minutes != null) {
      _timer = Timer(Duration(minutes: minutes), () {
        limit = ReadingLimit.off;
        expired = true;
        onElapsed?.call();
      });
    }
  }

  bool stopAtEnd() {
    if (limit != ReadingLimit.chapter) return false;
    select(ReadingLimit.off);
    return true;
  }

  void dispose() {
    _timer?.cancel();
    onElapsed = null;
  }
}
