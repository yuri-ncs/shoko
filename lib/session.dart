import 'db.dart';

const _customUaKey = 'user_agent_custom';

/// User-Agent escolhido pelo dono; vazio = usar o do navegador do aparelho.
Future<String> customUserAgent(Db db) async =>
    await db.getSetting(_customUaKey) ?? '';

Future<void> setCustomUserAgent(Db db, String ua) =>
    db.setSetting(_customUaKey, ua);
