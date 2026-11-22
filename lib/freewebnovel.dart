/// Tudo que conhece o freewebnovel.com: extração (funções puras) e rede.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;

import 'models.dart';

const baseUrl = 'https://freewebnovel.com';
const userAgent =
    'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0 Mobile Safari/537.36';

/// Cliente usado quando nenhum é passado. No app é o BrowserClient: o site
/// responde 403 à conexão TLS do dart:io, mas atende um navegador de verdade.
http.Client httpClient = http.Client();

/// Máximo que o endpoint de índice do site aceita por página.
const _indexPageSize = 200;

String _abs(String href) => Uri.parse(baseUrl).resolve(href).toString();

final _slugRe = RegExp(r'/novel/([^/?#\s]+)');

String? slugFromInput(String text) =>
    RegExp(r'freewebnovel\.com/novel/([^/?#\s]+)').firstMatch(text)?.group(1);

// ---------------------------------------------------------------- extração

/// O site só aceita uma busca a cada 3 segundos; quando recusa, devolve a
/// página de busca com este aviso no lugar dos resultados.
class SearchThrottled extends FetchException {
  const SearchThrottled()
    : super('o site pede alguns segundos entre uma busca e outra');
}

List<SearchResult> parseSearch(String body) {
  final out = <SearchResult>[];
  final doc = html.parse(body);
  if (doc.querySelector('div.rank-empty')?.text.contains('wait') ?? false) {
    throw const SearchThrottled();
  }
  for (final row in doc.querySelectorAll('div.li-row')) {
    final a = row.querySelector('h3.tit a');
    final slug = _slugRe.firstMatch(a?.attributes['href'] ?? '')?.group(1);
    final title = a?.text.trim() ?? '';
    if (slug == null || title.isEmpty) continue;
    final cover = row.querySelector('div.pic img')?.attributes['src'];
    out.add(SearchResult(slug, title, cover == null ? '' : _abs(cover)));
  }
  return out;
}

NovelInfo parseNovel(String body, String slug) {
  final doc = html.parse(body);
  final title = doc.querySelector('h1.tit')?.text.trim() ?? '';
  final latest = doc
      .querySelector('meta[property="og:novel:lastest_chapter_url"]')
      ?.attributes['content'];
  if (title.isEmpty || latest == null || latest.isEmpty) {
    throw const ParseException('página da novel sem título ou último capítulo');
  }
  final cover = doc.querySelector('div.pic img')?.attributes['src'];
  String meta(String name) =>
      doc
          .querySelector('meta[property="og:novel:$name"]')
          ?.attributes['content']
          ?.trim() ??
      '';
  return NovelInfo(
    slug,
    title,
    cover == null ? '' : _abs(cover),
    _abs(latest),
    url: '$baseUrl/novel/$slug',
    author: meta('author'),
    status: meta('status'),
    synopsis: doc
        .querySelectorAll('div.m-desc div.inner p')
        .map((p) => p.text.trim())
        .where((t) => t.isNotEmpty)
        .join('\n\n'),
  );
}

/// Resposta JSON de `/novel/<slug>?ajax=chapters&page=N`.
IndexPage parseIndexJson(String body) {
  final Object? data;
  try {
    data = jsonDecode(body);
  } on FormatException {
    throw const ParseException('índice de capítulos não é JSON');
  }
  if (data is! Map || data['code'] != 200 || data['html'] is! String) {
    throw const ParseException('índice de capítulos com formato inesperado');
  }
  final chapters = [
    for (final a
        in html
            .parseFragment(data['html'] as String)
            .querySelectorAll('a[href]'))
      ChapterRef(a.text.trim(), _abs(a.attributes['href']!)),
  ];
  if (chapters.isEmpty) throw const ParseException('índice de capítulos vazio');
  return IndexPage(chapters, int.tryParse('${data['totalPage']}') ?? 1);
}

ChapterContent parseChapter(String body) {
  final doc = html.parse(body);
  final article = doc.querySelector('div#article');
  final paragraphs = [
    for (final p in article?.querySelectorAll('p') ?? const [])
      if (p.text.trim().isNotEmpty) p.text.trim(),
  ];
  if (paragraphs.isEmpty) throw const ParseException('capítulo sem texto');
  final title =
      doc.querySelector('span.chapter')?.text.trim() ??
      article?.querySelector('h4')?.text.trim() ??
      '';
  // A lista de capítulos do site não tem datas; a página de cada um traz a
  // da última alteração nos dados estruturados.
  final stamp = RegExp(r'"dateModified"\s*:\s*"([^"]+)"').firstMatch(body);
  return ChapterContent(
    title,
    paragraphs.join('\n\n'),
    date: stamp == null ? null : DateTime.tryParse(stamp.group(1)!),
  );
}

