import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shoko/library_page.dart' show blurPicture;

void main() {
  testWidgets('blurPicture: small, the cover proportions, once', (
    tester,
  ) async {
    final png = File('assets/icon/shoko-coral-1024.png').readAsBytesSync();
    final image = (await tester.runAsync(() => blurPicture(png)))!;
    expect((image.width, image.height), (96, 96)); // the icon is square
    image.dispose();
    expect(
      await tester.runAsync(() => blurPicture(Uint8List.fromList([1, 2, 3]))),
      isNull,
    );
  });
}
