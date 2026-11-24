import 'package:flutter_test/flutter_test.dart';
import 'package:shoko/battery_prompt.dart';

void main() {
  test('isAggressiveOem', () {
    expect(isAggressiveOem('samsung'), isTrue);
    expect(isAggressiveOem('Samsung '), isTrue);
    expect(isAggressiveOem('XIAOMI'), isTrue);
    expect(isAggressiveOem('Google'), isFalse);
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
