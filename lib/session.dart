import 'db.dart';

const _customUaKey = 'user_agent_custom';

/// User-Agent chosen by the owner; empty = use the device browser's.
Future<String> customUserAgent(Db db) async =>
    await db.getSetting(_customUaKey) ?? '';

Future<void> setCustomUserAgent(Db db, String ua) =>
    db.setSetting(_customUaKey, ua);
