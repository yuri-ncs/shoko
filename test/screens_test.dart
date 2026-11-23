// Desenha as telas do app em imagens (test/telas/*.png), sem aparelho nem
// emulador, para conferência visual. Os dados são inventados para o teste.
//
//   flutter test test/screens_test.dart --update-goldens
//
// É uma ferramenta de gerar imagens, não um teste de regressão: as telas
// mostram hora e "hoje", então comparar pixel a pixel quebraria sozinho. Por
// isso só roda com --update-goldens; no `flutter test` normal fica pulado.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shoko/about_page.dart';
import 'package:shoko/appearance_page.dart';
import 'package:shoko/backup_page.dart';
import 'package:shoko/content_page.dart';
import 'package:shoko/db.dart';
import 'package:shoko/explore_page.dart';
import 'package:shoko/history_page.dart';
import 'package:shoko/inbox_page.dart';
import 'package:shoko/language_page.dart';
import 'package:shoko/main.dart' as app;
import 'package:shoko/migrate_page.dart';
import 'package:shoko/models.dart';
import 'package:shoko/notifications_page.dart';
import 'package:shoko/novel_page.dart';
import 'package:shoko/onboarding_page.dart';
import 'package:shoko/privacy_page.dart';
import 'package:shoko/reader_page.dart';
import 'package:shoko/settings_page.dart';
import 'package:shoko/settings_pages.dart';
import 'package:shoko/shell.dart';
import 'package:shoko/source.dart';
import 'package:shoko/sources.dart';
import 'package:shoko/sources_page.dart';
import 'package:shoko/storage_page.dart';
import 'package:shoko/theme.dart';
import 'package:shoko/translation_settings.dart';
import 'package:shoko/updates_page.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _size = Size(412, 892); // perto do S25 Ultra em pontos lógicos

String _url(String slug, int n) =>
    'https://freewebnovel.com/novel/$slug/chapter-$n';

const _paragraph =
    'A maré tinha recuado antes do amanhecer, e a ponte de cordas rangia '
    'sob o peso da neblina. Mira contou os degraus de novo, como fazia toda '
    'manhã, e de novo faltava um.';

/// Canais de plugins que não existem no teste: respostas mínimas.
void _mockChannels() {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  void mock(String name, Object? Function(MethodCall call) reply) =>
      messenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => reply(call),
      );
  mock(
    'shoko/window',
    (c) => switch (c.method) {
      'free' => 54 * 1024 * 1024 * 1024,
      'total' => 256 * 1024 * 1024 * 1024,
      'tour' => false,
      _ => null,
    },
  );
  mock(
    'dev.fluttercommunity.plus/package_info',
    (_) => {
      'appName': 'Shoko',
      'packageName': 'app.shoko.shoko',
      'version': '1.0.0',
      'buildNumber': '1',
    },
  );
  mock('plugins.it_nomads.com/flutter_secure_storage', (_) => null);
  mock('dev.fluttercommunity.plus/connectivity', (_) => ['wifi']);
  mock('dexterous.com/flutter/local_notifications', (_) => true);
  mock('plugins.flutter.io/local_auth', (_) => false);
  messenger.setMockMessageHandler(
    'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
    (_) async => const StandardMessageCodec().encodeMessage(<Object?>[]),
  );
}

/// Carrega as fontes do app (ícones e as três famílias do design); sem isso
/// o teste desenha todo texto como quadradinhos.
Future<void> _loadFonts() async {
  final manifest =
      jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
  for (final entry in manifest) {
    final loader = FontLoader(entry['family'] as String);
    for (final font in entry['fonts'] as List) {
      loader.addFont(rootBundle.load(font['asset'] as String));
    }
    await loader.load();
  }
  // No Android "monospace" é do sistema; aqui, a do computador (se houver).
  final mono = File('/usr/share/fonts/google-noto/NotoSansMono-Regular.ttf');
  if (mono.existsSync()) {
    final loader = FontLoader('monospace')
      ..addFont(Future.value(ByteData.sublistView(mono.readAsBytesSync())));
    await loader.load();
  }
  GoogleFonts.config.allowRuntimeFetching = false;
}

