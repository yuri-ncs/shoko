import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shoko/db.dart';
import 'package:shoko/main.dart' as app;
import 'package:shoko/models.dart';
import 'package:shoko/reader_audio.dart';
import 'package:shoko/reader_page.dart';
import 'package:sqflite/sqflite.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Android media playback survives a chapter handoff and resumes', (
    tester,
  ) async {
    final first = ReaderAudio()..attach((_) {});
    final next = ReaderAudio();
    addTearDown(() async {
      await next.stop();
      next.dispose();
      first.dispose();
    });
    expect(await first.play(label: 'Read aloud'), isTrue);
    next.attach((_) {});
    first.dispose();
    expect(await next.play(label: 'Read aloud'), isTrue);
    await next.pause();
    expect(await next.play(label: 'Read aloud'), isTrue);
    await next.stop();
  });

  // Requires an installed English voice. Press Home during the first
  // paragraph, then return once both chapters have finished.
  if (const bool.fromEnvironment('SHOKO_LIVE_TTS')) {
    testWidgets('Android speaks two chapters while the activity is paused', (
      tester,
    ) async {
      final db = app.db = await Db.open(path: inMemoryDatabasePath);
      addTearDown(db.close);
      final id = await db.addNovel(
        const NovelInfo('audio', 'Audio', '', ''),
        const [ChapterRef('One', 'book/1'), ChapterRef('Two', 'book/2')],
        DateTime.now(),
        source: 'local-book',
      );
      await db.saveContent(
        (await db.chapter(id, 1))!.id,
        'This is a test of background playback. Reading continues when the application is in the background.\n\nThe first chapter is ending now.',
      );
      await db.saveContent(
        (await db.chapter(id, 2))!.id,
        'The second chapter is now complete.',
      );
      await tester.pumpWidget(
        MaterialApp(home: ReaderPage(novelId: id, ord: 1, speak: true)),
      );
      for (var i = 0; i < 100 && find.text('One').evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      bool background = false;
      for (var i = 0; i < 180; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
        if ((await db.chapter(id, 2))!.progress == 1) {
          background =
              tester.binding.lifecycleState == AppLifecycleState.paused;
          break;
        }
      }
      expect(background, isTrue);
      for (
        var i = 0;
        i < 80 && tester.binding.lifecycleState != AppLifecycleState.resumed;
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      await tester.pumpAndSettle();
      expect(find.text('Two'), findsWidgets);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 500));
    });
  }
}
