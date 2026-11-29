import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shoko/db.dart';
import 'package:shoko/main.dart' as app;
import 'package:shoko/models.dart';
import 'package:shoko/reader_page.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// Keeps the wakelock's state instead of asking the system.
class _Wakelock extends WakelockPlusWindowsPlugin {
  bool on = false;

  @override
  Future<void> toggle({required bool enable}) async => on = enable;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  final lock = _Wakelock();
  final voice = <String>[]; // methods called on the text-to-speech plugin
  late int novelId;

  setUpAll(() async {
    wakelockPlusPlatformInstance = lock;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('flutter_tts'), (
          call,
        ) async {
          voice.add(call.method);
          return 1;
        });
    app.db = await Db.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfiNoIsolate,
    );
    novelId = await app.db.addNovel(
      const NovelInfo('n', 'Novel', '', 'https://example.com/n/2'),
      [
        const ChapterRef('Chapter 1', 'https://example.com/n/1'),
        const ChapterRef('Chapter 2', 'https://example.com/n/2'),
      ],
      DateTime(2026),
    );
    for (final c in await app.db.chapters(novelId)) {
      await app.db.saveContent(c.id, 'The only paragraph of ${c.title}.');
    }
  });

  /// Lets the database answer, without moving the clock: page transitions
  /// stay where they are.
  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 100 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(done(), isTrue);
  }

  testWidgets('reading aloud into the next chapter keeps the voice and the '
      'screen on', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: ReaderPage(novelId: novelId, ord: 1, speak: true)),
    );
    await until(tester, () => voice.contains('speak'));
    expect(lock.on, isTrue);

    // The voice finishes the chapter's only paragraph: the next chapter
    // opens and goes on reading, before the old reader is gone (on a phone
    // its database calls end well within the page transition).
    voice.clear();
    tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'flutter_tts',
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('speak.onComplete'),
      ),
      (_) {},
    );
    await until(tester, () => voice.contains('speak'));
    await tester.pump(const Duration(seconds: 1)); // the transition ends
    await tester.pump(const Duration(seconds: 1));
    expect(tester.widget<ReaderPage>(find.byType(ReaderPage)).ord, 2);
    expect(voice.last, 'speak');
    expect(lock.on, isTrue);

    // Closing the reader lets the screen sleep.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    expect(lock.on, isFalse);
  });
}
