import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shoko/freewebnovel.dart';
import 'package:shoko/models.dart';
import 'package:shoko/source.dart';
import 'package:shoko/sources.dart';

String fx(String name) => File('test/fixtures/$name').readAsStringSync();

class _Fake implements Source {
  @override
  final String id;
  _Fake(this.id);
  @override
  String get name => 'Fonte $id';
  @override
  String get lang => 'en';
  @override
  Future<List<SearchResult>> search(String query) async => const [];
  @override
  Future<NovelInfo> novel(String key) async => NovelInfo(key, key, '', '');
  @override
  Future<List<ChapterRef>> chapters(String key, {String? afterUrl}) async =>
      const [];
  @override
  Future<ChapterContent> chapter(String url) async =>
      const ChapterContent('', '');
  @override
  Future<Uint8List?> cover(String url) async => null;
}

void main() {
  test('registro: por id, só as ligadas e na ordem de prioridade', () {
    final r = SourceRegistry()
      ..set([_Fake('b'), _Fake('a'), _Fake('c')], {'a', 'b'});
    expect(r.byId('a')!.name, 'Fonte a');
    expect(r.byId('c'), isNotNull); // desligada continua servindo as obras dela
    expect(r.byId('nao-existe'), isNull);
    expect(r.enabled.map((s) => s.id), ['b', 'a']);
  });

  test(
    'freewebnovel como fonte devolve o mesmo que as funções diretas',
    () async {
      final client = MockClient((r) async {
        if (r.url.queryParameters['ajax'] == 'chapters') {
          return http.Response(fx('index_all.json'), 200);
        }
        return http.Response(
          fx(r.url.path.contains('/chapter-') ? 'chapter.html' : 'novel.html'),
          200,
          headers: {'content-type': 'text/html; charset=utf-8'},
        );
      });
      final source = FreewebnovelSource(client: client);
      expect(source.id, 'freewebnovel');

      final novel = await source.novel('bollywoods-king');
      final direct = parseNovel(fx('novel.html'), 'bollywoods-king');
      expect(novel.title, direct.title);
      expect(novel.latestChapterUrl, direct.latestChapterUrl);
      expect(novel.url, '$baseUrl/novel/bollywoods-king');

      final all = await source.chapters('bollywoods-king');
      expect(all.last.url, direct.latestChapterUrl);
      // Só os posteriores ao penúltimo: sobra o último.
      final fresh = await source.chapters(
        'bollywoods-king',
        afterUrl: all[all.length - 2].url,
      );
      expect(fresh.map((c) => c.url), [all.last.url]);

      final chapter = await source.chapter(all.first.url);
      expect(chapter.text, parseChapter(fx('chapter.html')).text);
    },
  );
}
