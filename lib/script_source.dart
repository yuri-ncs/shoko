import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'browser_client.dart';
import 'db.dart';
import 'models.dart';
import 'source.dart';
import 'source_repo.dart';

/// O script falhou; [blocked] = o site pediu verificação de navegador.
class ScriptError implements Exception {
  final String message;
  final bool blocked;

  /// O script não registrou a operação pedida (as listas são opcionais).
  final bool missing;
  const ScriptError(this.message, {this.blocked = false, this.missing = false});
  @override
  String toString() => 'ScriptError: $message';
}

/// Quem roda de fato uma operação do script. No app é o [WebScriptRunner];
/// nos testes, um de mentira.
abstract class ScriptRunner {
  /// [op] é `search`, `novel`, `chapters`, `chapter` ou `cover` (esta última
  /// é do app, não do script: devolve a imagem em base64). Falha com
  /// [ScriptError].
  Future<Object?> call(String op, List<Object?> args);

  /// Chamado quando uma operação estoura o prazo: a página parou de
  /// responder de vez (script preso num laço)? Isso segura o navegador
  /// interno inteiro, não só esta fonte.
  Future<bool> stuck() async => false;
}

/// Uma fonte instalada pelo dono. O script só recebe o termo buscado, a chave
/// da obra e URLs; tudo o que ele devolve passa pela validação antes de ser
/// usado, e é tratado como texto.
class ScriptSource implements Source, ListingSource {
  final SourceRow row;
  final ScriptRunner runner;
  final Duration timeout;

  /// Avisado uma vez, quando a fonte trava o navegador interno.
  final Future<void> Function()? onStuck;
  ScriptSource(
    this.row,
    this.runner, {
    this.timeout = const Duration(seconds: 60),
    this.onStuck,
  });

  bool _dead = false;
  FetchException get _deadError => FetchException(
    '$name travou o navegador interno e foi desligada. Feche e abra o app.',
  );

  @override
  String get id => row.id;
  @override
  String get name => row.name;
  @override
  String get lang => row.lang;

  /// A página em que o script roda; é onde se resolve a verificação do site.
  String get origin => row.origins.first;

  bool _mine(String url) {
    final u = Uri.tryParse(url);
    return u != null && u.scheme == 'https' && row.origins.contains(u.origin);
  }

  Future<T> _run<T>(
    String op,
    List<Object?> args,
    T Function(Object? raw) check,
  ) async {
    if (_dead) throw _deadError;
    try {
      return check(await runner.call(op, args).timeout(timeout));
    } on ScriptError catch (e) {
      throw FetchException('$name: ${e.message}', blocked: e.blocked);
    } on TimeoutException {
      // Demora comum (rede, promessa que não resolve) só perde esta chamada.
      // Script preso num laço não devolve o navegador: a fonte sai de cena.
      if (await runner.stuck()) {
        _dead = true;
        await onStuck?.call();
        throw _deadError;
      }
      throw FetchException('$name: a fonte não respondeu a tempo');
    } on http.ClientException catch (e) {
      throw FetchException('$name: ${e.message}');
    } on SourceResultException catch (e) {
      throw ParseException('$name: ${e.message}');
    }
  }

  @override
  Future<List<SearchResult>> search(String query) =>
      _run('search', [query], (raw) => checkSearch(raw, id, row.origins));

  @override
  Future<List<SearchResult>?> list(String kind) async {
    if (_dead || !sourceLists.containsKey(kind)) return null;
    try {
      return checkSearch(
        await runner.call(kind, const []).timeout(timeout),
        id,
        row.origins,
      );
    } on ScriptError catch (e) {
      if (e.missing) return null;
      throw FetchException('$name: ${e.message}', blocked: e.blocked);
    } on TimeoutException {
      throw FetchException('$name: a fonte não respondeu a tempo');
    } on http.ClientException catch (e) {
      throw FetchException('$name: ${e.message}');
    } on SourceResultException catch (e) {
      throw ParseException('$name: ${e.message}');
    }
  }

  @override
  Future<NovelInfo> novel(String key) =>
      _run('novel', [key], (raw) => checkNovelInfo(raw, key, row.origins));

