import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shoko/theme.dart';

void main() {
  tearDown(() => applyTextSize(null));

  testWidgets('the app text size multiplies the system one, not the chapter', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    late double app, chapter;
    await tester.pumpWidget(
      ValueListenableBuilder<int>(
        valueListenable: appearance,
        builder: (_, _, _) => MaterialApp(
          builder: (context, child) => withAppTextSize(context, child!),
          home: Builder(
            builder: (context) {
              app = MediaQuery.textScalerOf(context).scale(10);
              return withoutAppTextSize(
                context,
                Builder(
                  builder: (context) {
                    chapter = MediaQuery.textScalerOf(context).scale(10);
                    return const SizedBox();
                  },
                ),
              );
            },
          ),
        ),
      ),
    );
    expect([app, chapter], [closeTo(12, .01), closeTo(12, .01)]);
    applyTextSize('1.3');
    await tester.pump();
    expect([app, chapter], [closeTo(15.6, .01), closeTo(12, .01)]);
  });

  test('a stored size that is not one of the choices is the default', () {
    for (final bad in [null, '', 'x', '40', '-1', 'NaN']) {
      applyTextSize('1.15');
      applyTextSize(bad);
      expect(appTextSize, 1, reason: '$bad');
    }
  });
}
