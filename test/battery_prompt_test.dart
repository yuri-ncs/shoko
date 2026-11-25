import 'package:flutter_test/flutter_test.dart';
import 'package:shoko/battery_prompt.dart';

void main() {
  test('isAggressiveOem', () {
    expect(isAggressiveOem('samsung'), isTrue);
    expect(isAggressiveOem('Samsung '), isTrue);
    expect(isAggressiveOem('XIAOMI'), isTrue);
    expect(isAggressiveOem('Google'), isFalse);
  });

  test('"Not now" keeps the prompt away for a week', () {
    final now = DateTime(2026, 11, 21, 12);
    String at(Duration ago) => '${now.subtract(ago).millisecondsSinceEpoch}';
    expect(batteryPromptSnoozed(null, now), isFalse);
    expect(batteryPromptSnoozed('garbage', now), isFalse);
    expect(batteryPromptSnoozed(at(const Duration(days: 6)), now), isTrue);
    expect(batteryPromptSnoozed(at(const Duration(days: 8)), now), isFalse);
  });

  test('staleLabel', () {
    final now = DateTime(2026, 11, 21, 12);
    expect(staleLabel(null, now), isNull);
    expect(staleLabel(now.subtract(const Duration(days: 2)), now), isNull);
    expect(
      staleLabel(now.subtract(const Duration(days: 3)), now),
      'checked 3 days ago',
    );
  });
}
