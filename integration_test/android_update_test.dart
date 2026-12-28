import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:shoko/app_update_worker.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'the Android installer rejects an invalid APK before asking for permission',
    (tester) async {
      const channel = MethodChannel('shoko/update');
      const device = UpdateDevice();
      final abis = await device.abis;
      expect(abis, isNotEmpty);
      final apk = await device.apk;
      expect(apk.path, endsWith('/cache/shoko-updates/update.apk'));
      await apk.create(exclusive: true);
      addTearDown(() => apk.delete());
      await apk.writeAsString('invalid');
      await expectLater(
        channel.invokeMethod<bool>('install', '1.6.6'),
        throwsA(
          isA<PlatformException>().having(
            (e) => e.code,
            'code',
            'incompatible',
          ),
        ),
      );
    },
  );
}
