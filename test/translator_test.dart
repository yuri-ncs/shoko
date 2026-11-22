import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shoko/translator.dart';

void main() {
  group('chunkParagraphs', () {
    test('junta parágrafos até o limite, sem cortar nenhum', () {
      expect(chunkParagraphs('aaaa\n\nbbbb\n\ncccc', 10), [
        'aaaa\n\nbbbb',
        'cccc',
      ]);
      expect(chunkParagraphs('aaaa\n\nbbbb', 100), ['aaaa\n\nbbbb']);
    });

    test('parágrafo maior que o limite vai sozinho, inteiro', () {
      expect(chunkParagraphs('aa\n\n${'x' * 30}\n\nbb', 10), [
        'aa',
        'x' * 30,
        'bb',
      ]);
    });

    test(
      'texto vazio não gera pedaços',
      () => expect(chunkParagraphs('  ', 10), isEmpty),
    );
  });

  group('aiTranslate', () {
    const cfg = AiConfig(
      url: 'http://mac.local:11434/v1/',
      model: 'gemma',
      key: 'segredo',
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

    test(
      'manda cada pedaço ao endpoint de chat e junta as respostas',
      () async {
        final seen = <http.Request>[];
        final client = MockClient((r) async {
          seen.add(r);
          return reply(' T${seen.length} ');
        });
        final out = await aiTranslate(
          cfg,
          'um\n\ndois',
          client: client,
          maxChars: 3,
        );
        expect(out, 'T1\n\nT2');
        expect(
          seen.first.url.toString(),
          'http://mac.local:11434/v1/chat/completions',
        );
        expect(seen.first.headers['Authorization'], 'Bearer segredo');
        final body = jsonDecode(seen.first.body) as Map<String, dynamic>;
        expect(body['model'], 'gemma');
        expect(body['stream'], false);
        expect((body['messages'] as List).last, {
          'role': 'user',
          'content': 'um',
        });
        expect((body['messages'] as List).first['role'], 'system');
      },
    );

    test('sem chave não manda Authorization', () async {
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
      'erro HTTP, resposta fora do formato e tradução vazia viram TranslateException',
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
      'endereço sem https e erro de baixo nível não deixam o pedido pendurado',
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
            client: MockClient((_) async => throw ArgumentError('sem host')),
          ),
          throwsA(isA<TranslateException>()),
        );
      },
    );

    test(
      'Google: pede pouco raciocínio e segue sem o pedido se o servidor recusar',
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
      'nuvem: pedaços em paralelo, na ordem certa; rede local: um por vez',
      () async {
        var open = 0, peak = 0;
        Future<http.Response> slow(http.Request r) async {
          peak = ++open > peak ? open : peak;
          final text =
              ((jsonDecode(r.body) as Map)['messages'] as List).last['content']
                  as String;
          // O primeiro pedaço demora mais: a ordem final não pode depender de quem volta antes.
          await Future<void>.delayed(
            Duration(milliseconds: text == 'um' ? 30 : 5),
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
            'um\n\ndois\n\ntres',
            client: MockClient(slow),
            maxChars: 3,
          ),
          'T-um\n\nT-dois\n\nT-tres',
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
          'um\n\ndois\n\ntres',
          client: MockClient(slow),
          maxChars: 3,
        );
        expect(peak, 1);
      },
    );

    test(
      'capítulo longo: começo curto primeiro e o progresso vem em ordem',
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
        expect(out, text); // nada perdido nem fora de ordem
        expect(
          sent.first.length,
          lessThan(1600),
        ); // o primeiro pedido é pequeno
        expect(seen.first, sent.first);
        expect(seen.last, text);
      },
    );

    test(
      'aiModels lista os nomes do servidor, sem o prefixo models/',
      () async {
        late http.Request seen;
        final models = await aiModels(
          cfg,
          client: MockClient((r) async {
            seen = r;
            return http.Response(
              '{"data":[{"id":"models/zeta"},{"id":"alfa"}]}',
              200,
            );
          }),
        );
        expect(models, ['alfa', 'zeta']);
        expect(seen.url.toString(), 'http://mac.local:11434/v1/models');
        expect(seen.headers['Authorization'], 'Bearer segredo');
      },
    );

    test(
      'servidor lotado: tenta de novo e traduz; o erro traz o motivo do servidor',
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
      'endereço ou modelo em branco é recusado antes de chamar a rede',
      () async {
        await expectLater(
          aiTranslate(const AiConfig(url: '', model: 'm', key: ''), 'a'),
          throwsA(isA<TranslateException>()),
        );
      },
    );
  });
}
