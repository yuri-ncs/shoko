import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shoko/theme.dart';

void main() {
  double scale(WidgetTester tester) =>
      tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale;

  Future<void> pumpPress(WidgetTester tester) => tester.pumpWidget(
    const Directionality(
      textDirection: TextDirection.ltr,
      child: Center(
        child: Press(
          child: ColoredBox(
            color: Color(0xFF000000),
            child: SizedBox(width: 100, height: 100),
          ),
        ),
      ),
    ),
  );

  testWidgets('Press: a held touch sinks after a moment', (tester) async {
    await pumpPress(tester);
    final g = await tester.startGesture(tester.getCenter(find.byType(Press)));
    await tester.pump(const Duration(milliseconds: 50));
    expect(scale(tester), 1); // not yet: it might become a scroll
    await tester.pump(const Duration(milliseconds: 80));
    await tester.pump();
    expect(scale(tester), .96);
    await g.up();
    await tester.pump();
    expect(scale(tester), 1);
  });

  testWidgets('Press: a touch that turns into a scroll sinks nothing', (
    tester,
  ) async {
    await pumpPress(tester);
    final g = await tester.startGesture(tester.getCenter(find.byType(Press)));
    await tester.pump(const Duration(milliseconds: 30));
    await g.moveBy(const Offset(0, -40));
    await tester.pump(const Duration(milliseconds: 200));
    expect(scale(tester), 1);
    await g.up();
    await tester.pumpAndSettle();
  });

  testWidgets('Press: a quick tap still dips', (tester) async {
    await pumpPress(tester);
    await tester.tap(find.byType(Press));
    await tester.pump();
    expect(scale(tester), .96);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    expect(scale(tester), 1);
    await tester.pumpAndSettle();
  });
}
