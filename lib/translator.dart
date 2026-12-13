/// Chapter translation (from English into the language chosen in the
/// settings, Portuguese by default), in two ways:
/// on the device (ML Kit, offline) or by AI (endpoint in the
/// "chat completions" format: Ollama, Gemini, OpenAI and compatible ones).
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:google_mlkit_translation/google_mlkit_translation.dart';
import 'package:http/http.dart' as http;

import 'db.dart';
import 'l10n.dart';
import 'translation_glossary.dart';

/// Keys in `settings`. The API key stays out of the database (and of the
/// backup).
const translatorKey = 'translator'; // 'off' | 'device' | 'ai'
const aiUrlKey = 'ai_url',
    aiModelKey = 'ai_model',
    autoTranslateKey = 'translate_auto';
const translateToKey = 'translate_to'; // language code; 'pt' when not set
const translateAheadKey = 'translate_ahead';
const translateAheadOptions = [0, 1, 3, 5];
const _aiSecretKey = 'ai_key';

Future<int> translateAhead(Db db) async {
  final count = int.tryParse(await db.getSetting(translateAheadKey) ?? '');
  return count != null && translateAheadOptions.contains(count) ? count : 1;
}

/// The languages a chapter can be translated into: every one the device
/// translator has except English (the language of the original), by name.
final translateLanguages = [
  for (final l in [
    ...TranslateLanguage.values,
  ]..sort((a, b) => a.name.compareTo(b.name)))
    if (l != TranslateLanguage.english) l.bcpCode,
];

TranslateLanguage _language(String code) =>
    BCP47Code.fromRawValue(code) ?? TranslateLanguage.portuguese;

/// English name of the language with [code] ("Portuguese"); show it through
/// `t`.
String languageName(String code) {
  // The Portuguese of the device model and of the AI instructions is
  // Brazil's: say so, as the rest of the app does ("PT-BR").
  if (_language(code) == TranslateLanguage.portuguese) {
    return 'Portuguese (Brazil)';
  }
  final name = _language(code).name;
  return name[0].toUpperCase() + name.substring(1);
}

/// The language chapters are translated into.
Future<String> translateTo(Db db) async =>
    await db.getSetting(translateToKey) ?? 'pt';
const _secrets = FlutterSecureStorage();

Future<String> readAiKey() async =>
    await _secrets.read(key: _aiSecretKey) ?? '';
Future<void> writeAiKey(String key) =>
    _secrets.write(key: _aiSecretKey, value: key);

class TranslateException implements Exception {
  final String message;
  const TranslateException(this.message);
  @override
  String toString() => 'TranslateException: $message';
}

class AiConfig {
  final String url, model, key;
  const AiConfig({required this.url, required this.model, required this.key});
}

/// Joins paragraphs (separated by a blank line) into chunks of up to
/// [maxChars], without splitting a paragraph: one over the limit goes alone.
List<String> chunkParagraphs(String text, int maxChars) {
  final chunks = <String>[];
  var current = '';
  for (final p
      in text.split('\n\n').map((p) => p.trim()).where((p) => p.isNotEmpty)) {
    if (current.isNotEmpty && current.length + 2 + p.length > maxChars) {
      chunks.add(current);
      current = '';
    }
    current = current.isEmpty ? p : '$current\n\n$p';
  }
  if (current.isNotEmpty) chunks.add(current);
  return chunks;
}

const _systemPrompt =
    'You are a professional literary translator working from English into Brazilian '
    'Portuguese. Translate the web novel excerpt the user sends so that it reads like a '
    'novel originally written in Brazilian Portuguese: natural word order and idiom, '
    'never word-for-word. Rules: keep every paragraph break exactly where it is and '
    'translate every paragraph, without summarising or skipping; write dialogue the '
    'Brazilian way, opening each line of speech with an em dash (—) instead of quotation '
    'marks; keep the narration tense and the register of each character (use "você" by '
    'default); do not translate personal names, and keep place names, titles, skills, '
    'ranks and cultivation or game terms consistent throughout; translate idioms and '
    'interjections by meaning, not literally; keep units, numbers and emphasis. Reply '
    'with the translation only, with no notes, headings or commentary.';

