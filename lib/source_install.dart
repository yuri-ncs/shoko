import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'db.dart';
import 'source_repo.dart';

const _maxBytes = 1024 * 1024; // repositório e script são texto pequeno

/// Baixa um texto por HTTPS, com prazo e tamanho máximo.
Future<String> _get(Uri url, http.Client? client, String what) async {
  if (url.scheme != 'https') {
    throw RepoException('$what precisa vir por HTTPS');
  }
  final own = client == null ? http.Client() : null;
  try {
    final r = await (client ?? own!)
        .get(url)
        .timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) {
      throw RepoException('$what respondeu HTTP ${r.statusCode}');
    }
    if (r.bodyBytes.length > _maxBytes) {
      throw RepoException('$what é grande demais');
    }
    return utf8.decode(r.bodyBytes, allowMalformed: true);
  } on RepoException {
    rethrow;
  } on Exception {
    throw RepoException('não deu para baixar $what');
  } finally {
    own?.close();
  }
}

/// "Endereço" das fontes instaladas de arquivos do aparelho.
final fileRepo = Uri.parse('arquivo');

/// Lê um `.json` de repositório escolhido no aparelho. Os scripts são
/// procurados pelo nome entre os arquivos escolhidos junto.
Repo parseRepoFile(String json) =>
    parseRepo(json, Uri.parse('https://arquivo.invalid/shoko.json'));

/// Baixa e confere o `.json` de um repositório. Não instala nada.
Future<Repo> fetchRepo(Uri url, {http.Client? client}) async =>
    parseRepo(await _get(url, client, 'o repositório'), url);

/// Instala (ou atualiza) as fontes de [repo], baixado de [url]: baixa cada
/// script, confere o sha256 e só então grava. Ou entram todas, ou nenhuma.
/// Chamar isto é a confirmação do dono; nada aqui roda sozinho.
///
/// Com [files] (nome do arquivo -> conteúdo), os scripts vêm de arquivos
/// escolhidos no aparelho em vez da rede; [url] é então [fileRepo].
Future<int> installRepo(
  Db db,
  Repo repo,
  Uri url, {
  http.Client? client,
  Map<String, String>? files,
}) async {
  final current = {for (final s in await db.sources()) s.id: s};
  for (final s in repo.sources) {
    final from = current[s.id]?.repoUrl;
    if (current.containsKey(s.id) && from != url.toString()) {
      throw RepoException(
        'a fonte ${s.id} já está instalada, vinda de ${from ?? 'o próprio app'}',
      );
    }
  }
  final scripts = <String>[];
  for (final s in repo.sources) {
    final file = s.scriptUrl.pathSegments.last;
    final script = files == null
        ? await _get(s.scriptUrl, client, 'o script de ${s.name}')
        : files[file] ??
              (throw RepoException(
                'falta o arquivo $file (o script de ${s.name})',
              ));
    if (!scriptMatches(script, s.sha256)) {
      throw RepoException(
        'o script de ${s.name} não confere com o sha256 do repositório',
      );
    }
    scripts.add(script);
  }
  for (final (i, s) in repo.sources.indexed) {
    await db.saveSource(
      SourceRow(
        id: s.id,
        name: s.name,
        lang: s.lang,
        origins: s.origins,
        version: s.version,
        sha256: s.sha256,
        repoUrl: url.toString(),
      ),
      scripts[i],
    );
  }
  return repo.sources.length;
}

/// Versões novas das fontes instaladas, nos repositórios de onde vieram. Só
/// lista: quem instala é [installRepo], quando o dono confirma. Repositório
/// fora do ar é ignorado.
Future<List<RepoSource>> sourceUpdates(Db db, {http.Client? client}) async {
  final installed = [
    for (final s in await db.sources())
      if (s.repoUrl != null) s,
  ];
  final updates = <RepoSource>[];
  for (final url in {for (final s in installed) s.repoUrl!}) {
    if (url == '$fileRepo') continue; // veio de arquivo: não há onde procurar
    final Repo repo;
    try {
      repo = await fetchRepo(Uri.parse(url), client: client);
    } on RepoException {
      continue;
    }
    for (final s in repo.sources) {
      final mine = installed.where((i) => i.id == s.id && i.repoUrl == url);
      if (mine.isNotEmpty && s.version > mine.first.version) updates.add(s);
    }
  }
  return updates;
}

/// Uma fonte num arquivo só: o `.js` traz no começo um cabeçalho com o que o
/// `.json` de um repositório diria.
///
///     // ==ShokoSource==
///     // @id      fulano/site-x
///     // @name    Site X
///     // @lang    pt-BR
///     // @version 1
///     // @origin  https://site-x.example
///     // ==/ShokoSource==
///
/// Passa pelas mesmas conferências de [parseRepo]; o sha256 é o do arquivo.
Repo parseSourceFile(String script, String fileName) {
  final block = RegExp(
    r'==ShokoSource==(.*?)==/ShokoSource==',
    dotAll: true,
  ).firstMatch(script);
  if (block == null) {
    throw RepoException(
      '$fileName não tem o cabeçalho ==ShokoSource== (id, nome, idioma, versão e sites)',
    );
  }
  final fields = <String, List<String>>{};
  for (final m in RegExp(
    r'^\s*//\s*@(\w+)\s+(.+?)\s*$',
    multiLine: true,
  ).allMatches(block.group(1)!)) {
    fields.putIfAbsent(m.group(1)!, () => []).add(m.group(2)!);
  }
  String one(String name) =>
      fields[name]?.first ??
      (throw RepoException('$fileName: falta @$name no cabeçalho'));
  final version =
      int.tryParse(one('version')) ??
      (throw RepoException(
        '$fileName: @version precisa ser um número inteiro',
      ));
  return parseRepoFile(
    jsonEncode({
      'name': fileName,
      'sources': [
        {
          'id': one('id'),
          'name': one('name'),
          'lang': one('lang'),
          'version': version,
          'origins': fields['origin'] ?? const <String>[],
          'script': fileName,
          'sha256': sha256.convert(utf8.encode(script)).toString(),
        },
      ],
    }),
  );
}