// -------------------------------------------------------------------- rede

/// GET (ou POST de busca, com [formKeyword]). Lança [FetchException] em
/// qualquer falha de rede, status != 200 ou página de desafio do Cloudflare.
Future<String> fetchHtml(
  Uri url, {
  String? formKeyword,
  bool ajax = false,
  http.Client? client,
}) async {
  final c = client ?? httpClient;
  final headers = {
    'User-Agent': userAgent,
    if (ajax) 'X-Requested-With': 'XMLHttpRequest',
  };
  try {
    final r =
        await (formKeyword == null
                ? c.get(url, headers: headers)
                : c.post(url, headers: headers, body: {'keyword': formKeyword}))
            .timeout(const Duration(seconds: 20));
    if (r.statusCode == 403 || r.statusCode == 503) {
      throw FetchException('HTTP ${r.statusCode}', blocked: true);
    }
    if (r.statusCode != 200) throw FetchException('HTTP ${r.statusCode}');
    final body = utf8.decode(r.bodyBytes, allowMalformed: true);
    // Não usar só "Just a moment": a frase pode aparecer no texto de um capítulo.
    if (body.contains('<title>Just a moment') ||
        body.contains('cf-challenge')) {
      throw const FetchException(
        'site pediu verificação (Cloudflare)',
        blocked: true,
      );
    }
    return body;
  } on TimeoutException {
    throw const FetchException('tempo esgotado');
  } on SocketException catch (e) {
    throw FetchException(e.message);
  } on http.ClientException catch (e) {
    throw FetchException(e.message);
  }
}

/// Se o site pedir para esperar (limite de uma busca a cada 3 s), espera
/// [retryAfter] e tenta mais uma vez.
Future<List<SearchResult>> search(
  String keyword, {
  http.Client? client,
  Duration retryAfter = const Duration(milliseconds: 3500),
}) async {
  Future<List<SearchResult>> once() async => parseSearch(
    await fetchHtml(
      Uri.parse('$baseUrl/search'),
      formKeyword: keyword,
      client: client,
    ),
  );
  try {
    return await once();
  } on SearchThrottled {
    await Future<void>.delayed(retryAfter);
    return once();
  }
}

Future<NovelInfo> fetchNovel(String slug, {http.Client? client}) async =>
    parseNovel(
      await fetchHtml(Uri.parse('$baseUrl/novel/$slug'), client: client),
      slug,
    );

Future<ChapterContent> fetchChapter(String url, {http.Client? client}) async =>
    parseChapter(await fetchHtml(Uri.parse(url), client: client));

Future<IndexPage> _fetchIndexPage(
  String slug,
  int page,
  http.Client? client,
) async {
  final url = Uri.parse('$baseUrl/novel/$slug').replace(
    queryParameters: {
      'ajax': 'chapters',
      'page': '$page',
      'pageSize': '$_indexPageSize',
    },
  );
  return parseIndexJson(await fetchHtml(url, ajax: true, client: client));
}

Future<List<ChapterRef>> fetchAllChapters(
  String slug, {
  http.Client? client,
}) async {
  final first = await _fetchIndexPage(slug, 1, client);
  return [
    ...first.chapters,
    for (var p = 2; p <= first.totalPage; p++)
      ...(await _fetchIndexPage(slug, p, client)).chapters,
  ];
}

/// Capítulos posteriores a [lastKnownUrl], em ordem. Lê o índice do fim para
/// o começo e para na página que contém o último conhecido.
Future<List<ChapterRef>> fetchNewChapters(
  String slug,
  String lastKnownUrl, {
  http.Client? client,
}) async {
  final first = await _fetchIndexPage(slug, 1, client);
  final after = <ChapterRef>[];
  for (var p = first.totalPage; p >= 1; p--) {
    final chapters = p == 1
        ? first.chapters
        : (await _fetchIndexPage(slug, p, client)).chapters;
    final i = chapters.indexWhere((c) => c.url == lastKnownUrl);
    if (i >= 0) return [...chapters.sublist(i + 1), ...after];
    after.insertAll(0, chapters);
  }
  throw const ParseException(
    'último capítulo conhecido não está mais no índice',
  );
}

/// Listas do site (mesma marcação dos resultados da busca).
const _listPaths = {
  'popular': '/sort/most-popular',
  'latest': '/sort/latest-release',
};

Future<List<SearchResult>?> fetchList(
  String kind, {
  http.Client? client,
}) async {
  final path = _listPaths[kind];
  if (path == null) return null;
  return parseSearch(
    await fetchHtml(Uri.parse('$baseUrl$path'), client: client),
  );
}