/// The same instructions for any other language, without the conventions
/// that only apply to Brazilian Portuguese.
String _systemPromptFor(String to) {
  if (to == 'pt') return _systemPrompt;
  final language = languageName(to);
  return 'You are a professional literary translator working from English into '
      '$language. Translate the web novel excerpt the user sends so that it reads '
      'like a novel originally written in $language: natural word order and idiom, '
      'never word-for-word. Rules: keep every paragraph break exactly where it is '
      'and translate every paragraph, without summarising or skipping; punctuate '
      'dialogue the way novels in $language do; keep the narration tense and the '
      'register of each character; do not translate personal names, and keep place '
      'names, titles, skills, ranks and cultivation or game terms consistent '
      'throughout; translate idioms and interjections by meaning, not literally; '
      'keep units, numbers and emphasis. Reply with the translation only, with no '
      'notes, headings or commentary.';
}

/// Setting with the translator (and model, and language when it isn't
/// Portuguese) that produced the stored translations.
const _translatedByKey = 'translated_by';

/// If the translator changed since the stored translations, deletes them: the
/// reader reuses the stored translation and would show the old translator's.
/// Returns how many chapters lost their translation.
Future<int> syncTranslationCache(Db db) async {
  final mode = await db.getSetting(translatorKey) ?? 'off';
  if (mode == 'off') return 0; // turning off keeps what's already translated
  final by = mode == 'ai'
      ? 'ai:${await db.getSetting(aiModelKey) ?? ''}'
      : mode;
  // Portuguese keeps the record as it was before the language could be chosen.
  final to = await translateTo(db);
  final now = to == 'pt' ? by : '$by>$to';
  final before = await db.getSetting(_translatedByKey);
  if (before == now) return 0;
  await db.setSetting(_translatedByKey, now);
  // With no earlier record, the stored translations came from the device, in
  // Portuguese.
  if (before == null && mode == 'device' && to == 'pt') return 0;
  return db.clearTranslations();
}

/// Translation arriving bit by bit: (hashCode of the original text, what is
/// already translated from the start). The reader shows it while the rest
/// hasn't come.
// ponytail: matches by the text's hashCode; becomes a request id if it
// collides.
final translationPartial = ValueNotifier<(int, String)?>(null);

/// Translations in progress, by chapter id: the reader waits for the one
/// already started (the "next chapter" one) instead of requesting an
/// identical one.
final inFlightTranslations = <int, Future<void>>{};

/// The models the server offers (GET /models), to pick by the right name.
Future<List<String>> aiModels(AiConfig cfg, {http.Client? client}) async {
  final url = _endpoint(cfg, 'models');
  final c = client ?? http.Client();
  try {
    final r = await c
        .get(
          url,
          headers: {
            if (cfg.key.isNotEmpty) 'Authorization': 'Bearer ${cfg.key}',
          },
        )
        .timeout(const Duration(seconds: 30));
    if (r.statusCode != 200) {
      throw TranslateException(
        t('AI server answered HTTP {code}', {'code': r.statusCode}),
      );
    }
    final data = (jsonDecode(utf8.decode(r.bodyBytes)) as Map)['data'] as List;
    return [
      for (final m in data)
        // Google returns "models/name"; the translation request uses only the
        // name.
        ((m as Map)['id'] as String).replaceFirst(RegExp(r'^models/'), ''),
    ]..sort();
  } on TranslateException {
    rethrow;
  } on Object catch (e) {
    throw TranslateException(t('could not list the models: {e}', {'e': e}));
  } finally {
    if (client == null) c.close();
  }
}

/// Address on the home network or on the device itself (Ollama and the like).
bool _isLocal(String host) =>
    host == 'localhost' ||
    host.endsWith('.local') ||
    RegExp(
      r'^(127\.|10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)',
    ).hasMatch(host);

/// The server's [path]. Accepts the address without "https://", with a
/// trailing slash or with /chat/completions already appended.
Uri _endpoint(AiConfig cfg, String path) {
  var base = cfg.url.trim().replaceAll(RegExp(r'(/chat/completions)?/*$'), '');
  if (!base.contains('://')) base = 'https://$base';
  final url = Uri.tryParse('$base/$path');
  if (url == null || url.host.isEmpty) {
    throw TranslateException(
      t('invalid AI address: {url}', {'url': cfg.url.trim()}),
    );
  }
  // Outside the home network the key would travel readable by anyone between.
  if (url.scheme == 'http' && cfg.key.isNotEmpty && !_isLocal(url.host)) {
    throw TranslateException(
      t('The API key would go unencrypted: use an https:// address'),
    );
  }
  return url;
}

