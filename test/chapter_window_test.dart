import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shoko/chapter_window.dart';
import 'package:shoko/db.dart';
import 'package:shoko/models.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The next time [n] tells its listeners.
Future<void> heard(ChangeNotifier n) {
  final done = Completer<void>();
  void once() {
    n.removeListener(once);
    done.complete();
  }

  n.addListener(once);
  return done.future;
}

void main() {
  sqfliteFfiInit();

  test('reads by pages; a reload brings the pages on screen at once', () async {
    final db = await Db.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
    addTearDown(db.close);
    final id = await db.addNovel(const NovelInfo('x', 'X', '', ''), [
      for (var n = 1; n <= 450; n++) ChapterRef('C$n', 'https://x.example/$n'),
    ], DateTime(2026));
    final list = ChapterWindow(db, id);
    addTearDown(list.dispose);

    await list.reload(around: [420]);
    expect(list.count, 450);
    expect(list.at(420)!.ord, 30); // newest first: already read
    expect(list.at(0), isNull); // another page: read now, heard when it comes
    await heard(list);
    expect(list.at(0)!.ord, 450);
    expect(list.at(449)!.ord, 1); // same page as 420

    await db.setBookmarked(id, [7, 300], true);
    list
      ..filter = 3
      ..desc = false;
    await list.reload(around: [0]);
    expect(list.count, 2);
    expect([list.at(0)!.ord, list.at(1)!.ord], [7, 300]);
  });
}
