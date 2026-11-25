import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shoko/models.dart';
import 'package:shoko/source.dart';
import 'package:shoko/sources.dart';

class _Fake implements Source {
  @override
  final String id;
  final Object? fail;
  _Fake(this.id, {this.fail});
  @override
  String get name => 'Source $id';
  @override
  String get lang => 'en';
  @override
  Future<List<SearchResult>> search(String query) async => fail != null
      ? throw fail!
      : [SearchResult('k-$id', '$query in $id', '', sourceId: id)];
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
    expect(r.byId('a')!.name, 'Source a');
    expect(r.byId('c'), isNotNull); // a disabled one still serves its novels
    expect(r.byId('missing'), isNull);
    expect(r.enabled.map((s) => s.id), ['b', 'a']);
  });

  test(
    'search across all enabled: one failing does not take down the others',
    () async {
      final r = SourceRegistry()
        ..set(
          [
            _Fake('b'),
            _Fake('broken', fail: StateError('faulty script')),
            _Fake(
              'stuck',
              fail: const FetchException('HTTP 403', blocked: true),
            ),
            _Fake('disabled'),
            _Fake('a'),
          ],
          {'b', 'broken', 'stuck', 'a'},
        );
      final groups = await searchAll('lighthouse', registry: r);
      expect(groups.map((g) => g.source.id), ['b', 'broken', 'stuck', 'a']);
      expect(groups[0].results.single.title, 'lighthouse in b');
      expect(groups[3].results.single.sourceId, 'a');
      expect([groups[1].error, groups[1].blocked], [isNotNull, isFalse]);
      expect(groups[1].results, isEmpty);
      expect([groups[2].error, groups[2].blocked], [isNotNull, isTrue]);
    },
  );
}
