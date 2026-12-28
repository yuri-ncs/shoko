import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shoko/backup_page.dart';
import 'package:shoko/l10n.dart';

void main() {
  testWidgets('backup preview lists script sources and requires a choice', (
    tester,
  ) async {
    applyLanguage('pt');
    addTearDown(() => applyLanguage('en'));
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final context = tester.element(find.byType(Scaffold));
    for (final accept in [false, true]) {
      final choice = confirmBackup(context, 'shoko-test.shoko', (
        added: 2,
        existing: 3,
        chapters: 42,
        settings: 4,
        sources: ['Reader A', 'Reader B'],
      ));
      await tester.pumpAndSettle();
      expect(find.text('shoko-test.shoko'), findsOneWidget);
      expect(find.text('2 obras novas'), findsOneWidget);
      expect(find.text('3 já na sua biblioteca'), findsOneWidget);
      expect(find.text('42 capítulos no backup'), findsOneWidget);
      expect(find.textContaining('4 configurações'), findsOneWidget);
      expect(find.text('Reader A, Reader B'), findsOneWidget);
      await tester.tap(find.text(accept ? t('Restore') : t('Cancel')));
      await tester.pumpAndSettle();
      expect(await choice, accept);
    }
  });
}