  @override
  Future<List<ChapterRef>> chapters(String key, {String? afterUrl}) => _run(
    'chapters',
    [key, afterUrl],
    (raw) => checkChapters(raw, row.origins),
  );

  @override
  Future<ChapterContent> chapter(String url) async {
    if (!_mine(url)) {
      throw ParseException('$name: capítulo fora dos sites da fonte');
    }
    return _run('chapter', [url], checkChapter);
  }

  @override
  Future<Uint8List?> cover(String url) async {
    if (_dead || !_mine(url)) return null;
    try {
      final raw = await runner.call('cover', [url]).timeout(timeout);
      return raw is String ? base64Decode(raw) : null;
    } on Exception {
      return null; // obra sem capa guardada; não é motivo para falhar
    }
  }
}

/// Preparo da página: guarda as operações que o script registrar e anota
/// quando uma requisição dele bate na verificação do Cloudflare.
const _prelude = '''
(() => {
  const st = window.__shoko = {ops: null, blocked: false};
  const realFetch = window.fetch.bind(window);
  window.fetch = async (...a) => {
    const r = await realFetch(...a);
    if ((r.status === 403 || r.status === 503) && r.headers.get('cf-mitigated')) st.blocked = true;
    return r;
  };
  window.registerSource = (ops) => { st.ops = ops; };
})();
''';

const _maxCoverBytes = 5 * 1024 * 1024;

/// Roda o script num WebView invisível aberto no site da própria fonte (a
/// primeira origem declarada), que só navega dentro das origens dela.
class WebScriptRunner extends ScriptRunner {
  final HiddenPage _page;
  WebScriptRunner(List<String> origins, String script, String userAgent)
    : _page = HiddenPage(
        Uri.parse('${origins.first}/robots.txt'),
        userAgent,
        origins: origins,
        setup: '$_prelude\n$script',
      );

  @override
  Future<bool> stuck() async {
    try {
      await _page.eval(
        (id) => 'Shoko.postMessage(JSON.stringify({id: $id}))',
        timeout: const Duration(seconds: 3),
      );
      return false;
    } on Object {
      return true;
    }
  }

  @override
  Future<Object?> call(String op, List<Object?> args) async {
    if (op == 'cover') {
      final r = await _page.eval((id) => fetchJs(id, args.first as String));
      final body = r['body'];
      if (r['status'] != 200 || body is! String) {
        throw ScriptError('capa: ${r['error'] ?? 'HTTP ${r['status']}'}');
      }
      // base64 ocupa 4/3 do tamanho da imagem.
      if (body.length > _maxCoverBytes * 4 ~/ 3) {
        throw const ScriptError('capa grande demais');
      }
      return body;
    }
    // ponytail: o sinal de bloqueio é um só por página; duas chamadas ao
    // mesmo tempo podem trocar o aviso entre si. Vira por-chamada se as
    // fontes passarem a rodar operações em paralelo.
    final r = await _page.eval(
      (id) =>
          '''
(async () => {
  const st = window.__shoko;
  const send = (m) => Shoko.postMessage(JSON.stringify({id: $id, ...m}));
  try {
    if (!st || !st.ops) throw new Error('o script não registrou a fonte');
    if (typeof st.ops[${jsonEncode(op)}] !== 'function') {
      return send({ok: false, missing: true, error: 'a fonte não tem a operação ' + ${jsonEncode(op)}});
    }
    st.blocked = false;
    const data = await st.ops[${jsonEncode(op)}](...${jsonEncode(args)});
    send({ok: true, data: data === undefined ? null : data});
  } catch (e) {
    // Bloqueio: o app viu um desafio do Cloudflare, ou o script avisou com
    // um erro marcado `blocked = true` (verificação própria do site).
    send({ok: false, error: String(e), blocked: !!((st && st.blocked) || (e && e.blocked))});
  }
})();''',
    );
    if (r['ok'] == true) return r['data'];
    throw ScriptError(
      '${r['error']}',
      blocked: r['blocked'] == true,
      missing: r['missing'] == true,
    );
  }
}
