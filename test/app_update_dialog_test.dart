import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shoko/app_update_worker.dart';
import 'package:shoko/app_update.dart';
import 'package:shoko/app_update_dialog.dart';
import 'package:shoko/db.dart';

class _Settings extends Fake implements Db {
  final values = <String, String>{};

  @override
  Future<String?> getSetting(String key) async => values[key];

  @override
  Future<void> setSetting(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> deleteSetting(String key) async {
    values.remove(key);
  }

  @override
  Future<bool> claimInterval(
    String key,
    DateTime now,
    Duration interval,
  ) async {
    if (!updateCheckDue(now, values[key])) return false;
    values[key] = now.millisecondsSinceEpoch.toString();
    return true;
  }
}

class _Device extends UpdateDevice {
  _Device(this.folder);
  final Directory folder;
  bool connected = true;
  final changes = StreamController<bool>.broadcast(sync: true);
  @override
  Future<File> get apk async => File('${folder.path}/update.apk');
  @override
  Future<String> get version async => '1.6.5';
  @override
  Future<List<String>> get abis async => ['arm64-v8a'];
  @override
  Future<bool> get wifi async => connected;
  @override
  Stream<bool> get wifiChanges => changes.stream;
}

void main() {
  late _Device device;
  late _Settings db;
  late int requests;
  late http.Client client;
  setUp(() {
    db = _Settings();
    device = _Device(Directory.systemTemp.createTempSync('shoko-update-ui-'));
    requests = 0;
    client = MockClient((request) async {
      requests++;
      final bytes = utf8.encode('sample');
      if (request.url.host == 'github.com') {
        return http.Response.bytes(bytes, 200);
      }
      return http.Response(
        jsonEncode({
          'tag_name': 'v1.7.0',
          'body': 'Changes in this release',
          'assets': [
            {
              'name': 'app-arm64-v8a-release.apk',
              'size': bytes.length,
              'digest': 'sha256:${sha256.convert(bytes)}',
            },
          ],
        }),
        200,
      );
    });
  });
  tearDown(() async {
    client.close();
    await device.changes.close();
    device.folder.deleteSync(recursive: true);
  });

  test(
    'automatic download needs Wi-Fi and respects opt-out and daily limit',
    () async {
      db.values[autoUpdateKey] = '0';
      expect(await fetchAppUpdate(db, device, client), isNull);
      db.values[autoUpdateKey] = '1';
      device.connected = false;
      expect(await fetchAppUpdate(db, device, client), isNull);
      expect(requests, 0);
      device.connected = true;
      expect((await fetchAppUpdate(db, device, client))?.version, '1.7.0');
      expect(await fetchAppUpdate(db, device, client), isNull);
      expect(requests, 2);
      device.connected = false;
      expect((await pendingUpdate(db, device))?.version, '1.7.0');
      await (await device.apk).writeAsString('broken');
      expect(await pendingUpdate(db, device), isNull);
      expect(db.values[pendingUpdateKey], isNull);
      expect(db.values[updateCheckedKey], isNull);
    },
  );

  test('loss of Wi-Fi cancels a download and allows retry', () async {
    final update = await AppUpdate.latest(
      client,
      await device.version,
      await device.abis,
    );
    final interrupted = MockClient((_) async {
      device.changes.add(false);
      return http.Response('sample', 200);
    });
    await expectLater(
      downloadOnWifi(update!, device, interrupted),
      throwsA(isA<WifiRequired>()),
    );
    expect(device.folder.listSync(), isEmpty);
  });

  testWidgets('cached update opens offline and waits for confirmation', (
    tester,
  ) async {
    var installs = 0;
    const channel = MethodChannel('shoko/update');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      expect(call.method, 'install');
      expect(call.arguments, '1.7.0');
      installs++;
      return installs == 2;
    });
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final context = tester.element(find.byType(Scaffold));
    await tester.runAsync(() async {
      await fetchAppUpdate(db, device, client);
      device.connected = false;
      unawaited(checkAppUpdate(context, db, automatic: true, device: device));
      for (var i = 0; i < 200 && db.values[promptedVersionKey] == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pumpAndSettle();
    expect(find.text('Changes in this release'), findsOneWidget);
    expect(installs, 0);
    await tester.tap(find.text('Install'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Allow installs'), findsOneWidget);
    await tester.tap(find.text('Install'));
    await tester.pumpAndSettle();
    expect(installs, 2);
  });
}
