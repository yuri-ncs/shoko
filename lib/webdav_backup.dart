import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'db.dart';

const _storage = FlutterSecureStorage();
const _configKey = 'webdav_connection';
const _fileLimit = 64 * 1024 * 1024;
const _timeout = Duration(seconds: 45);
const _magic = [0x53, 0x48, 0x4f, 0x4b, 0x4f, 0x01];
const _saltLength = 16;
const _nonceLength = 12;
const _tagLength = 16;

class WebDavConfig {
  final Uri folder;
  final String username, password, passphrase;

  WebDavConfig(String endpoint, this.username, this.password, this.passphrase)
    : folder = _folder(endpoint);

  static Uri _folder(String endpoint) {
    final uri = Uri.tryParse(endpoint.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw const FormatException('Expected a plain HTTPS WebDAV folder URL');
    }
    final value = uri.toString();
    return value.endsWith('/') ? uri : Uri.parse('$value/');
  }

  static Future<WebDavConfig?> read() async {
    final saved = await _storage.read(key: _configKey);
    if (saved == null) return null;
    final data = jsonDecode(saved) as Map<String, dynamic>;
    return WebDavConfig(
      data['folder'] as String,
      data['username'] as String,
      data['password'] as String,
      data['passphrase'] as String,
    );
  }

  Future<void> save() => _storage.write(
    key: _configKey,
    value: jsonEncode({
      'folder': '$folder',
      'username': username,
      'password': password,
      'passphrase': passphrase,
    }),
  );

  static Future<void> forget() => _storage.delete(key: _configKey);
}

enum WebDavFailure {
  unauthorized,
  conflict,
  noValidator,
  invalid,
  tooLarge,
  server,
}

class WebDavException implements Exception {
  final WebDavFailure failure;
  final int? status;

  const WebDavException(this.failure, [this.status]);
}

typedef _Progress =
    Map<(String, String), Map<String, ({double fraction, bool pointer})>>;
typedef _RemoteFile = ({Uint8List bytes, String? etag});

enum _Resource {
  backup('shoko-backup-v1.enc'),
  progress('shoko-progress-v1.enc');

  final String filename;
  const _Resource(this.filename);
}

class WebDavBackup {
  final WebDavConfig config;
  final http.Client _client;

  WebDavBackup(this.config, {http.Client? client})
    : _client = client ?? http.Client();

  void close() => _client.close();

  Future<void> uploadBackup(Db db) async {
    const resource = _Resource.backup;
    final previous = await _read(resource);
    // Verify the passphrase before replacing a backup from another device.
    if (previous != null) await _decrypt(previous, resource);
    if (await db.comicBackupBytes() > _fileLimit) {
      throw const WebDavException(WebDavFailure.tooLarge);
    }
    final data = await db.exportData(settings: false);
    await _write(resource, data, previous: previous);
  }

  Future<Map<String, dynamic>?> downloadBackup() async {
    const resource = _Resource.backup;
    final file = await _read(resource);
    if (file == null) return null;
    final data = await _decrypt(file, resource);
    if (data is! Map<String, dynamic> || data['app'] != 'shoko') {
      throw const WebDavException(WebDavFailure.invalid);
    }
    return data;
  }

  Future<void> syncProgress(Db db) async {
    const resource = _Resource.progress;
    final file = await _read(resource);
    final remote = file == null
        ? <(String, String), Map<String, ({double fraction, bool pointer})>>{}
        : _decodeProgress(await _decrypt(file, resource));
    final local = await db.readingProgress();
    final merged = _mergeProgress(remote, local);
    if (merged != remote) {
      await _write(resource, _encodeProgress(merged), previous: file);
    }
    // The transaction rechecks local progress in case it changed during the upload.
    await db.mergeReadingProgress(remote);
  }

  Future<http.StreamedResponse> _request(
    String method,
    _Resource resource, {
    Map<String, String> headers = const {},
    Uint8List? bytes,
  }) async {
    final request =
        http.Request(method, config.folder.resolve(resource.filename))
          ..followRedirects = false
          ..headers.addAll(headers);
    if (config.username.isNotEmpty || config.password.isNotEmpty) {
      final credentials = base64Encode(
        utf8.encode('${config.username}:${config.password}'),
      );
      request.headers['authorization'] = 'Basic $credentials';
    }
    if (bytes != null) request.bodyBytes = bytes;
    return _client.send(request).timeout(_timeout);
  }

  Future<_RemoteFile?> _read(_Resource resource) async {
    final response = await _request(
      'GET',
      resource,
      headers: {'cache-control': 'no-cache'},
    );
    if (response.statusCode == 404) {
      await response.stream.drain<void>().timeout(_timeout);
      return null;
    }
    if (response.statusCode != 200) _fail(response.statusCode);
    if ((response.contentLength ?? 0) > _fileLimit) {
      throw const WebDavException(WebDavFailure.tooLarge);
    }
    final bytes = await _readBytes(response.stream).timeout(_timeout);
    return (bytes: bytes, etag: response.headers['etag']);
  }

  Future<void> _write(
    _Resource resource,
    Object data, {
    required _RemoteFile? previous,
  }) async {
    final etag = previous?.etag;
    if (previous != null && (etag == null || !_strongETag.hasMatch(etag))) {
      throw const WebDavException(WebDavFailure.noValidator);
    }
    final response = await _request(
      'PUT',
      resource,
      headers: {
        'content-type': 'application/octet-stream',
        if (etag == null) 'if-none-match': '*' else 'if-match': etag,
      },
      bytes: await _encryptEnvelope(data, config.passphrase, resource.filename),
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      _fail(response.statusCode);
    }
    await response.stream.drain<void>().timeout(_timeout);
  }

