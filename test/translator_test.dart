import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shoko/translation_glossary.dart';
import 'package:shoko/translator.dart';

void main() {
  group('chunkParagraphs', () {
    test('joins paragraphs up to the limit, without cutting any', () {
      expect(chunkParagraphs('aaaa\n\nbbbb\n\ncccc', 10), [
        'aaaa\n\nbbbb',
        'cccc',
      ]);
      expect(chunkParagraphs('aaaa\n\nbbbb', 100), ['aaaa\n\nbbbb']);
    });

    test('a paragraph larger than the limit goes alone, whole', () {
      expect(chunkParagraphs('aa\n\n${'x' * 30}\n\nbb', 10), [
        'aa',
        'x' * 30,
        'bb',
      ]);
    });

    test(
      'empty text produces no chunks',
      () => expect(chunkParagraphs('  ', 10), isEmpty),
    );
  });

  group('aiTranslate', () {
    const cfg = AiConfig(
      url: 'http://mac.local:11434/v1/',
      model: 'gemma',
      key: 'secret',
    );

    http.Response reply(String text) => http.Response.bytes(
      utf8.encode(
        jsonEncode({
          'choices': [
            {
              'message': {'role': 'assistant', 'content': text},
            },
          ],
        }),
      ),
      200,
    );

    test('asks for the chosen language; Portuguese when none is given', () async {
      final prompts = <String>[];
      final client = MockClient((r) async {
        final body = jsonDecode(r.body) as Map<String, dynamic>;
        prompts.add((body['messages'] as List).first['content'] as String);
        return reply('ok');
      });
      await aiTranslate(cfg, 'one', client: client);
      await aiTranslate(cfg, 'one', client: client, to: 'es');
      expect(prompts[0], contains('Brazilian Portuguese'));
      expect(prompts[1], contains('into Spanish'));
      expect(prompts[1], isNot(contains('Portuguese')));
      // English is the original: it isn't offered as a language to translate to.
      expect(translateLanguages, contains('es'));
      expect(translateLanguages, isNot(contains('en')));
      expect(languageName('ja'), 'Japanese');
      expect(languageName('pt'), 'Portuguese (Brazil)');
    });

    test('includes only glossary entries present in each AI chunk', () async {
      final prompts = <String>[];
      await aiTranslate(
        cfg,
        'Red Gate\n\nThe Dragon',
        maxChars: 10,
        glossary: TranslationGlossary({
          'red gate': 'Portão Rubro',
          'dragon': 'Dragão',
        }),
        client: MockClient((r) async {
          final body = jsonDecode(r.body) as Map<String, dynamic>;
          prompts.add((body['messages'] as List).first['content'] as String);
          return reply('translated');
        }),
      );
      expect(prompts[0], endsWith('{"red gate":"Portão Rubro"}'));
      expect(prompts[1], endsWith('{"dragon":"Dragão"}'));
    });

    test(
      'sends each chunk to the chat endpoint and joins the replies',
      () async {
        final seen = <http.Request>[];
        final client = MockClient((r) async {
          seen.add(r);
          return reply(' T${seen.length} ');
        });
        final out = await aiTranslate(
          cfg,
          'one\n\ntwo',
          client: client,
          maxChars: 3,
        );
        expect(out, 'T1\n\nT2');
        expect(
          seen.first.url.toString(),
          'http://mac.local:11434/v1/chat/completions',
        );
        expect(seen.first.headers['Authorization'], 'Bearer secret');
        final body = jsonDecode(seen.first.body) as Map<String, dynamic>;
        expect(body['model'], 'gemma');
        expect(body['stream'], false);
        expect((body['messages'] as List).last, {
          'role': 'user',
          'content': 'one',
        });
        expect((body['messages'] as List).first['role'], 'system');
      },
    );

    test('without a key sends no Authorization', () async {
      late http.Request seen;
      await aiTranslate(
        const AiConfig(url: 'http://x/v1', model: 'm', key: ''),
        'a',
        client: MockClient((r) async {
          seen = r;
          return reply('b');
        }),
      );
      expect(seen.headers.containsKey('Authorization'), isFalse);
    });

    test(
      'HTTP error, malformed reply and empty translation become TranslateException',
      () async {
        for (final r in [
          http.Response('nope', 500),
          http.Response('<html>', 200),
          http.Response('{"choices":[]}', 200),
          reply('   '),
        ]) {
          await expectLater(
            aiTranslate(
              cfg,
              'a',
              client: MockClient((_) async => r),
              retryWaits: const [],
            ),
            throwsA(isA<TranslateException>()),
          );
        }
      },
    );

    test(
      'address without https and low-level error do not leave the request hanging',
      () async {
        late Uri seen;
        await aiTranslate(
          const AiConfig(
            url: 'host.example/v1beta/openai/chat/completions/',
            model: 'm',
            key: '',
          ),
          'a',
          client: MockClient((r) async {
            seen = r.url;
            return reply('b');
          }),
        );
        expect(
          seen.toString(),
          'https://host.example/v1beta/openai/chat/completions',
        );
        await expectLater(
          aiTranslate(
            cfg,
            'a',
            retryWaits: const [],
            client: MockClient((_) async => throw ArgumentError('no host')),
          ),
          throwsA(isA<TranslateException>()),
        );
      },
    );

    test(
      'Google: asks for low reasoning and goes on without it if the server refuses',
      () async {
        final bodies = <Map<String, dynamic>>[];
        const google = AiConfig(
          url: 'https://generativelanguage.googleapis.com/v1beta/openai',
          model: 'm',
          key: 'k',
        );
        final out = await aiTranslate(
          google,
          'a',
          client: MockClient((r) async {
            bodies.add(jsonDecode(r.body) as Map<String, dynamic>);
            return bodies.length == 1
                ? http.Response('{"error":{"message":"bad field"}}', 400)
                : reply('b');
          }),
        );
        expect(out, 'b');
        expect(bodies[0]['reasoning_effort'], 'low');
        expect(bodies[1].containsKey('reasoning_effort'), isFalse);
      },
    );

    test(
      'cloud: chunks in parallel, in the right order; local network: one at a time',
      () async {
        var open = 0, peak = 0;
        Future<http.Response> slow(http.Request r) async {
          peak = ++open > peak ? open : peak;
          final text =
              ((jsonDecode(r.body) as Map)['messages'] as List).last['content']
                  as String;
          // The first chunk takes longer: the final order must not depend on who returns first.
          await Future<void>.delayed(
            Duration(milliseconds: text == 'one' ? 30 : 5),
          );
          open--;
          return reply('T-$text');
        }

        const cloud = AiConfig(
          url: 'https://api.example.com/v1',
          model: 'm',
          key: '',
        );
        expect(
          await aiTranslate(
            cloud,
            'one\n\ntwo\n\nthree',
            client: MockClient(slow),
            maxChars: 3,
          ),
          'T-one\n\nT-two\n\nT-three',
        );
        expect(peak, 3);
        peak = 0;
        const home = AiConfig(
          url: 'http://192.168.1.10:11434/v1',
          model: 'm',
          key: '',
        );
        await aiTranslate(
          home,
          'one\n\ntwo\n\nthree',
          client: MockClient(slow),
          maxChars: 3,
        );
        expect(peak, 1);
      },
    );

    test(
      'long chapter: short start first and progress comes in order',
      () async {
        final text = List.generate(12, (i) => 'p$i ${'x' * 700}').join('\n\n');
        final sent = <String>[];
        final seen = <String>[];
        const cloud = AiConfig(
          url: 'https://api.example.com/v1',
          model: 'm',
          key: '',
        );
        final out = await aiTranslate(
          cloud,
          text,
          onProgress: seen.add,
          client: MockClient((r) async {
            final chunk =
                ((jsonDecode(r.body) as Map)['messages'] as List)
                        .last['content']
                    as String;
            sent.add(chunk);
            return reply(chunk);
          }),
        );
        expect(out, text); // nothing lost or out of order
        expect(sent.first.length, lessThan(1600)); // the first request is small
        expect(seen.first, sent.first);
        expect(seen.last, text);
      },
    );

    test(
      'aiModels lists the server names, without the models/ prefix',
      () async {
        late http.Request seen;
        final models = await aiModels(
          cfg,
          client: MockClient((r) async {
            seen = r;
            return http.Response(
              '{"data":[{"id":"models/zeta"},{"id":"alpha"}]}',
              200,
            );
          }),
        );
        expect(models, ['alpha', 'zeta']);
        expect(seen.url.toString(), 'http://mac.local:11434/v1/models');
        expect(seen.headers['Authorization'], 'Bearer secret');
      },
    );

    test(
      'server busy: retries and translates; the error carries the server reason',
      () async {
        var calls = 0;
        final out = await aiTranslate(
          cfg,
          'a',
          retryWaits: const [Duration.zero],
          client: MockClient(
            (_) async => ++calls == 1 ? http.Response('busy', 503) : reply('b'),
          ),
        );
        expect(out, 'b');
        expect(calls, 2);
        await expectLater(
          aiTranslate(
            cfg,
            'a',
            retryWaits: const [],
            client: MockClient(
              (_) async => http.Response(
                '[{"error":{"message":"model not found"}}]',
                404,
              ),
            ),
          ),
          throwsA(
            isA<TranslateException>().having(
              (e) => e.message,
              'message',
              contains("model not found"),
            ),
          ),
        );
      },
    );

    test(
      'cut by the length limit: halves translated apart; one paragraph fails',
      () async {
        http.Response cut(String text) => http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {'content': text},
                'finish_reason': 'length',
              },
            ],
          }),
          200,
        );
        final out = await aiTranslate(
          cfg,
          'one\n\ntwo',
          client: MockClient((r) async {
            final text =
                ((jsonDecode(r.body) as Map)['messages'] as List)
                        .last['content']
                    as String;
            return text.contains('\n\n') ? cut('T-on') : reply('T-$text');
          }),
        );
        expect(out, 'T-one\n\nT-two');
        await expectLater(
          aiTranslate(cfg, 'one', client: MockClient((_) async => cut('T-o'))),
          throwsA(isA<TranslateException>()),
        );
      },
    );

    test('a key never goes over http to a remote host', () async {
      var calls = 0;
      final client = MockClient((_) async {
        calls++;
        return reply('b');
      });
      const remote = AiConfig(
        url: 'http://api.example.com/v1',
        model: 'm',
        key: 'k',
      );
      await expectLater(
        aiTranslate(remote, 'a', client: client),
        throwsA(isA<TranslateException>()),
      );
      await expectLater(
        aiModels(remote, client: client),
        throwsA(isA<TranslateException>()),
      );
      expect(calls, 0);
      // Without a key, or on the home network, http is fine.
      await aiTranslate(
        const AiConfig(url: 'http://api.example.com/v1', model: 'm', key: ''),
        'a',
        client: client,
      );
      await aiTranslate(
        const AiConfig(
          url: 'http://192.168.1.10:11434/v1',
          model: 'm',
          key: 'k',
        ),
        'a',
        client: client,
      );
      expect(calls, 2);
    });

    test(
      'blank address or model is rejected before calling the network',
      () async {
        await expectLater(
          aiTranslate(const AiConfig(url: '', model: 'm', key: ''), 'a'),
          throwsA(isA<TranslateException>()),
        );
      },
    );
  });
}
