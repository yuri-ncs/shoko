/// Tradução de capítulos (inglês -> português), por dois caminhos:
/// no aparelho (ML Kit, offline) ou por IA (endpoint no formato
/// "chat completions": Ollama, Gemini, OpenAI e compatíveis).
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:google_mlkit_translation/google_mlkit_translation.dart';
import 'package:http/http.dart' as http;

import 'db.dart';

/// Chaves em `settings`. A chave da API fica fora do banco (e do backup).
const translatorKey = 'translator'; // 'off' | 'device' | 'ai'
const aiUrlKey = 'ai_url',
    aiModelKey = 'ai_model',
    autoTranslateKey = 'translate_auto';
const _aiSecretKey = 'ai_key';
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

/// Junta parágrafos (separados por linha em branco) em pedaços de até
/// [maxChars], sem cortar parágrafo: um maior que o limite vai sozinho.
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

/// Ajuste com o tradutor (e modelo) que produziu as traduções guardadas.
const _translatedByKey = 'translated_by';

/// Se o tradutor mudou desde as traduções guardadas, apaga-as: o leitor
/// reaproveita a tradução guardada e mostraria a do tradutor antigo.
/// Devolve quantos capítulos perderam a tradução.
Future<int> syncTranslationCache(Db db) async {
  final mode = await db.getSetting(translatorKey) ?? 'off';
  if (mode == 'off') return 0; // desligar não joga fora o que já foi traduzido
  final now = mode == 'ai'
      ? 'ai:${await db.getSetting(aiModelKey) ?? ''}'
      : mode;
  final before = await db.getSetting(_translatedByKey);
  if (before == now) return 0;
  await db.setSetting(_translatedByKey, now);
  // Sem registro anterior, as traduções guardadas vieram do aparelho.
  if (before == null && mode == 'device') return 0;
  return db.clearTranslations();
}

/// Tradução chegando aos poucos: (hashCode do texto original, o que já está
/// traduzido desde o começo). O leitor mostra enquanto o resto não vem.
// ponytail: casa pelo hashCode do texto; vira um id de pedido se colidir.
final translationPartial = ValueNotifier<(int, String)?>(null);

/// Traduções em andamento, por id do capítulo: o leitor espera a que já
/// começou (a do "próximo capítulo") em vez de pedir outra igual.
final inFlightTranslations = <int, Future<void>>{};

/// Os modelos que o servidor oferece (GET /models), para escolher pelo nome certo.
Future<List<String>> aiModels(AiConfig cfg, {http.Client? client}) async {
  var base = cfg.url.trim().replaceAll(RegExp(r'(/chat/completions)?/*$'), '');
  if (!base.contains('://')) base = 'https://$base';
  final url = Uri.tryParse('$base/models');
  if (url == null || url.host.isEmpty) {
    throw TranslateException('endereço da IA inválido: ${cfg.url.trim()}');
  }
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
      throw TranslateException('servidor de IA respondeu HTTP ${r.statusCode}');
    }
    final data = (jsonDecode(utf8.decode(r.bodyBytes)) as Map)['data'] as List;
    return [
      for (final m in data)
        // O Google devolve "models/nome"; o pedido de tradução usa só o nome.
        ((m as Map)['id'] as String).replaceFirst(RegExp(r'^models/'), ''),
    ]..sort();
  } on TranslateException {
    rethrow;
  } on Object catch (e) {
    throw TranslateException('não deu para listar os modelos: $e');
  } finally {
    if (client == null) c.close();
  }
}

/// Endereço da rede de casa ou do próprio aparelho (Ollama e afins).
bool _isLocal(String host) =>
    host == 'localhost' ||
    host.endsWith('.local') ||
    RegExp(
      r'^(127\.|10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)',
    ).hasMatch(host);

