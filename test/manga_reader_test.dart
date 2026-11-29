import 'package:flutter_test/flutter_test.dart';
import 'package:shoko/manga_reader_page.dart' show sideTurn;

void main() {
  test('sideTurn: the outer thirds turn the page, the middle does not', () {
    // Right to left (manga): the left side moves the story on.
    expect(sideTurn(10, 300, rtl: true), 1);
    expect(sideTurn(290, 300, rtl: true), -1);
    // Left to right: the other way round.
    expect(sideTurn(10, 300, rtl: false), -1);
    expect(sideTurn(290, 300, rtl: false), 1);
    expect(sideTurn(150, 300, rtl: true), 0);
    expect(sideTurn(150, 0, rtl: true), 0); // no size yet
  });
}
