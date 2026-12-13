import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shoko/db.dart';
import 'package:shoko/explore_page.dart';
import 'package:shoko/main.dart' as app;
import 'package:shoko/script_source.dart';
import 'package:shoko/sources.dart';
import 'package:sqflite/sqflite.dart';
import 'package:webview_flutter/webview_flutter.dart';

class _Runner extends ScriptRunner {
  bool blocked = true;

  @override
  Future<Object?> call(String op, List<Object?> args) async {
    if (op != 'popular') return null;
    if (blocked) throw const ScriptError('Verify', blocked: true);
    return [
      {'title': 'Available book', 'key': 'book'},
    ];
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'the source browser opens and returning retries the blocked catalog',
    (tester) async {
      app.db = await Db.open(path: inMemoryDatabasePath);
      addTearDown(app.db.close);
      final runner = _Runner();
      final site = ScriptSource(
        const SourceRow(
          id: 'test/site',
          name: 'Site',
          lang: 'en',
          origins: ['https://site.invalid'],
          version: 1,
        ),
        runner,
      );
      sourceRegistry.set([site], {site.id});
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: ExplorePage(sourceId: site.id)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Verify'), findsOneWidget);
      await tester.tap(find.byTooltip('Open in browser'));
      for (
        var i = 0;
        i < 80 && find.byType(WebViewWidget).evaluate().isEmpty;
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(WebViewWidget), findsOneWidget);
      expect(find.text('site.invalid'), findsOneWidget);
      runner.blocked = false;
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Available book'), findsOneWidget);
      expect(site.needsVerification.value, isFalse);
    },
  );
}