Future<int> _seed(Db db) async {
  final now = DateTime.now();
  List<ChapterRef> refs(String slug, int to) => [
    for (var n = 1; n <= to; n++)
      ChapterRef('Capítulo $n: O degrau que falta', _url(slug, n)),
  ];
  final first = await db.addNovel(
    NovelInfo(
      'o-farol-de-vidro',
      'O Farol de Vidro',
      '',
      _url('o-farol-de-vidro', 40),
      author: 'Autora de Teste',
      status: 'OnGoing',
      synopsis:
          'Numa ilha onde a neblina nunca levanta, a guardiã de um farol sem '
          'luz descobre que cada degrau da torre guarda um dia que ela '
          'esqueceu.\n\nSubir é lembrar; descer é perder de novo.',
    ),
    refs('o-farol-de-vidro', 40),
    now.subtract(const Duration(hours: 5)),
  );
  // Dois capítulos que "chegaram" numa checagem: selo NOVO e data.
  await db.appendChapters(
    first,
    [
      ChapterRef(
        'Capítulo 41: A lanterna emprestada',
        _url('o-farol-de-vidro', 41),
      ),
      ChapterRef('Capítulo 42: Maré de vidro', _url('o-farol-de-vidro', 42)),
    ],
    _url('o-farol-de-vidro', 42),
    now,
  );
  final chapters = await db.chapters(first);
  for (final c in chapters.where((c) => c.ord >= 36 && c.ord <= 40)) {
    await db.saveContent(
      c.id,
      List.filled(14, _paragraph).join('\n\n'),
      // Baixado = a página informou quando saiu.
      published: DateTime(2026, 11, c.ord - 30),
    );
  }
  await db.setBookmarked(first, [39], true);
  await db.openChapter(first, 38);
  await db.saveScroll(first, 38, .38);
  await db.addHistory(first, 38, 'Capítulo 38: O degrau que falta', now);
  await db.addEvent(
    first,
    'chapters',
    'O Farol de Vidro',
    '2 capítulos novos',
    now,
  );
  await db.addEvent(
    first,
    'download',
    'O Farol de Vidro',
    '2 capítulos baixados',
    now.subtract(const Duration(hours: 2)),
  );
  await db.addLog(
    'ERRO',
    'Download',
    'O Farol de Vidro, cap. 41: tempo esgotado',
  );
  await db.addLog('AVISO', 'Tradução', 'servidor de IA respondeu HTTP 503');

  final second = await db.addNovel(
    NovelInfo(
      'cronicas-do-vale-cinzento',
      'Crônicas do Vale Cinzento',
      '',
      _url('cronicas-do-vale-cinzento', 12),
      author: 'Autor de Teste',
      status: 'Completed',
    ),
    refs('cronicas-do-vale-cinzento', 12),
    now.subtract(const Duration(days: 2)),
  );
  await db.setShelf([second], 'Planejo');
  return first;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Fora do --update-goldens, nada aqui roda (ver o comentário do topo).
  if (!autoUpdateGoldenFiles) {
    test(
      'telas em imagem',
      () {},
      skip: 'ferramenta de imagens: rode com --update-goldens',
    );
    return;
  }
  sqfliteFfiInit();
  late int novelId;

  setUpAll(() async {
    _mockChannels();
    // No app quem registra é o Android; no teste, à mão.
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    await _loadFonts();
    app.db = await Db.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfiNoIsolate,
    );
    novelId = await _seed(app.db);
  });

  /// Monta [page], espera os dados chegarem e grava/compara a imagem.
  Future<void> shot(
    WidgetTester tester,
    String name,
    Widget page, {
    String theme = 'dark',
    VoidCallback? before,
    Future<void> Function(WidgetTester tester)? act,
    Size size = _size,
  }) async {
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    applyAppearance(
      theme: theme,
      accentLabel: 'Coral',
      platform: Brightness.dark,
    );
    before?.call();
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: const Locale('pt', 'BR'),
        supportedLocales: const [Locale('pt', 'BR')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildShokoTheme(),
        home: page,
      ),
    );
    // O banco e as fontes respondem em tempo real: alterna espera real e quadros.
    Future<void> settle() async {
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 60)),
        );
        await tester.pump(const Duration(milliseconds: 250));
      }
    }

    await settle();
    if (act != null) {
      await act(tester);
      await settle();
    }
    await tester.runAsync(() => GoogleFonts.pendingFonts());
    await tester.pump(const Duration(milliseconds: 400));
    // Plugins ausentes podem deixar erros soltos; não são o assunto deste teste.
    while (tester.takeException() != null) {}
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('telas/$name.png'),
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pump(
      const Duration(seconds: 6),
    ); // deixa temporizadores acabarem
    while (tester.takeException() != null) {}
  }

  const tabs = [
    '02-inicio',
    '03-biblioteca',
    '04-explorar',
    '09-downloads',
    '10-perfil',
  ];
  for (final (i, name) in tabs.indexed) {
    testWidgets(
      name,
      (t) => shot(t, name, const Shell(), before: () => shellTab.value = i),
    );
  }

  final pages = <String, Widget Function()>{
    '01-onboarding': () => const OnboardingPage(),
    '01-onboarding-2': () => const OnboardingPage(initialStep: 1),
    '06-obra': () => NovelPage(novelId: novelId),
    '08-leitor': () => ReaderPage(novelId: novelId, ord: 38),
    '11-aparencia': () => const AppearancePage(),
    '12-notificacoes': () => const NotificationsPage(),
    '15-backup': () => const BackupPage(),
    '17-central': () => const InboxPage(),
    '25-historico': () => const HistoryPage(),
    '33-atualizacoes': () => const UpdatesPage(),
    '34-armazenamento': () => const StoragePage(),
    '35-sobre': () => const AboutPage(),
    '37-privacidade': () => const PrivacyPage(),
    '39-idioma': () => const LanguagePage(),
    '42-configuracoes': () => const SettingsPage(),
    '44-leitor-novel': () => const NovelReaderSettingsPage(),
    '45-biblioteca': () => const LibrarySettingsPage(),
    '46-categorias': () => const CategoriesPage(),
    '47-downloads': () => const DownloadSettingsPage(),
    '48-conteudo': () => const ContentPage(),
    '49-avancado': () => const AdvancedPage(),
    '50-registros': () => const LogsPage(),
    '51-alterar-pin': () => const ChangePinPage(),
    '52-termos': () => const LegalPage('Termos de uso', LegalPage.terms),
    '53-novidades': () => const WhatsNewPage(),
    '54-traducao': () => const TranslationPage(),
  };
  for (final e in pages.entries) {
    testWidgets(
      e.key,
      (t) => shot(t, e.key, e.value()),
      skip: !autoUpdateGoldenFiles,
    );
  }

  // Tela 18: sem nenhuma fonte adicionada, com duas, e a folha de adicionar.
  testWidgets(
    '18-fontes-vazia',
    (t) => shot(t, '18-fontes-vazia', const SourcesPage()),
  );
  testWidgets('18-fontes', (t) async {
    const rows = [
      SourceRow(
        id: 'teste/vale',
        name: 'Vale das Novels',
        lang: 'pt-BR',
        origins: ['https://vale.example'],
        version: 3,
        repoUrl: 'https://repo.example/shoko.json',
      ),
      SourceRow(
        id: 'teste/harbor',
        name: 'Harbor Reads',
        lang: 'en',
        origins: ['https://harbor.example'],
        version: 1,
        repoUrl: 'https://repo.example/shoko.json',
      ),
    ];
    await t.runAsync(() async {
      for (final r in rows) {
        await app.db.saveSource(r, 'registerSource({})');
      }
      await app.db.setSourceEnabled('teste/harbor', false);
    });
    await shot(t, '18-fontes', const SourcesPage());
    await t.runAsync(() => markStuck(app.db, rows[1]));
    await shot(t, '18-fontes-travada', const SourcesPage());
    await t.runAsync(() => markStuck(app.db, rows[1], stuck: false));
    await shot(
      t,
      '18-fontes-detalhes',
      const SourcesPage(),
      act: (t) => t.tap(find.text('Vale das Novels')),
    );
    await shot(
      t,
      '18-fontes-remover',
      const SourcesPage(),
      act: (t) async {
        await t.tap(find.text('Vale das Novels'));
        await t.pumpAndSettle(const Duration(milliseconds: 100));
        await t.tap(find.text('Remover fonte'));
      },
    );
    await shot(
      t,
      '18-fontes-adicionar',
      Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: Material(
            color: palette.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            child: AddSourceSheet(
              initialUrl: 'https://repo.exemplo.dev/shoko.json',
              client: MockClient(
                (_) async => http.Response.bytes(
                  utf8.encode(
                    jsonEncode({
                      'name': 'Repositório de teste',
                      'sources': [
                        for (final r in rows)
                          {
                            'id': r.id,
                            'name': r.name,
                            'lang': r.lang,
                            'version': r.version,
                            'origins': r.origins,
                            'script': 'https://repo.exemplo.dev/x.js',
                            'sha256': 'a' * 64,
                          },
                      ],
                    }),
                  ),
                  200,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    const js = 'registerSource({})';
    await shot(
      t,
      '18-fontes-arquivos',
      Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: Material(
            color: palette.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            child: AddSourceSheet(
              initialFiles: {
                'vale.js':
                    '''
// ==ShokoSource==
// @id teste/arquivo
// @name Vale das Novels
// @lang pt-BR
// @version 1
// @origin https://vale.example
// ==/ShokoSource==
$js
''',
              },
            ),
          ),
        ),
      ),
    );
    await t.runAsync(() async {
      for (final r in rows) {
        await app.db.deleteSource(r.id);
      }
    });
  });

  testWidgets(
    '06-obra-selecao',
    (t) => shot(
      t,
      '06-obra-selecao',
      NovelPage(novelId: novelId),
      act: (t) async {
        await t.drag(find.byType(ListView), const Offset(0, -520));
        await t.pump(const Duration(milliseconds: 300));
        await t.longPress(find.text('Cap. 41'));
        await t.pump(const Duration(milliseconds: 300));
        await t.longPress(find.text('Cap. 39'));
      },
    ),
  );

  // Tela 32: trocar de fonte, com um destino achado noutra fonte.
  testWidgets('32-migrar', (t) async {
    sourceRegistry.set(
      [
        const FreewebnovelSource(),
        _FakeSource('teste/vale', 'Vale das Novels', [
          'O Farol de Vidro',
          'O Farol de Vidro (edição revista)',
        ]),
      ],
      {'teste/vale'},
    );
    await shot(
      t,
      '32-migrar',
      MigratePage(novelId: novelId),
      act: (t) => t.tap(find.text('O Farol de Vidro').last),
    );
    sourceRegistry.set([const FreewebnovelSource()], {builtinSourceId});
  });
  // Explorar com as listas de uma fonte (populares).
  testWidgets('04-explorar-listas', (t) async {
    sourceRegistry.set(
      [
        _ListFake('teste/vale', 'Vale das Novels', [
          'O Farol de Vidro',
          'Crônicas do Vale Cinzento',
          'A Ponte de Cordas',
        ]),
      ],
      {'teste/vale'},
    );
    await shot(
      t,
      '04-explorar-listas',
      const Shell(),
      before: () => shellTab.value = 2,
    );
    sourceRegistry.set([const FreewebnovelSource()], {builtinSourceId});
  });
  testWidgets(
    '03-biblioteca-busca',
    (t) => shot(
      t,
      '03-biblioteca-busca',
      const Shell(),
      before: () => shellTab.value = 1,
      act: (t) async {
        await t.tap(find.byTooltip('Buscar'));
        await t.pump(const Duration(milliseconds: 300));
        await t.enterText(find.byType(TextField), 'vale');
      },
    ),
  );

  testWidgets(
    '10-perfil-inteiro',
    (t) => shot(
      t,
      '10-perfil-inteiro',
      const Shell(),
      before: () => shellTab.value = 4,
      size: const Size(412, 1500),
    ),
  );
  // A tela de Configurações inteira, sem cortar na altura do telefone.
  testWidgets(
    '42-configuracoes-inteira',
    (t) => shot(
      t,
      '42-configuracoes-inteira',
      const SettingsPage(),
      size: const Size(412, 1660),
    ),
  );

  // Tela 24: seleção na biblioteca, com a barra de ações no lugar da ilha.
  testWidgets(
    '24-selecao',
    (t) => shot(
      t,
      '24-selecao',
      const Shell(),
      before: () => shellTab.value = 1,
      act: (t) => t.longPress(find.text('O Farol de Vidro').first),
    ),
  );

  // Explorar com duas fontes (uma falhando) e a obra cuja fonte foi removida.
  testWidgets('05-busca-fontes', (t) async {
    sourceRegistry.set(
      [
        const FreewebnovelSource(),
        _FakeSource('teste/vale', 'Vale das Novels', [
          'O Farol de Vidro',
          'O Farol e a Maré',
        ]),
        _FakeSource('teste/harbor', 'Harbor Reads', null),
      ],
      {'teste/vale', 'teste/harbor'},
    );
    await shot(
      t,
      '05-busca-fontes',
      const Scaffold(body: ExplorePage()),
      act: (t) async {
        await t.enterText(find.byType(TextField), 'farol');
        await t.testTextInput.receiveAction(TextInputAction.search);
      },
    );
    sourceRegistry.set([const FreewebnovelSource()], {builtinSourceId});
  });
  testWidgets('06-obra-sem-fonte', (t) async {
    late int id;
    await t.runAsync(() async {
      id = await app.db.addNovel(
        NovelInfo(
          'a-ponte-de-cordas',
          'A Ponte de Cordas',
          '',
          'https://vale.example/ponte/3',
          author: 'Autora de Teste',
          status: 'OnGoing',
          synopsis: 'Uma ponte que ninguém lembra de ter construído.',
        ),
        [
          for (var n = 1; n <= 3; n++)
            ChapterRef('Capítulo $n', 'https://vale.example/ponte/$n'),
        ],
        DateTime.now(),
        source: 'teste/removida',
      );
    });
    await shot(t, '06-obra-sem-fonte', NovelPage(novelId: id));
  });
  testWidgets('06-obra-previa', (t) async {
    late int id;
    await t.runAsync(() async {
      id = await app.db.addNovel(
        NovelInfo(
          'o-farol-e-a-mare',
          'O Farol e a Maré',
          '',
          _url('o-farol-e-a-mare', 400),
          author: 'Autora de Teste',
          status: 'OnGoing',
          synopsis: 'Aberta pela busca: ainda não está na biblioteca.',
        ),
        [
          for (var n = 1; n <= 400; n++)
            ChapterRef(
              'Capítulo $n: O degrau que falta',
              _url('o-farol-e-a-mare', n),
            ),
        ],
        DateTime.now(),
        inLibrary: false,
      );
    });
    await shot(t, '06-obra-previa', NovelPage(novelId: id));
    await t.runAsync(() => app.db.deleteNovel(id));
  });
  testWidgets('08-leitor-sem-fonte', (t) async {
    late int id;
    await t.runAsync(() async {
      id = await app.db.addNovel(
        NovelInfo(
          'sem-fonte-2',
          'A Ponte de Cordas',
          '',
          'https://vale.example/p2/1',
        ),
        [ChapterRef('Capítulo 1', 'https://vale.example/p2/1')],
        DateTime.now(),
        source: 'teste/removida',
      );
    });
    await shot(t, '08-leitor-sem-fonte', ReaderPage(novelId: id, ord: 1));
    await t.runAsync(() => app.db.deleteNovel(id));
  });

  // Tema claro (telas 40 e 41).
  testWidgets(
    '40-inicio-claro',
    (t) => shot(
      t,
      '40-inicio-claro',
      const Shell(),
      theme: 'light',
      before: () => shellTab.value = 0,
    ),
  );
  testWidgets(
    '41-obra-claro',
    (t) =>
        shot(t, '41-obra-claro', NovelPage(novelId: novelId), theme: 'light'),
  );
}

/// Fonte de mentira para as imagens: devolve [titles], ou falha se for null.
class _FakeSource implements Source {
  @override
  final String id, name;
  final List<String>? titles;
  _FakeSource(this.id, this.name, this.titles);
  @override
  String get lang => 'pt-BR';
  @override
  Future<List<SearchResult>> search(String query) async => titles == null
      ? throw const FetchException('HTTP 403', blocked: true)
      : [
          for (final (i, t) in titles!.indexed)
            SearchResult('k$i', t, '', sourceId: id),
        ];
  @override
  Future<NovelInfo> novel(String key) => throw UnimplementedError();
  @override
  Future<List<ChapterRef>> chapters(String key, {String? afterUrl}) =>
      throw UnimplementedError();
  @override
  Future<ChapterContent> chapter(String url) => throw UnimplementedError();
  @override
  Future<Uint8List?> cover(String url) async => null;
}

/// Fonte de mentira que também lista (populares e recentes).
class _ListFake extends _FakeSource implements ListingSource {
  _ListFake(super.id, super.name, super.titles);
  @override
  Future<List<SearchResult>?> list(String kind) => search(kind);
}