  Future<Object?> _decrypt(_RemoteFile file, _Resource resource) =>
      _decryptEnvelope(file.bytes, config.passphrase, resource.filename);
}

final _strongETag = RegExp(r'^"[\x21\x23-\x7e\x80-\xff]*"$');

Never _fail(int status) => throw WebDavException(switch (status) {
  401 || 403 => WebDavFailure.unauthorized,
  409 || 412 => WebDavFailure.conflict,
  413 => WebDavFailure.tooLarge,
  _ => WebDavFailure.server,
}, status);

Future<Uint8List> _readBytes(Stream<List<int>> stream) async {
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in stream) {
    if (bytes.length + chunk.length > _fileLimit) {
      throw const WebDavException(WebDavFailure.tooLarge);
    }
    bytes.add(chunk);
  }
  return bytes.takeBytes();
}

Future<SecretKey> _deriveKey(String passphrase, List<int> salt) => Pbkdf2(
  macAlgorithm: Hmac.sha256(),
  iterations: 600000,
  bits: 256,
).deriveKeyFromPassword(password: passphrase, nonce: salt);

Future<Uint8List> _encryptEnvelope(
  Object data,
  String passphrase,
  String resource,
) => Isolate.run(() async {
  final plaintext = JsonUtf8Encoder().convert(data);
  if (plaintext.length +
          _magic.length +
          _saltLength +
          _nonceLength +
          _tagLength >
      _fileLimit) {
    throw const WebDavException(WebDavFailure.tooLarge);
  }
  final salt = SecretKeyData.random(length: _saltLength).bytes;
  final cipher = AesGcm.with256bits();
  final box = await cipher.encrypt(
    plaintext,
    secretKey: await _deriveKey(passphrase, salt),
    aad: [..._magic, ...utf8.encode(resource)],
  );
  final file = BytesBuilder(copy: false)
    ..add(_magic)
    ..add(salt)
    ..add(box.nonce)
    ..add(box.cipherText)
    ..add(box.mac.bytes);
  return file.takeBytes();
});

Future<Object?> _decryptEnvelope(
  Uint8List file,
  String passphrase,
  String resource,
) => Isolate.run(() async {
  final saltAt = _magic.length;
  final nonceAt = saltAt + _saltLength;
  final dataAt = nonceAt + _nonceLength;
  final tagAt = file.length - _tagLength;
  if (tagAt < dataAt ||
      _magic.indexed.any((byte) => file[byte.$1] != byte.$2)) {
    throw const WebDavException(WebDavFailure.invalid);
  }
  try {
    final box = SecretBox(
      Uint8List.sublistView(file, dataAt, tagAt),
      nonce: Uint8List.sublistView(file, nonceAt, dataAt),
      mac: Mac(Uint8List.sublistView(file, tagAt)),
    );
    final plaintext = await AesGcm.with256bits().decrypt(
      box,
      secretKey: await _deriveKey(
        passphrase,
        Uint8List.sublistView(file, saltAt, nonceAt),
      ),
      aad: [..._magic, ...utf8.encode(resource)],
    );
    return utf8.decoder.fuse(json.decoder).convert(plaintext);
  } on SecretBoxAuthenticationError {
    throw const WebDavException(WebDavFailure.invalid);
  } on FormatException {
    throw const WebDavException(WebDavFailure.invalid);
  }
});

Object _encodeProgress(_Progress progress) => {
  'version': 1,
  'novels': [
    for (final MapEntry(key: (source, slug), value: chapters)
        in progress.entries)
      [
        source,
        slug,
        [
          for (final MapEntry(key: url, value: value) in chapters.entries)
            [url, value.fraction, value.pointer],
        ],
      ],
  ],
};

_Progress _decodeProgress(Object? data) {
  if (data is! Map || data['version'] != 1 || data['novels'] is! List) {
    throw const WebDavException(WebDavFailure.invalid);
  }
  final progress =
      <(String, String), Map<String, ({double fraction, bool pointer})>>{};
  for (final entry in data['novels'] as List) {
    if (entry case [String source, String slug, List chapters]) {
      final key = (source, slug);
      final rows = progress.putIfAbsent(key, () => {});
      for (final chapter in chapters) {
        if (chapter case [
          String url,
          num fraction,
          bool pointer,
        ] when fraction >= 0 && fraction <= 1 && !rows.containsKey(url)) {
          rows[url] = (fraction: fraction.toDouble(), pointer: pointer);
        } else {
          throw const WebDavException(WebDavFailure.invalid);
        }
      }
    } else {
      throw const WebDavException(WebDavFailure.invalid);
    }
  }
  return progress;
}

/// Returns [remote] itself if the local device contributes no new progress.
_Progress _mergeProgress(_Progress remote, _Progress local) {
  _Progress? updated;
  for (final MapEntry(key: novel, value: chapters) in local.entries) {
    final prior = remote[novel];
    Map<String, ({double fraction, bool pointer})>? merged;
    for (final MapEntry(key: url, value: entry) in chapters.entries) {
      final was = prior?[url];
      final next = (
        fraction: was != null && was.fraction > entry.fraction
            ? was.fraction
            : entry.fraction,
        pointer: was?.pointer == true || entry.pointer,
      );
      if (next != was) (merged ??= {...?prior})[url] = next;
    }
    if (merged != null) (updated ??= {...remote})[novel] = merged;
  }
  return updated ?? remote;
}