/// [maxChars] pequeno o bastante para a janela de contexto padrão de modelos locais.
Future<String> aiTranslate(
  AiConfig cfg,
  String text, {
  http.Client? client,
  int maxChars = 6000,
  Duration timeout = const Duration(minutes: 10),
  void Function(String soFar)? onProgress,
  List<Duration> retryWaits = const [
    Duration(seconds: 3),
    Duration(seconds: 10),
  ],
}) async {
  if (cfg.url.trim().isEmpty || cfg.model.trim().isEmpty) {
    throw const TranslateException('endereço ou modelo da IA não configurado');
  }
  // Aceita o endereço sem "https://", com barra no fim ou já com
  // /chat/completions colado.
  var base = cfg.url.trim().replaceAll(RegExp(r'(/chat/completions)?/*$'), '');
  if (!base.contains('://')) base = 'https://$base';
  final url = Uri.tryParse('$base/chat/completions');
  if (url == null || url.host.isEmpty) {
    throw TranslateException('endereço da IA inválido: ${cfg.url.trim()}');
  }
  // Os modelos do Google "pensam" antes de responder, o que deixa a tradução
  // bem mais lenta sem melhorá-la; pede o mínimo. Só para o Google: outros
  // servidores podem recusar o campo.
  // ponytail: decide pelo endereço; vira ajuste se outro servidor precisar.
  String? effort = url.host.endsWith('googleapis.com') ? 'low' : null;
  final c = client ?? http.Client();
  try {
    Future<String> one(String chunk) async {
      http.Response r;
      // Servidor lotado (503) ou limite por minuto (429): espera e tenta de novo.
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
                    {'role': 'system', 'content': _systemPrompt},
                    {'role': 'user', 'content': chunk},
                  ],
                }),
              )
              // Modelo local pode levar minutos por pedaço.
              .timeout(timeout);
          // Object, não Exception: endereço ou chave malformados chegam como
          // Error e, sem isto, o pedido ficava pendurado sem resposta.
        } on Object catch (e) {
          throw TranslateException('servidor de IA não respondeu: $e');
        }
        // O servidor não aceitou pedir menos raciocínio: segue sem o pedido.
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
        // O motivo vem no corpo (chave inválida, modelo inexistente, cota…).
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
          'servidor de IA respondeu HTTP ${r.statusCode}${why.trim().isEmpty ? '' : ': ${why.trim()}'}',
        );
      }
      String? translated;
      try {
        final data = jsonDecode(utf8.decode(r.bodyBytes)) as Map;
        translated =
            ((data['choices'] as List).first as Map)['message']['content']
                as String?;
      } on Object {
        translated = null;
      }
      if (translated == null || translated.trim().isEmpty) {
        throw const TranslateException(
          'resposta da IA fora do formato esperado',
        );
      }
      return translated.trim();
    }

    var chunks = chunkParagraphs(text, maxChars);
    // Primeiro pedaço curto: o começo do capítulo chega logo e dá para ir lendo.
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
    // Servidor na nuvem atende vários pedidos ao mesmo tempo: manda os pedaços
    // de três em três. Servidor local (uma placa só) continua um por vez.
    final step = _isLocal(url.host) ? 1 : 3;
    final done = List<String?>.filled(chunks.length, null);
    Future<void> run(int i) async {
      done[i] = await one(chunks[i]);
      // Avisa com o trecho contínuo desde o início que já está pronto.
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

final _ptModel = TranslateLanguage.portuguese.bcpCode;

/// Baixa o modelo de português do tradutor do aparelho, se ainda não houver.
Future<void> ensureDeviceModel() async {
  final models = OnDeviceTranslatorModelManager();
  if (await models.isModelDownloaded(_ptModel)) return;
  if (!await models.downloadModel(_ptModel, isWifiRequired: false)) {
    throw const TranslateException('não deu para baixar o modelo de tradução');
  }
}

/// O modelo de português já está no aparelho?
Future<bool> deviceModelReady() =>
    OnDeviceTranslatorModelManager().isModelDownloaded(_ptModel);

/// Apaga o modelo de português; dá para baixar de novo.
Future<void> deleteDeviceModel() =>
    OnDeviceTranslatorModelManager().deleteModel(_ptModel);

Future<String> deviceTranslate(String text) async {
  await ensureDeviceModel();
  final translator = OnDeviceTranslator(
    sourceLanguage: TranslateLanguage.english,
    targetLanguage: TranslateLanguage.portuguese,
  );
  try {
    final out = <String>[];
    // Um parágrafo por vez: é como o ML Kit rende melhor e preserva as quebras.
    for (final p in chunkParagraphs(text, 0)) {
      out.add(await translator.translateText(p));
    }
    return out.join('\n\n');
  } on TranslateException {
    rethrow;
  } on Exception catch (e) {
    throw TranslateException('tradutor do aparelho falhou: $e');
  } finally {
    await translator.close();
  }
}

/// Tradutor escolhido nas configurações, ou null se estiver desligado.
Future<Future<String> Function(String text)?> currentTranslator(Db db) async {
  switch (await db.getSetting(translatorKey)) {
    case 'device':
      return deviceTranslate;
    case 'ai':
      final cfg = AiConfig(
        url: await db.getSetting(aiUrlKey) ?? '',
        model: await db.getSetting(aiModelKey) ?? '',
        key: await readAiKey(),
      );
      return (text) => aiTranslate(
        cfg,
        text,
        onProgress: (s) => translationPartial.value = (text.hashCode, s),
      );
    default:
      return null;
  }
}

/// O tradutor atual, se a tradução automática estiver ligada.
Future<Future<String> Function(String text)?> autoTranslator(Db db) async =>
    await db.getSetting(autoTranslateKey) == '1' ? currentTranslator(db) : null;
