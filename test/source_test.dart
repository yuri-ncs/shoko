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
  final Object? fail;
  _Fake(this.id, {this.fail});
  @override
  String get name => 'Fonte $id';
  @override
  String get lang => 'en';
  @override
  Future<List<SearchResult>> search(String query) async => fail != null
      ? throw fail!
      : [SearchResult('k-$id', '$query em $id', '', sourceId: id)];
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
  test('registry: by id, only the enabled ones, in priority order', () {
    final r = SourceRegistry()
      ..set([_Fake('b'), _Fake('a'), _Fake('c')], {'a', 'b'});
    expect(r.byId('a')!.name, 'Fonte a');
    expect(r.byId('c'), isNotNull); // a disabled one still serves its novels
    expect(r.byId('nao-existe'), isNull);
    expect(r.enabled.map((s) => s.id), ['b', 'a']);
  });

  test(
    'search across all enabled: one failing does not take down the others',
    () async {
      final r = SourceRegistry()
        ..set(
          [
            _Fake('b'),
            _Fake('quebrada', fail: StateError('script com defeito')),
            _Fake(
              'travada',
              fail: const FetchException('HTTP 403', blocked: true),
            ),
            _Fake('desligada'),
            _Fake('a'),
          ],
          {'b', 'quebrada', 'travada', 'a'},
        );
      final groups = await searchAll('farol', registry: r);
      expect(groups.map((g) => g.source.id), ['b', 'quebrada', 'travada', 'a']);
      expect(groups[0].results.single.title, 'farol em b');
      expect(groups[3].results.single.sourceId, 'a');
      expect([groups[1].error, groups[1].blocked], [isNotNull, isFalse]);
      expect(groups[1].results, isEmpty);
      expect([groups[2].error, groups[2].blocked], [isNotNull, isTrue]);
    },
  );

  test(
    'freewebnovel as a source returns the same as the direct functions',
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
      // Only those after the second to last: just the last remains.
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
