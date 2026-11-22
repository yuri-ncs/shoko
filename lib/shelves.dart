/// Estantes (categorias) da biblioteca e o modo anônimo.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'db.dart';

const defaultShelves = ['Lendo', 'Planejo', 'Concluídos'];
const _shelvesKey = 'shelves', _hiddenKey = 'hidden_shelves';
const alwaysAnonymousKey = 'always_anonymous';

/// Modo anônimo: não salva histórico nem progresso. Vale até fechar o app.
final anonymous = ValueNotifier<bool>(false);

/// Categorias ocultas já liberadas pelo PIN nesta sessão.
final hiddenUnlocked = ValueNotifier<bool>(false);

Future<List<String>> _list(Db db, String key, List<String> fallback) async {
  try {
    final raw = await db.getSetting(key);
    return raw == null ? fallback : (jsonDecode(raw) as List).cast<String>();
  } on Object {
    return fallback; // ajuste corrompido
  }
}

/// As três estantes fixas seguidas das criadas pelo dono.
Future<List<String>> loadShelves(Db db) async => [
  ...defaultShelves,
  ...await _list(db, _shelvesKey, const []),
];

/// Cria uma estante; nome vazio ou repetido não muda nada. Devolve se criou.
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

/// Grava a lista (e a ordem) das categorias criadas pelo dono.
Future<void> saveCustomShelves(Db db, List<String> names) =>
    db.setSetting(_shelvesKey, jsonEncode(names));

Future<Set<String>> loadHiddenShelves(Db db) async =>
    (await _list(db, _hiddenKey, const [])).toSet();

Future<void> setShelfHidden(Db db, String shelf, bool hidden) async {
  final set = await loadHiddenShelves(db);
  hidden ? set.add(shelf) : set.remove(shelf);
  await db.setSetting(_hiddenKey, jsonEncode(set.toList()));
}
