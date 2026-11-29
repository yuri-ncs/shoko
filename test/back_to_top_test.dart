import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shoko/theme.dart';

void main() {
  testWidgets('BackToTop: shows two screens down and brings the list back', (
    tester,
  ) async {
    final list = ScrollController();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BackToTop(
            child: ListView(
              controller: list,
              children: [
                // A sideways row inside must not move the button.
                SizedBox(
                  height: 100,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      for (var i = 0; i < 50; i++) const SizedBox(width: 100),
                    ],
                  ),
                ),
                for (var i = 0; i < 200; i++)
                  SizedBox(height: 60, child: Text('row $i')),
              ],
            ),
          ),
        ),
      ),
    );
    final button = find.byIcon(Symbols.arrow_upward_rounded);
    bool shown() =>
        tester
            .widget<IgnorePointer>(
              find
                  .ancestor(of: button, matching: find.byType(IgnorePointer))
                  .first,
            )
            .ignoring ==
        false;

    expect(shown(), isFalse);
    await tester.drag(find.byType(ListView).last, const Offset(-2000, 0));
    await tester.pumpAndSettle();
    expect(shown(), isFalse);

    final screen =
        tester.view.physicalSize.height / tester.view.devicePixelRatio;
    list.jumpTo(screen * 3);
    await tester.pumpAndSettle();
    expect(shown(), isTrue);

    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(list.offset, 0);
    expect(shown(), isFalse);
  });
}