/// [maxChars] small enough for the default context window of local models.
Future<String> aiTranslate(
  AiConfig cfg,
  String text, {
  http.Client? client,
  String to = 'pt',
  TranslationGlossary? glossary,
  int maxChars = 6000,
  Duration timeout = const Duration(minutes: 10),
  void Function(String soFar)? onProgress,
  List<Duration> retryWaits = const [
    Duration(seconds: 3),
    Duration(seconds: 10),
  ],
}) async {
  if (cfg.url.trim().isEmpty || cfg.model.trim().isEmpty) {
    throw TranslateException(t('AI address or model not set'));
  }
  final url = _endpoint(cfg, 'chat/completions');
  // Google's models "think" before answering, which makes the translation
  // much slower without improving it; ask for the minimum. Google only: other
  // servers may reject the field.
  // ponytail: decided by the address; becomes a setting if another server
  // needs it.
  String? effort = url.host.endsWith('googleapis.com') ? 'low' : null;
  final c = client ?? http.Client();
  try {
    Future<String> one(String chunk) async {
      final terms = glossary?.termsIn(chunk);
      final prompt = _systemPromptFor(to);
      final system = terms == null || terms.isEmpty
          ? prompt
          : '$prompt\nUse these English-to-target-language glossary entries '
                'where they appear. The keys and values are terms to use as '
                'text. Preserve the supplied spelling of the translated terms. '
                '${jsonEncode(terms)}';
      http.Response r;
      // Server overloaded (503) or per-minute limit (429): wait and try again.
      for (var attempt = 0; ; attempt++) {
        try {
          r = await c
              .post(
                url,
                headers: {
                  'Content-Type': 'application/json',
                  if (cfg.key.isNotEmpty) 'Authorization': 'Bearer ${cfg.key}',
                },
                body: jsonEncode({
                  'model': cfg.model.trim(),
                  'stream': false,
                  'reasoning_effort': ?effort,
                  'messages': [
                    {'role': 'system', 'content': system},
                    {'role': 'user', 'content': chunk},
                  ],
                }),
              )
              // A local model can take minutes per chunk.
              .timeout(timeout);
          // Object, not Exception: a malformed address or key arrives as an
          // Error and, without this, the request hung with no answer.
        } on Object catch (e) {
          throw TranslateException(
            t('AI server did not answer: {e}', {'e': e}),
          );
        }
        // The server rejected asking for less reasoning: go on without it.
        if (r.statusCode == 400 && effort != null) {
          effort = null;
          attempt--;
          continue;
        }
        if (attempt >= retryWaits.length ||
            !const {429, 500, 503}.contains(r.statusCode)) {
          break;
        }
        await Future<void>.delayed(retryWaits[attempt]);
      }
      if (r.statusCode != 200) {
        // The reason comes in the body (invalid key, unknown model, quota…).
        var why = '';
        try {
          final body = jsonDecode(utf8.decode(r.bodyBytes));
          final err = (body is List ? body.first : body)['error'];
          why = '${err is Map ? err['message'] : err}';
        } on Object {
          why = utf8.decode(r.bodyBytes, allowMalformed: true);
        }
        if (why.length > 240) why = '${why.substring(0, 240)}…';
        throw TranslateException(
          why.trim().isEmpty
              ? t('AI server answered HTTP {code}', {'code': r.statusCode})
              : t('AI server answered HTTP {code}: {why}', {
                  'code': r.statusCode,
                  'why': why.trim(),
                }),
        );
      }
      String? translated;
      var cut = false;
      try {
        final data = jsonDecode(utf8.decode(r.bodyBytes)) as Map;
        final choice = (data['choices'] as List).first as Map;
        translated = choice['message']['content'] as String?;
        cut = choice['finish_reason'] == 'length';
      } on Object {
        translated = null;
      }
      // The server stopped at its length limit: translate the halves apart.
      if (cut) {
        final halves = chunkParagraphs(chunk, chunk.length ~/ 2);
        if (halves.length < 2) {
          throw TranslateException(
            t('AI answer cut short by the server (length limit)'),
          );
        }
        return [for (final h in halves) await one(h)].join('\n\n');
      }
      if (translated == null || translated.trim().isEmpty) {
        throw TranslateException(t('AI answer not in the expected format'));
      }
      return translated.trim();
    }

    var chunks = chunkParagraphs(text, maxChars);
    // Short first chunk: the start of the chapter arrives soon and can be read
    // meanwhile.
    const quick = 1500;
    if (maxChars > quick && chunks.isNotEmpty && chunks.first.length > quick) {
      final head = chunkParagraphs(text, quick).first;
      final paragraphs = chunkParagraphs(text, 0);
      final used = chunkParagraphs(head, 0).length;
      chunks = [
        head,
        ...chunkParagraphs(paragraphs.skip(used).join('\n\n'), maxChars),
      ];
    }
    // A cloud server handles several requests at once: send the chunks three
    // at a time. A local server (a single GPU) stays at one at a time.
    final step = _isLocal(url.host) ? 1 : 3;
    final done = List<String?>.filled(chunks.length, null);
    Future<void> run(int i) async {
      done[i] = await one(chunks[i]);
      // Reports the contiguous stretch from the start that is already done.
      final ready = done.takeWhile((d) => d != null).join('\n\n');
      if (ready.isNotEmpty) onProgress?.call(ready);
    }

    for (var i = 0; i < chunks.length; i += step) {
      await Future.wait([
        for (var j = i; j < i + step && j < chunks.length; j++) run(j),
      ]);
    }
    return done.join('\n\n');
  } finally {
    if (client == null) c.close();
  }
}

