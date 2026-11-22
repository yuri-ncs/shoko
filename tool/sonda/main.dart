// Sonda de aparelho: roda o script de exemplo de verdade, num app separado
// (app.shoko.shoko.probe), e escreve o resultado no logcat com "SONDA".
// Não toca nos dados do Shoko instalado. Ver tool/sonda/README.md.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:shoko/browser_client.dart';
import 'package:shoko/checker.dart';
import 'package:shoko/db.dart';
import 'package:shoko/freewebnovel.dart' show httpClient;
import 'package:shoko/models.dart';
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
    for (final l in (await db.logs()).take(8)) {
      _log('registro ${l.level} ${l.source}: ${l.message}');
    }
  } on Object catch (e, st) {
    _log('FALHOU: $e\n$st');
  }
  _log('FIM');
}
