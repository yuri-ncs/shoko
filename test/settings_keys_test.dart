import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shoko/db.dart' show keptOnReset;

/// The settings "Reset settings" deletes, so they go back to their default.
/// Every key the app stores is here or in [keptOnReset]: a new key fails the
/// test below until someone decides which (the language and the launcher icon
/// were reset while still applied because nobody had).
const _resetOnReset = {
  'add_shelf',
  'ai_model',
  'ai_url',
  'app_accent',
  'app_text_size',
  'app_theme',
  'app_update_auto',
  'app_update_checked',
  'app_update_pending',
  'app_update_prompted',
  'auto_advance',
  'auto_delete_read',
  'backup_auto',
  'backup_auto_at',
  'backup_days',
  'battery_prompt_later',
  'battery_prompt_off',
  'chapters_desc',
  'check_every',
  'check_reading_only',
  'check_skip_done',
  'check_wifi',
  'content_langs',
  'debug_bg_once',
  'detect_gaps',
  'digest_day',
  'digest_pending',
  'dl_new_shelves',
  'dl_next',
  'font_size',
  'keep_screen_on',
  'last_auto_check',
  'lib_badge',
  'lib_cols',
  'lib_layout',
  'lib_sort',
  'lib_sort_reversed',
  'lib_type',
  'line_height',
  'manga_mode',
  'manga_spreads',
  'manga_crop_margins',
  'manga_contrast',
  'manga_saturation',
  'manga_sharpness',
  'reader_gestures',
  'reader_overrides',
  'manga_rtl',
  'manga_taps',
  'notif_asked',
  'notif_enabled',
  'notify_delivery',
  'notify_downloads',
  'notify_new',
  'notify_quiet',
  'pin_fails',
  'pin_wait_until',
  'reader_follow_app',
  'reader_brightness',
  'reader_hold_original',
  'reader_indent',
  'reader_justify',
  'reader_margin',
  'reader_mine_bg',
  'reader_mine_fg',
  'reader_mode',
  'reader_paragraph',
  'reader_progress',
  'reader_scroll_speed',
  'reader_warmth',
  'reader_serif',
  'reader_theme',
  'reader_volume_keys',
  'reapply_icon',
  'recent_searches',
  'scheduled_hours',
  'sources_stuck',
  'translate_auto',
  'translate_ahead',
  'translate_to',
  'translated_by',
  'translator',
  'tts_rate',
  'user_agent_custom',
  'wifi_only',
};

/// Keys named like settings that live elsewhere.
const _elsewhere = {'ai_key', 'webdav_connection'}; // secure storage

void main() {
  test('every settings key is kept or reset on purpose', () {
    final declared = <String>{};
    for (final f in Directory('lib').listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      final src = f.readAsStringSync();
      for (final pattern in [
        RegExp(r"\b\w*Key\s*=\s*'([a-z0-9_]+)'"), // const fooKey = 'foo'
        RegExp(r"[gs]etSetting\(\s*'([a-z0-9_]+)'"), // getSetting('foo')
      ]) {
        declared.addAll(pattern.allMatches(src).map((m) => m[1]!));
      }
    }
    final kept = keptOnReset.toSet();
    expect(
      declared.difference({...kept, ..._resetOnReset, ..._elsewhere}),
      isEmpty,
      reason:
          'new settings: add each to keptOnReset (lib/db.dart) or to '
          '_resetOnReset here',
    );
    expect(
      {...kept, ..._resetOnReset, ..._elsewhere}.difference(declared),
      isEmpty,
      reason: 'keys no longer in the code: remove them from the lists',
    );
    expect(kept.intersection(_resetOnReset), isEmpty);
  });
}
