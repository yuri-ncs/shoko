import 'pt_core.dart';
import 'pt_library.dart';
import 'pt_manga.dart';
import 'pt_settings.dart';
import 'pt_sources.dart';

/// Portuguese (Brazil) texts, keyed by the English text used in the code.
final Map<String, String> pt = {
  ...ptCore,
  ...ptSettings,
  ...ptLibrary,
  ...ptManga,
  ...ptSources,
  'Reading': 'Lendo',
  'Planned': 'Planejo',
  'Finished': 'Concluídos',
  'ERROR': 'ERRO',
  'WARNING': 'AVISO',
  'Amber': 'Âmbar',
  'Blue': 'Azul',
  'Lavender': 'Lavanda',
  'Follow the device': 'Seguir o aparelho',
  'Coming soon': 'Em breve',
  'App language': 'Idioma do app',
  'This changes the app menus and texts. Novel translation lives in the reader itself.':
      'Isto muda menus e textos do app. A tradução de novels fica no próprio leitor.',
};