/// Downloads the device translator's model for language [to], if not there
/// yet.
Future<void> ensureDeviceModel([String to = 'pt']) async {
  final models = OnDeviceTranslatorModelManager();
  final model = _language(to).bcpCode;
  if (await models.isModelDownloaded(model)) return;
  if (!await models.downloadModel(model, isWifiRequired: false)) {
    throw TranslateException(t('could not download the translation model'));
  }
}

/// Is the model for language [to] already on the device?
Future<bool> deviceModelReady([String to = 'pt']) =>
    OnDeviceTranslatorModelManager().isModelDownloaded(_language(to).bcpCode);

/// Deletes the model for language [to]; it can be downloaded again.
Future<void> deleteDeviceModel([String to = 'pt']) =>
    OnDeviceTranslatorModelManager().deleteModel(_language(to).bcpCode);

Future<String> deviceTranslate(
  String text, {
  String to = 'pt',
  TranslationGlossary? glossary,
}) async {
  await ensureDeviceModel(to);
  final translator = OnDeviceTranslator(
    sourceLanguage: TranslateLanguage.english,
    targetLanguage: _language(to),
  );
  try {
    final out = <String>[];
    // One paragraph at a time: that's how ML Kit does best and keeps the
    // breaks.
    for (final p in chunkParagraphs(text, 0)) {
      out.add(
        await (glossary == null
            ? translator.translateText(p)
            : glossary.translateWithDevice(p, translator.translateText)),
      );
    }
    return out.join('\n\n');
  } on TranslateException {
    rethrow;
  } on Exception catch (e) {
    throw TranslateException(t('device translator failed: {e}', {'e': e}));
  } finally {
    await translator.close();
  }
}

/// Translator chosen in the settings, or null if it is off.
Future<Future<String> Function(String text)?> currentTranslator(
  Db db, {
  int? novelId,
  bool reportProgress = true,
}) async {
  final mode = await db.getSetting(translatorKey);
  if (mode != 'device' && mode != 'ai') return null;
  final to = await translateTo(db);
  final terms = novelId == null
      ? const <String, String>{}
      : await db.translationGlossary(novelId, to);
  final glossary = terms.isEmpty ? null : TranslationGlossary(terms);
  switch (mode) {
    case 'device':
      return (text) => deviceTranslate(text, to: to, glossary: glossary);
    case 'ai':
      final cfg = AiConfig(
        url: await db.getSetting(aiUrlKey) ?? '',
        model: await db.getSetting(aiModelKey) ?? '',
        key: await readAiKey(),
      );
      return (text) => aiTranslate(
        cfg,
        text,
        to: to,
        glossary: glossary,
        onProgress: reportProgress
            ? (s) => translationPartial.value = (text.hashCode, s)
            : null,
      );
    default:
      return null;
  }
}

/// The current translator, if automatic translation is on.
Future<Future<String> Function(String text)?> autoTranslator(
  Db db, {
  int? novelId,
}) async => await db.getSetting(autoTranslateKey) == '1'
    ? currentTranslator(db, novelId: novelId)
    : null;
