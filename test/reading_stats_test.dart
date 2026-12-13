import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shoko/db.dart';
import 'package:shoko/l10n.dart';
import 'package:shoko/main.dart' as app;
import 'package:shoko/models.dart';
import 'package:shoko/reading_stats.dart';
import 'package:shoko/theme.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  setUpAll(() async {
    app.db = await Db.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfiNoIsolate,
    );
  });
  tearDownAll(() => app.db.close());
  testWidgets(
    'selecting a date, changing periods and returning to today on a small phone',
    (tester) async {
      final today = DateTime.now();
      final id = await tester.runAsync(() async {
        final book = await app.db.addNovel(
          const NovelInfo(
            'test',
            'A long title that takes up more than one line on a compact phone',
            '',
            '',
          ),
          [
            const ChapterRef('One', 'book/1'),
            const ChapterRef('Two', 'book/2'),
          ],
          today,
        );
        await app.db.addHistory(book, 1, 'One', today);
        await app.db.addHistory(
          book,
          2,
          'Two',
          DateTime(today.year, today.month, today.day - 8),
        );
        return book;
      });
      expect(id, isNotNull);
      tester.view.physicalSize = const Size(320, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      applyLanguage('pt');
      addTearDown(() => applyLanguage('en'));
      await tester.pumpWidget(
        MaterialApp(
          theme: buildShokoTheme(),
          home: const MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(1.35)),
            child: ReadingStatsPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('1 capítulo em 1 dia'), findsOneWidget);
      expect(find.text('Obras mais lidas'), findsOneWidget);
      await tester.tap(find.byTooltip('Período anterior'));
      await tester.pumpAndSettle();
      expect(find.text('1 capítulo em 1 dia'), findsOneWidget);
      await tester.tap(find.byTooltip('Período anterior'));
      await tester.pumpAndSettle();
      expect(find.text('Sem leituras'), findsOneWidget);
      await tester.tap(find.text('Mês'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Pico em'), findsOneWidget);
      final date = find.text('${today.day}').first;
      await tester.ensureVisible(date);
      await tester.tap(date);
      await tester.pumpAndSettle();
      expect(find.textContaining('Pico em'), findsNothing);
      expect(find.textContaining('· 1 capítulo'), findsOneWidget);
      await tester.runAsync(() => GoogleFonts.pendingFonts());
      await tester.pumpAndSettle();
    },
  );
}
