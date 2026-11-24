// Device probe: runs the example script for real, in a separate app
// (app.shoko.shoko.probe), and writes the result to logcat tagged "PROBE".
// Does not touch the installed Shoko's data. See tool/probe/README.md.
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

void _log(String s) => debugPrint('PROBE $s');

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
          repoUrl: 'https://probe.invalid/shoko.json',
        ),
        exampleScript,
      );
    } else {
      // The real path of the Fontes screen: download the repository over HTTPS,
      // check the sha256 and install. Only the probe accepts the computer's
      // test certificate; the app does not.
      final client = IOClient(
        HttpClient()..badCertificateCallback = (_, _, _) => true,
      );
      final url = Uri.parse(repo);
      final found = await fetchRepo(url, client: client);
      _log(
        'repository "${found.name}": '
        '${found.sources.map((s) => '${s.id} v${s.version} ${s.origins}').join('; ')}',
      );
      final n = await installRepo(db, found, url, client: client);
      final row = (await db.sources()).firstWhere((s) => s.id == _id);
      _log(
        'installed $n; sha matches the local script: ${row.sha256 == exampleSha}; '
        'stored script: ${(await db.sourceScript(_id))?.length} characters',
      );
      try {
        await installRepo(
          db,
          found,
          Uri.parse('https://other.invalid/shoko.json'),
          client: client,
        );
        _log('ERROR: accepted the same id coming from another repository');
      } on RepoException catch (e) {
        _log('another repository with the same id rejected: ${e.message}');
      }
    }
    await loadSources(db);
    _log('sources: ${sourceRegistry.all.map((s) => s.id).join(', ')}');

    // Right after installing, the WebView may not have network yet: wait for
    // the site page to open before starting.
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(const Duration(seconds: 4));
      try {
        await sourceRegistry.byId(_id)!.novel('bollywoods-king');
        break;
      } on Object catch (e) {
        _log('attempt ${i + 1}: $e');
      }
    }
    // Both sources search the same site at the same time: the limit of one
    // search every 3 s makes one of them wait and retry.
    for (final g in await searchAll('king')) {
      _log(
        'search ${g.source.id}: ${g.results.length} results'
        '${g.error == null ? '' : ' ERROR ${g.error} blocked=${g.blocked}'}',
      );
    }
    final src = sourceRegistry.byId(_id)!;
    await Future<void>.delayed(const Duration(seconds: 4));
    final found = await src.search('king');
    _log(
      'first result: ${found.firstOrNull?.title} (${found.firstOrNull?.slug})',
    );
    // An empty search does not block the rest: use a known novel.
    final info = await src.novel(found.firstOrNull?.slug ?? 'bollywoods-king');
    _log('novel: ${info.title} | author ${info.author} | ${info.url}');
    final chapters = await src.chapters(info.slug);
    _log('chapters: ${chapters.length}');
    final after = await src.chapters(
      info.slug,
      afterUrl: chapters[chapters.length - 3].url,
    );
    _log('after the third to last: ${after.length} (expected 2)');
    final cover = await src.cover(info.coverUrl);
    _log('cover: ${cover?.length ?? 0} bytes');

    // Added to the library without the last 2, so the check finds something.
    final kept = chapters.sublist(0, chapters.length - 2);
    final id = await db.addNovel(
      NovelInfo(info.slug, info.title, info.coverUrl, kept.last.url),
      kept,
      DateTime.now(),
      source: _id,
    );
    final text = await src.chapter(kept.first.url);
    _log('reading: "${text.title}" with ${text.text.length} characters');
    final n = await downloadChapters(db, id, afterOrd: 0, limit: 2);
    _log('download by the app: $n chapters');

    await runBackgroundCheckNow();
    _log('background check requested; waiting…');
    for (var i = 0; i < 36; i++) {
      await Future<void>.delayed(const Duration(seconds: 5));
      final total = (await db.novel(id))!.total;
      if (total > kept.length) {
        _log('BACKGROUND OK: ${total - kept.length} new chapters');
        break;
      }
      if (i == 35) _log('BACKGROUND: nothing in 3 min');
    }
    // Script stuck in an infinite loop, on the same site: the timeout expires
    // and the good source must keep responding.
    const hang = SourceRow(
      id: 'probe/hang',
      name: 'Hang',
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
          _log('hang notice received: the source would be disabled'),
    );
    try {
      await stuck.search('x');
      _log('ERROR: the hung script replied');
    } on FetchException catch (e) {
      _log('hung script: ${e.message}');
    }
    try {
      await stuck.search('y');
    } on FetchException catch (e) {
      _log('second call fails right away: ${e.message}');
    }
    for (final l in (await db.logs()).take(8)) {
      _log('log ${l.level} ${l.source}: ${l.message}');
    }
  } on Object catch (e, st) {
    _log('FAILED: $e\n$st');
  }
  _log('END');
}
