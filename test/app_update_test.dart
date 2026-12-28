import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shoko/app_update.dart';

void main() {
  final bytes = utf8.encode('apk');
  final asset = {
    'name': 'app-arm64-v8a-release.apk',
    'size': bytes.length,
    'digest': 'sha256:${sha256.convert(bytes)}',
  };
  final release = {
    'tag_name': 'v1.10.0',
    'body': 'Notes',
    'assets': [asset],
  };
  test(
    'metadata larger than one MiB is rejected even for a valid release',
    () async {
      final client = MockClient(
        (_) async => http.Response(
          jsonEncode({...release, 'body': 'x' * (1024 * 1024)}),
          200,
        ),
      );
      await expectLater(
        AppUpdate.latest(client, '1.6.5', ['arm64-v8a']),
        throwsFormatException,
      );
    },
  );

  test('automatic checks are due at 24 hours and handle a clock reset', () {
    final now = DateTime(2026, 12, 28);
    String stamp(int hours) =>
        now.subtract(Duration(hours: hours)).millisecondsSinceEpoch.toString();
    expect(updateCheckDue(now, null), isTrue);
    expect(updateCheckDue(now, stamp(23)), isFalse);
    expect(updateCheckDue(now, stamp(24)), isTrue);
    expect(updateCheckDue(now, stamp(-1)), isTrue);
  });

  test(
    'a tag without a published release is not a connectivity failure',
    () async {
      Future<AppUpdate?> latest(int code) => AppUpdate.latest(
        MockClient((request) async {
          expect(
            request.url.toString(),
            'https://api.github.com/repos/yuri-ncs/shoko/releases/latest',
          );
          expect(request.headers.containsKey('authorization'), isFalse);
          return http.Response('', code);
        }),
        '1.6.5',
        ['arm64-v8a'],
      );
      expect(await latest(404), isNull);
      await expectLater(latest(403), throwsA(isA<HttpException>()));
    },
  );

  test(
    'prefers the device ABI and constructs the URL from the fixed repository',
    () {
      final multi = {
        ...release,
        'assets': [
          {...asset, 'name': 'app-release.apk'},
          asset,
          {
            ...asset,
            'name': 'app-x86_64-release.apk',
            'browser_download_url': 'https://example.org/fake.apk',
          },
        ],
      };
      AppUpdate? parse(List<String> abis) =>
          AppUpdate.parse(multi, '1.6.5', abis);
      expect(
        parse(['x86_64', 'arm64-v8a'])!.url.toString(),
        'https://github.com/yuri-ncs/shoko/releases/download/v1.10.0/app-x86_64-release.apk',
      );
      expect(parse(['armeabi-v7a'])!.url.pathSegments.last, 'app-release.apk');
      expect(AppUpdate.parse({...release, 'draft': true}, '1.6.5', []), isNull);
      expect(
        () => AppUpdate.parse(
          {...release, 'tag_name': 'v2.0.0/other'},
          '1.6.5',
          [],
        ),
        throwsFormatException,
      );
    },
  );

  test('checks stable versions numerically and picks the supported ABI', () {
    final update = AppUpdate.parse(release, '1.9.9', ['x86', 'arm64-v8a'])!;
    expect(update.notes, 'Notes');
    expect(update.url.host, 'github.com');
    expect(update.url.pathSegments.last, asset['name']);
    expect(AppUpdate.parse(release, '1.10.0', []), isNull);
    expect(AppUpdate.parse(release, '2.0.0', []), isNull);
    expect(
      AppUpdate.parse({...release, 'prerelease': true}, '1.0.0', []),
      isNull,
    );
    expect(
      () => AppUpdate.parse(release, '1.0.0', ['x86']),
      throwsFormatException,
    );
    expect(
      () => AppUpdate.parse(
        {
          ...release,
          'assets': [
            {...asset, 'digest': null},
          ],
        },
        '1.0.0',
        ['arm64-v8a'],
      ),
      throwsFormatException,
    );
  });
  test('only a complete APK matching the release digest is kept', () async {
    final dir = await Directory.systemTemp.createTemp('shoko-update');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/update.apk');
    final update = AppUpdate.parse(release, '1.0.0', ['arm64-v8a'])!;
    for (final body in ['bad', 'a', 'long', 'apk']) {
      final client = MockClient((_) async => http.Response(body, 200));
      final download = update.download(client, file);
      if (body == 'apk') {
        await download;
        expect(await file.readAsBytes(), bytes);
      } else {
        await expectLater(download, throwsFormatException);
        expect(await file.exists(), isFalse);
        expect(await dir.list().isEmpty, isTrue);
      }
    }
  });
}
