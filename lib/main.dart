import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'checker.dart';
import 'browser_client.dart';
import 'db.dart';
import 'freewebnovel.dart' show httpClient;
import 'library_page.dart';
import 'novel_page.dart';
import 'session.dart';

late final Db db;
final navigatorKey = GlobalKey<NavigatorState>();

/// Abre a tela da novel; se ela não existe mais (notificação antiga), não faz nada.
Future<void> openNovel(int novelId) async {
  if (await db.novel(novelId) == null) return;
  navigatorKey.currentState?.push(MaterialPageRoute<void>(builder: (_) => NovelPage(novelId: novelId)));
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  db = await Db.open();
  httpClient = BrowserClient(await customUserAgent(db));
  await initNotifications(openNovel);
  final launchId = await launchNovelId();
  runApp(const ShokoApp());
  unawaited(scheduleDaily());
  if (launchId != null) {
    WidgetsBinding.instance.addPostFrameCallback((_) => openNovel(launchId));
  }
}

class ShokoApp extends StatelessWidget {
  const ShokoApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Shoko',
        navigatorKey: navigatorKey,
        theme: ThemeData.dark(useMaterial3: true),
        home: const LibraryPage(),
      );
}
