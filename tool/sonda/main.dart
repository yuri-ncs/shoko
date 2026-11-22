// Sonda de aparelho: roda o script de exemplo de verdade, num app separado
// (app.shoko.shoko.probe), e escreve o resultado no logcat com "SONDA".
// Não toca nos dados do Shoko instalado. Ver tool/sonda/README.md.
import 'dart:async';
import 'dart:io';

import 'package:http/io_client.dart';

import 'package:flutter/widgets.dart';
import 'package:shoko/browser_client.dart';
import 'package:shoko/checker.dart';
import 'package:shoko/db.dart';
import 'package:shoko/freewebnovel.dart' show httpClient;
import 'package:shoko/models.dart';
import 'package:shoko/script_source.dart';
import 'package:shoko/source_install.dart';
import 'package:shoko/source_repo.dart';
import 'package:shoko/sources.dart';

import 'script.g.dart';

const _id = 'exemplo/freewebnovel';

void _log(String s) => debugPrint('SONDA $s');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SizedBox());
  try {
    final db = await Db.open();
    httpClient = BrowserClient('');
    const repo = String.fromEnvironment('REPO');
    if (repo.isEmpty) {
      await db.saveSource(
        const SourceRow(
          id: _id,
          name: 'freewebnovel (script de exemplo)',
          lang: 'en',
          origins: ['https://freewebnovel.com'],
          version: 1,
          sha256: exampleSha,
          repoUrl: 'https://sonda.invalid/shoko.json',
        ),
        exampleScript,
      );
    } else {
      // O caminho de verdade da tela Fontes: baixar o repositório por HTTPS,
      // conferir o sha256 e instalar. Só a sonda aceita o certificado de
      // teste do computador; o app não.
      final client = IOClient(
        HttpClient()..badCertificateCallback = (_, _, _) => true,
      );
      final url = Uri.parse(repo);
      final found = await fetchRepo(url, client: client);
      _log(
        'repositório "${found.name}": '
        '${found.sources.map((s) => '${s.id} v${s.version} ${s.origins}').join('; ')}',
      );
      final n = await installRepo(db, found, url, client: client);
      final row = (await db.sources()).firstWhere((s) => s.id == _id);
      _log(
        'instaladas $n; sha confere com o script local: ${row.sha256 == exampleSha}; '
        'script guardado: ${(await db.sourceScript(_id))?.length} caracteres',
      );
      try {
        await installRepo(
          db,
          found,
          Uri.parse('https://outro.invalid/shoko.json'),
          client: client,
        );
        _log('ERRO: aceitou o mesmo id vindo de outro repositório');
      } on RepoException catch (e) {
        _log('outro repositório com o mesmo id recusado: ${e.message}');
      }
    }
    await loadSources(db);
    _log('fontes: ${sourceRegistry.all.map((s) => s.id).join(', ')}');

    // Logo depois de instalar, o WebView pode ainda não ter rede: espera a
    // página do site abrir antes de começar.
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(const Duration(seconds: 4));
      try {
        await sourceRegistry.byId(_id)!.novel('bollywoods-king');
        break;
      } on Object catch (e) {
        _log('tentativa ${i + 1}: $e');
      }
    }
    // As duas fontes buscam no mesmo site ao mesmo tempo: o limite de uma
    // busca a cada 3 s faz uma delas esperar e tentar de novo.
    for (final g in await searchAll('king')) {
      _log(
        'busca ${g.source.id}: ${g.results.length} resultados'
        '${g.error == null ? '' : ' ERRO ${g.error} bloqueada=${g.blocked}'}',
      );
    }
    final src = sourceRegistry.byId(_id)!;
    await Future<void>.delayed(const Duration(seconds: 4));
    final found = await src.search('king');
    _log(
      'primeiro resultado: ${found.firstOrNull?.title} (${found.firstOrNull?.slug})',
    );
    // Busca vazia não impede o resto: usa uma obra conhecida.
    final info = await src.novel(found.firstOrNull?.slug ?? 'bollywoods-king');
    _log('obra: ${info.title} | autor ${info.author} | ${info.url}');
    final chapters = await src.chapters(info.slug);
    _log('capítulos: ${chapters.length}');
    final after = await src.chapters(
      info.slug,
      afterUrl: chapters[chapters.length - 3].url,
    );
    _log('posteriores ao antepenúltimo: ${after.length} (esperado 2)');
    final cover = await src.cover(info.coverUrl);
    _log('capa: ${cover?.length ?? 0} bytes');

    // Entra na biblioteca sem os 2 últimos, para a checagem ter o que achar.
    final kept = chapters.sublist(0, chapters.length - 2);
    final id = await db.addNovel(
      NovelInfo(info.slug, info.title, info.coverUrl, kept.last.url),
      kept,
      DateTime.now(),
      source: _id,
    );
    final text = await src.chapter(kept.first.url);
    _log('leitura: "${text.title}" com ${text.text.length} caracteres');
    final n = await downloadChapters(db, id, afterOrd: 0, limit: 2);
    _log('download pelo app: $n capítulos');

    await runBackgroundCheckNow();
    _log('checagem em segundo plano pedida; esperando…');
    for (var i = 0; i < 36; i++) {
      await Future<void>.delayed(const Duration(seconds: 5));
      final total = (await db.novel(id))!.total;
      if (total > kept.length) {
        _log('SEGUNDO PLANO OK: ${total - kept.length} capítulos novos');
        break;
      }
      if (i == 35) _log('SEGUNDO PLANO: nada em 3 min');
    }
    // Script preso num laço infinito, no mesmo site: o prazo estoura e a
    // fonte boa tem de continuar respondendo.
    const hang = SourceRow(
      id: 'sonda/trava',
      name: 'Trava',
      lang: 'en',
      origins: ['https://freewebnovel.com'],
      version: 1,
    );
    final stuck = ScriptSource(
      hang,
      WebScriptRunner(
        hang.origins,
        'registerSource({ async search() { while (true) {} } })',
        '',
      ),
      timeout: const Duration(seconds: 8),
      onStuck: () async =>
          _log('aviso de trava recebido: a fonte seria desligada'),
    );
    try {
      await stuck.search('x');
      _log('ERRO: o script travado respondeu');
    } on FetchException catch (e) {
      _log('script travado: ${e.message}');
    }
    try {
      await stuck.search('y');
    } on FetchException catch (e) {
      _log('segunda chamada falha na hora: ${e.message}');
    }
    for (final l in (await db.logs()).take(8)) {
      _log('registro ${l.level} ${l.source}: ${l.message}');
    }
  } on Object catch (e, st) {
    _log('FALHOU: $e\n$st');
  }
  _log('FIM');
}
