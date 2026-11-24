import 'dart:ui';

import 'package:flutter/widgets.dart';

import 'l10n/pt.dart';

const appLanguageKey = 'app_lang'; // 'system' | 'en' | 'pt'

/// Translation tables by language code. English is the text written in the
/// code itself, so it needs no table; adding a language is adding a map here.
final _tables = <String, Map<String, String>>{'pt': pt};

/// Language in use ('en' or a key of [_tables]).
String appLang = 'en';
Map<String, String>? _table;

/// English texts asked for while another language was active and missing from
/// its table. Debug only: lets a test list what still needs translating.
final missingTranslations = <String>{};

/// Applies the saved setting: null or 'system' follows the device, falling
/// back to English when the device language has no table.
void applyLanguage(String? setting) {
  final code = setting == null || setting == 'system'
      ? PlatformDispatcher.instance.locale.languageCode
      : setting;
  appLang = _tables.containsKey(code) ? code : 'en';
  _table = _tables[appLang];
}

/// The text in the app language. [en] is the English text and also the key;
/// `{name}` placeholders are filled from [args]:
/// `t('{n} new chapters', {'n': 3})`.
String t(String en, [Map<String, Object?> args = const {}]) {
  var s = _table?[en] ?? en;
  assert(() {
    if (_table != null && !_table!.containsKey(en)) missingTranslations.add(en);
    return true;
  }());
  args.forEach((k, v) => s = s.replaceAll('{$k}', '$v'));
  return s;
}

/// Rebuilds every widget on screen, so texts already drawn pick up a language
/// change (they read [t] directly and depend on nothing that would notify).
void rebuildAllWidgets() {
  void rebuild(Element e) {
    e.markNeedsBuild();
    e.visitChildren(rebuild);
  }

  WidgetsBinding.instance.rootElement?.visitChildren(rebuild);
}

// Values saved on devices (database, settings, backups) since before the app
// had languages. They are identifiers now: compare with these constants and
// show them through [storedLabel].
// ponytail: legacy ids kept as stored; a database migration could rename them.
const readingShelf = 'Lendo', plannedShelf = 'Planejo';
const finishedShelf = 'Concluídos';
const logError = 'ERRO', logWarning = 'AVISO', logInfo = 'INFO';

/// The text shown for a stored value: fixed shelves, log levels and accent
/// names are translated; anything else (a category the owner created) is
/// shown as it is.
String storedLabel(String value) => switch (value) {
  readingShelf => t('Reading'),
  plannedShelf => t('Planned'),
  finishedShelf => t('Finished'),
  logError => t('ERROR'),
  logWarning => t('WARNING'),
  'Âmbar' => t('Amber'),
  'Azul' => t('Blue'),
  'Lavanda' => t('Lavender'),
  _ => value,
};
