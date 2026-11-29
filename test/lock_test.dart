import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shoko/db.dart';
import 'package:shoko/lock.dart';
import 'package:shoko/main.dart' as app;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  testWidgets(
    'the lock stays on top: a pushed route or a pop does not reveal the app',
    (tester) async {
      GoogleFonts.config.allowRuntimeFetching = false;
      sqfliteFfiInit();
      await tester.runAsync(() async {
        app.db = await Db.open(
          path: inMemoryDatabasePath,
          factory: databaseFactoryFfiNoIsolate,
        );
      });
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: app.navigatorKey,
          builder: lockGate,
          home: const Text('library'),
        ),
      );
      appLocked.value = true;
      await tester.pump();
      // A notification opens a novel while locked.
      app.navigatorKey.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => const Text('secret')),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('secret'), findsNothing);
      expect(find.byType(LockPage), findsOneWidget);
      // Long work finishing elsewhere closes "the top route".
      app.navigatorKey.currentState!.pop();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(LockPage), findsOneWidget);
      expect(find.text('library'), findsNothing);
      appLocked.value = false;
      await tester.pump();
      expect(find.byType(LockPage), findsNothing);
      expect(find.text('library'), findsOneWidget);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      while (tester.takeException() != null) {}
    },
  );

  test('PIN wait: four free misses, then 30 s doubling, capped', () {
    expect(pinWait(4), Duration.zero);
    expect(pinWait(5), const Duration(seconds: 30));
    expect(pinWait(6), const Duration(seconds: 60));
    expect(pinWait(12), const Duration(minutes: 64));
    expect(pinWait(1000), const Duration(minutes: 64));
  });
}
