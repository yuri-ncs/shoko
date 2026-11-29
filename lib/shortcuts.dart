/// Launcher shortcuts (a long press on the app icon): the novels read most
/// recently, straight into the chapter where you stopped.
library;

import 'package:quick_actions/quick_actions.dart';

import 'db.dart';
import 'l10n.dart';
import 'lock.dart' show lockEnabled;
import 'shelves.dart' show loadHiddenShelves;

const _quick = QuickActions();
const _prefix = 'continue:';

/// Listens for a shortcut tap, also the one that opened the app; [open] gets
/// the novel's id.
Future<void> initShortcuts(void Function(int novelId) open) {
  final once = ShortcutOnce();
  return _quick.initialize((type) {
    final id = int.tryParse(type.replaceFirst(_prefix, ''));
    if (id != null && once.first(type, DateTime.now())) open(id);
  });
}

/// The plugin hands a launch over twice when the shortcut opens the app (the
/// launch action and the intent): the reader opened two times, one over the
/// other. The same shortcut again within a moment is that, not a new tap.
class ShortcutOnce {
  String? _type;
  DateTime _at = DateTime(0);

  bool first(String type, DateTime now) {
    final again = type == _type && now.difference(_at) < _window;
    _type = type;
    _at = now;
    return !again;
  }

  static const _window = Duration(seconds: 2);
}

/// The last [max] novels read, most recent first, leaving out hidden
/// categories and what left the library.
Future<List<NovelRow>> recentNovels(Db db, {int max = 3}) async {
  final hidden = await loadHiddenShelves(db);
  final library = {for (final n in await db.novels()) n.id: n};
  final recent = <NovelRow>[];
  for (final h in await db.history()) {
    final n = library[h.novelId];
    if (n == null || hidden.contains(n.shelf) || recent.contains(n)) continue;
    recent.add(n);
    if (recent.length == max) break;
  }
  return recent;
}

/// Puts the novels read last on the app icon. With the app lock on, titles
/// stay off the home screen: a single "Continue reading".
Future<void> updateShortcuts(Db db) async {
  try {
    final recent = await recentNovels(db);
    final private = await lockEnabled();
    await _quick.setShortcutItems([
      for (final n in private ? recent.take(1) : recent)
        ShortcutItem(
          type: '$_prefix${n.id}',
          localizedTitle: private ? t('Continue reading') : n.title,
          icon: 'ic_shortcut_book',
        ),
    ]);
  } on Exception {
    // No launcher shortcuts here (tests, another platform): nothing to do.
  }
}
