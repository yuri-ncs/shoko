import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shoko/db.dart';
import 'package:shoko/explore_page.dart';
import 'package:shoko/main.dart' as app;
import 'package:shoko/models.dart';
import 'package:shoko/script_source.dart';
import 'package:shoko/shell.dart';
import 'package:shoko/source.dart';
import 'package:shoko/source_tile.dart';
import 'package:shoko/sources.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Site implements Source, ListingSource, LinkSource {
  @override
  final String name;
  _Site(this.name);
  @override
  String get id => 'test/$name';
  @override
  String get lang => 'en';
  @override
  List<String> get origins => ['https://example.org'];
  final calls = <String>[];
  @override
  Future<Uint8List?> cover(String url) async {
    calls.add(url);
    throw StateError('Offline');
  }

  @override
  Future<CatalogPage> list(String kind, {int page = 1}) async {
    calls.add(kind);
    return (
      results: [SearchResult('book', '$name $kind', '', sourceId: id)],
      hasMore: false,
    );
  }

  @override
  Future<List<SearchResult>> search(String query) async {
    calls.add(query);
    return [];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MangaNato extends _Site {
  _MangaNato() : super('MangaNato');
  @override
  List<String> get origins => ['https://www.manganato.gg'];

  @override
  Future<Uint8List?> cover(String url) async {
    calls.add(url);
    if (url.endsWith('/favicon.ico')) return Uint8List(0);
    if (url == '${origins.first}/') {
      return utf8.encode(
        '<head>'
        '<link rel="icon" href="https://unlisted.example/a.png">'
        '<link rel="shortcut icon" href="/images/favicon-manganato.webp" type="image/x-icon">'
        '</head>',
      );
    }
    return null;
  }
}

class _Challenge extends ScriptRunner {
  bool blocked = true;

  @override
  Future<Object?> call(String op, List<Object?> args) async {
    if (op == 'cover') return null;
    if (op == 'popular' && blocked) {
      throw const ScriptError('Site check', blocked: true);
    }
    return [];
  }
}

class _CatalogRunner extends ScriptRunner {
  final calls = <String>[];
  bool failNext = true;
  @override
  Future<Object?> call(String op, List<Object?> args) async {
    final page = args.isEmpty ? 1 : args.single as int;
    calls.add('$op $page');
    if (page == 2 && failNext) {
      failNext = false;
      throw const ScriptError('Offline');
    }
    return {
      'results': [
        for (int i = page == 1 ? 1 : 15; i <= (page == 1 ? 15 : 26); i++)
          {'key': 'book-$i', 'title': '$op book $i'},
      ],
      'hasMore': page == 1,
    };
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  setUpAll(() async {
    app.db = await Db.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfiNoIsolate,
    );
  });
  testWidgets('Latest appends near the end, retries and drops duplicates', (
    tester,
  ) async {
    final runner = _CatalogRunner();
    final site = ScriptSource(
      const SourceRow(
        id: 'test/catalog',
        name: 'Catalog',
        lang: 'en',
        origins: ['https://example.org'],
        version: 1,
      ),
      runner,
    );
    sourceRegistry.set([site], {site.id});
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ExplorePage(sourceId: site.id)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Latest'));
    await tester.pumpAndSettle();
    expect(find.text('latest book 1'), findsOneWidget);
    expect(runner.calls, ['popular 1', 'latest 1']);
    Future<void> end() async {
      await tester.drag(find.byType(ListView), const Offset(0, -1900));
      await tester.pumpAndSettle();
    }

    await end();
    expect(find.text('latest book 15'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('latest book 15'), findsOneWidget);
    await end();
    expect(find.text('latest book 26'), findsOneWidget);
    expect(runner.calls, ['popular 1', 'latest 1', 'latest 2', 'latest 2']);
    await tester.runAsync(() => GoogleFonts.pendingFonts());
    await tester.pumpAndSettle();
  });
  testWidgets(
    'MangaNato declares a WebP icon instead of a usable favicon.ico',
    (tester) async {
      final site = _MangaNato();
      shellTab.value = 2;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SourceTile(source: site, onTap: () {}),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(site.calls, [
        'https://www.manganato.gg/favicon.ico',
        'https://www.manganato.gg/',
        'https://www.manganato.gg/images/favicon-manganato.webp',
      ]);
    },
  );

  testWidgets('Explore only loads the chosen catalog and scopes its search', (
    tester,
  ) async {
    final a = _Site('Novel Valley'),
        b = _Site('MangaBay'),
        disabled = _Site('Hidden');
    sourceRegistry.set([a, b, disabled], {a.id, b.id});
    shellTab.value = 1;
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: ExplorePage())),
    );
    await tester.pumpAndSettle();
    expect(a.calls, isEmpty);
    shellTab.value = 2;
    await tester.pumpAndSettle();
    expect(find.text('NV'), findsOneWidget);
    expect(find.text('MB'), findsOneWidget);
    expect(find.text(disabled.name), findsNothing);
    expect(disabled.calls, isEmpty);
    expect(a.calls, ['https://example.org/favicon.ico']);
    expect(b.calls, a.calls);
    await tester.tap(find.text(a.name));
    await tester.pumpAndSettle();
    expect(find.text('Novel Valley popular'), findsOneWidget);
    await tester.tap(find.text('Latest'));
    await tester.pumpAndSettle();
    expect(find.text('Novel Valley latest'), findsOneWidget);
    Future<void> search(String query) async {
      await tester.enterText(find.byType(TextField), query);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
    }

    await search('river');
    expect(a.calls.skip(1), ['popular', 'latest', 'river']);
    expect(b.calls.length, 1);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await search('sky');
    expect(a.calls.last, 'sky');
    expect(b.calls.last, 'sky');
    await tester.runAsync(() => GoogleFonts.pendingFonts());
    await tester.pumpAndSettle();
    expect(disabled.calls, isEmpty);
  });

  testWidgets('a site check stays visible until the blocked catalog succeeds', (
    tester,
  ) async {
    final runner = _Challenge();
    final site = ScriptSource(
      const SourceRow(
        id: 'test/manga',
        name: 'MangaBay',
        lang: 'en',
        origins: ['https://example.org'],
        version: 1,
      ),
      runner,
      kind: 'manga',
    );
    sourceRegistry.set([site], {site.id});
    shellTab.value = 2;
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: ExplorePage())),
    );
    await tester.pumpAndSettle();
    expect(find.text('Verification required'), findsNothing);
    await tester.tap(find.text(site.name));
    await tester.pumpAndSettle();
    expect(find.text('Verify'), findsOneWidget);
    expect(find.byTooltip('Open in browser'), findsOneWidget);
    await tester.tap(find.text('Latest'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Verification required'), findsOneWidget);
    runner.blocked = false;
    await tester.tap(find.text(site.name));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Open in browser'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.runAsync(() => GoogleFonts.pendingFonts());
    await tester.pumpAndSettle();
    expect(find.text('Verification required'), findsNothing);
  });
}
