import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import 'app_update.dart';
import 'db.dart';

/// These plugins also run in WorkManager's engine, which has no Activity.
class UpdateDevice {
  const UpdateDevice();

  Future<String> get version async =>
      (await PackageInfo.fromPlatform()).version;
  Future<List<String>> get abis async =>
      (await DeviceInfoPlugin().androidInfo).supportedAbis;
  Future<File> get apk async {
    final root = await getTemporaryDirectory();
    final dir = await Directory(
      '${root.path}/shoko-updates',
    ).create(recursive: true);
    return File('${dir.path}/update.apk');
  }

  Future<bool> get wifi async => (await Connectivity().checkConnectivity())
      .contains(ConnectivityResult.wifi);

  Stream<bool> get wifiChanges => Connectivity().onConnectivityChanged.map(
    (results) => results.contains(ConnectivityResult.wifi),
  );
}

class WifiRequired implements Exception {
  const WifiRequired();
}

/// Stop the transfer on a network change, even after the first response.
Future<void> downloadOnWifi(
  AppUpdate update,
  UpdateDevice device,
  http.Client client, {
  void Function(double)? onProgress,
}) async {
  if (!await device.wifi) throw const WifiRequired();
  var disconnected = false;
  final subscription = device.wifiChanges.listen((connected) {
    if (!connected) {
      disconnected = true;
      client.close();
    }
  });
  try {
    await update.download(
      client,
      await device.apk,
      onProgress: (progress) {
        if (disconnected) throw const WifiRequired();
        onProgress?.call(progress);
      },
    );
  } on Exception {
    if (disconnected) throw const WifiRequired();
    rethrow;
  } finally {
    await subscription.cancel();
  }
}

/// Revalidate the file before offering installation, even when offline.
Future<AppUpdate?> pendingUpdate(
  Db db,
  UpdateDevice device, {
  String? dismissed,
}) async {
  final raw = await db.getSetting(pendingUpdateKey);
  if (raw == null) return null;
  final apk = await device.apk;
  try {
    final data = jsonDecode(raw);
    if (data is Map<String, dynamic>) {
      final update = AppUpdate.parse(
        data,
        await device.version,
        await device.abis,
      );
      if (update != null && update.version == dismissed) return null;
      if (update != null && await update.verified(apk)) return update;
    }
  } on FormatException {
    // A stale or corrupt cache can be replaced by the next check.
  }
  await db.deleteSetting(pendingUpdateKey);
  await db.deleteSetting(updateCheckedKey);
  if (await apk.exists()) await apk.delete();
  return null;
}

/// Never start the installer from a background task.
Future<AppUpdate?> fetchAppUpdate(
  Db db,
  UpdateDevice device,
  http.Client client,
) async {
  if (await db.getSetting(autoUpdateKey) == '0' || !await device.wifi) {
    return null;
  }
  final now = DateTime.now();
  if (!await db.claimInterval(updateCheckedKey, now, const Duration(days: 1))) {
    return null;
  }
  try {
    final update = await AppUpdate.latest(
      client,
      await device.version,
      await device.abis,
    );
    if (update == null || await db.getSetting(autoUpdateKey) == '0') {
      return null;
    }
    final cached = await db.getSetting(pendingUpdateKey);
    if (cached == update.pendingRelease() &&
        await update.verified(await device.apk)) {
      return null;
    }
    await downloadOnWifi(update, device, client);
    if (await db.getSetting(autoUpdateKey) == '0') return null;
    await db.setSetting(pendingUpdateKey, update.pendingRelease());
    return update;
  } on Exception {
    // A connection failure shouldn't postpone the next attempt for a day.
    await db.deleteSetting(updateCheckedKey);
    rethrow;
  }
}
