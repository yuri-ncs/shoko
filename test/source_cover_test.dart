import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shoko/db.dart';
import 'package:shoko/script_source.dart';

class _Runner extends ScriptRunner {
  @override
  Future<Object?> call(String op, List<Object?> args) =>
      throw StateError('External covers must use the image client');
}

void main() {
  test(
    'covers on an allowed CDN receive only the source origin as referrer',
    () async {
      const site = 'https://www.manganato.gg';
      const cdn = 'https://img-r1.2xstorage.com';
      final source = ScriptSource(
        const SourceRow(
          id: 'shoko/manganato',
          name: 'MangaNato',
          lang: 'en',
          origins: [site, cdn],
          version: 1,
        ),
        _Runner(),
        kind: 'manga',
      );
      final url =
          '$cdn/thumb/test-${DateTime.now().microsecondsSinceEpoch}.webp';
      final requests = <http.Request>[];
      await http.runWithClient(
        () async {
          expect(await source.cover('https://unknown.example/a.jpg'), isNull);
          expect(await source.cover(url), [1, 2, 3]);
        },
        () => MockClient((request) async {
          requests.add(request);
          if (request.headers['referer'] != '$site/') {
            return http.Response('', 403);
          }
          return http.Response.bytes([1, 2, 3], 200);
        }),
      );
      expect(requests.single.url.toString(), url);
      expect(requests.single.headers['cookie'], isNull);
    },
  );
}
