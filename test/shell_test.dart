import 'package:flutter_test/flutter_test.dart';
import 'package:shoko/shell.dart' show swipeTab;

void main() {
  test('swipeTab: left goes on, right goes back, one tab at a time', () {
    expect(swipeTab(1, -80, 0, 5), 2);
    expect(swipeTab(1, 80, 0, 5), 0);
    expect(swipeTab(1, -400, 0, 5), 2); // a long swipe is still one tab
    // A quick flick counts even if short; its direction wins.
    expect(swipeTab(2, -10, -900, 5), 3);
    expect(swipeTab(2, -60, 900, 5), 1);
    // Too short and too slow: stays.
    expect(swipeTab(2, 20, 100, 5), 2);
    // At the ends it stays put.
    expect(swipeTab(4, -80, 0, 5), 4);
    expect(swipeTab(0, 80, 0, 5), 0);
  });
}
