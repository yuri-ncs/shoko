import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'source_repo.dart' show readUpTo;

const autoUpdateKey = 'app_update_auto';
const updateCheckedKey = 'app_update_checked';
const pendingUpdateKey = 'app_update_pending';
const promptedVersionKey = 'app_update_prompted';
const _repo = 'yuri-ncs/shoko';
const _timeout = Duration(seconds: 25);

bool updateCheckDue(DateTime now, String? last) {
  final stamp = int.tryParse(last ?? '');
  if (stamp == null) return true;
  final elapsed = now.millisecondsSinceEpoch - stamp;
  return elapsed < 0 || elapsed >= const Duration(days: 1).inMilliseconds;
}

/// Only stable three-part releases with a GitHub SHA-256 digest are installable.
class AppUpdate {
  final String version, notes, _digest;
  final Uri url;
  final int size;

  AppUpdate._(this.version, this.notes, this.url, this.size, this._digest);

  static Future<AppUpdate?> latest(
    http.Client client,
    String current,
    List<String> abis,
  ) async {
    final uri = Uri.https('api.github.com', '/repos/$_repo/releases/latest');
    final request = http.Request('GET', uri)
      ..headers.addAll({
        'Accept': 'application/vnd.github+json',
        'User-Agent': 'Shoko-Android',
      });
    final response = await client.send(request).timeout(_timeout);
    // A tag can exist before the repository has published its first release.
    if (response.statusCode == 404) return null;
    if (response.statusCode != 200) {
      throw HttpException('GitHub ${response.statusCode}');
    }
    final bytes = await readUpTo(
      response.stream,
      1024 * 1024,
    ).timeout(_timeout);
    if (bytes == null) {
      throw const FormatException('Oversized release metadata');
    }
    final data = jsonDecode(utf8.decode(bytes));
    if (data is! Map<String, dynamic>) throw const FormatException();
    return parse(data, current, abis);
  }

  static AppUpdate? parse(
    Map<String, dynamic> release,
    String current,
    List<String> abis,
  ) {
    if (release['draft'] == true || release['prerelease'] == true) return null;
    final tag = release['tag_name'];
    if (tag is! String ||
        !RegExp(r'^v?\d{1,8}\.\d{1,8}\.\d{1,8}$').hasMatch(tag)) {
      throw const FormatException('Invalid release tag');
    }
    final version = tag.replaceFirst(RegExp('^v'), '');
    final installed = current.split('.').map(int.parse).toList();
    final available = version.split('.').map(int.parse).toList();
    if (installed.length != 3) throw const FormatException();
    final difference = Iterable<int>.generate(
      3,
      (i) => available[i] - installed[i],
    ).firstWhere((v) => v != 0, orElse: () => 0);
    if (difference <= 0) return null;

    final assets = release['assets'];
    if (assets is! List) throw const FormatException();
    final candidates = [
      for (final abi in abis)
        if (const {'arm64-v8a', 'armeabi-v7a', 'x86_64'}.contains(abi))
          'app-$abi-release.apk',
      'app-release.apk',
    ];
    for (final name in candidates) {
      for (final asset in assets.whereType<Map>()) {
        if (asset['name'] != name) continue;
        final digest = asset['digest'], size = asset['size'];
        if (digest is! String ||
            !RegExp(r'^sha256:[0-9a-f]{64}$').hasMatch(digest) ||
            size is! int ||
            size <= 0 ||
            size > 512 * 1024 * 1024) {
          throw const FormatException('Invalid APK metadata');
        }
        final notes = release['body'];
        return AppUpdate._(
          version,
          notes is String ? notes.trim() : '',
          Uri.https('github.com', '/$_repo/releases/download/$tag/$name'),
          size,
          digest.substring(7),
        );
      }
    }
    throw const FormatException('Missing compatible APK');
  }

  /// Save only the selected asset and a short excerpt for offline confirmation.
  String pendingRelease() => jsonEncode({
    'tag_name': url.pathSegments[url.pathSegments.length - 2],
    'body': notes.length <= 4000 ? notes : '${notes.substring(0, 4000)}…',
    'assets': [
      {
        'name': url.pathSegments.last,
        'size': size,
        'digest': 'sha256:$_digest',
      },
    ],
  });

  Future<bool> verified(File file) async =>
      await file.exists() &&
      await file.length() == size &&
      (await sha256.bind(file.openRead()).single).toString() == _digest;

  /// Stream to private storage. The installer can only see a complete file.
  Future<void> download(
    http.Client client,
    File apk, {
    void Function(double)? onProgress,
  }) async {
    if (await verified(apk)) return;
    final partial = File(
      '${apk.path}.${DateTime.now().microsecondsSinceEpoch}.part',
    );
    try {
      final response = await client
          .send(http.Request('GET', url))
          .timeout(_timeout);
      if (response.statusCode != 200) {
        throw HttpException('GitHub ${response.statusCode}');
      }
      var received = 0;
      await response.stream
          .timeout(_timeout)
          .map((chunk) {
            received += chunk.length;
            if (received > size) throw const FormatException('Oversized APK');
            onProgress?.call(received / size);
            return chunk;
          })
          .pipe(partial.openWrite());
      if (!await verified(partial)) throw const FormatException('Invalid APK');
      await partial.rename(apk.path);
    } finally {
      if (await partial.exists()) await partial.delete();
    }
  }
}
