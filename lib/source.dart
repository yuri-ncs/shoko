import 'dart:typed_data';

import 'models.dart';

/// De onde as obras vêm. Tudo o que o app precisa de um site passa por aqui:
/// nenhuma tela ou tarefa chama o site direto.
abstract class Source {
  /// Estável e único: "freewebnovel", "fulano/site-x".
  String get id;
  String get name;

  /// Idioma do conteúdo ("en", "pt-BR"…).
  String get lang;

  Future<List<SearchResult>> search(String query);

  /// [key] identifica a obra dentro da fonte (o "slug" no banco).
  Future<NovelInfo> novel(String key);

  /// Capítulos em ordem crescente. Com [afterUrl], só os posteriores a ele; se
  /// ele não existir mais na fonte, pode vir a lista inteira (o app ignora os
  /// que já tem).
  Future<List<ChapterRef>> chapters(String key, {String? afterUrl});

  Future<ChapterContent> chapter(String url);

  /// Bytes da capa, ou null se não der para buscar.
  Future<Uint8List?> cover(String url);
}

/// A obra é de uma fonte que não está mais instalada.
class SourceMissing implements Exception {
  final String sourceId;
  const SourceMissing(this.sourceId);
  @override
  String toString() => 'SourceMissing: $sourceId';
}

/// Listas que uma fonte pode oferecer além da busca.
const sourceLists = {'popular': 'Populares', 'latest': 'Recentes'};

/// Fonte que sabe listar obras sem busca. É opcional: o Explorar só mostra as
/// listas das fontes que implementam isto.
abstract interface class ListingSource {
  /// [kind] é uma chave de [sourceLists]. Null = a fonte não tem essa lista.
  Future<List<SearchResult>?> list(String kind);
}
