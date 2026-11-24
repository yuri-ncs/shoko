/// Library shelves (categories) and anonymous mode.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'db.dart';
import 'l10n.dart';

const defaultShelves = [readingShelf, plannedShelf, finishedShelf];
const _shelvesKey = 'shelves', _hiddenKey = 'hidden_shelves';
const alwaysAnonymousKey = 'always_anonymous';

/// Anonymous mode: saves no history or progress. Lasts until the app closes.
final anonymous = ValueNotifier<bool>(false);

/// Hidden categories already unlocked by the PIN in this session.
final hiddenUnlocked = ValueNotifier<bool>(false);

Future<List<String>> _list(Db db, String key, List<String> fallback) async {
  try {
    final raw = await db.getSetting(key);
    return raw == null ? fallback : (jsonDecode(raw) as List).cast<String>();
  } on Object {
    return fallback; // corrupted setting
  }
}

/// The three fixed shelves followed by the ones created by the owner.
Future<List<String>> loadShelves(Db db) async => [
  ...defaultShelves,
  ...await _list(db, _shelvesKey, const []),
];

/// Creates a shelf; an empty or repeated name changes nothing. Returns
/// whether it was created.
Future<bool> addShelf(Db db, String name) async {
  final clean = name.trim();
  if (clean.isEmpty ||
      (await loadShelves(
        db,
      )).any((s) => s.toLowerCase() == clean.toLowerCase())) {
    return false;
  }
  await db.setSetting(
    _shelvesKey,
    jsonEncode([...await _list(db, _shelvesKey, const []), clean]),
  );
  return true;
}

/// Saves the list (and the order) of the categories created by the owner.
Future<void> saveCustomShelves(Db db, List<String> names) =>
    db.setSetting(_shelvesKey, jsonEncode(names));

Future<Set<String>> loadHiddenShelves(Db db) async =>
    (await _list(db, _hiddenKey, const [])).toSet();

Future<void> setShelfHidden(Db db, String shelf, bool hidden) async {
  final set = await loadHiddenShelves(db);
  hidden ? set.add(shelf) : set.remove(shelf);
  await db.setSetting(_hiddenKey, jsonEncode(set.toList()));
}
