/// Everything that knows freewebnovel.com: parsing (pure functions) and
/// network.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;

import 'l10n.dart';
import 'models.dart';

const baseUrl = 'https://freewebnovel.com';
const userAgent =
    'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0 Mobile Safari/537.36';

/// Client used when none is passed. In the app it's the SiteClient: a plain
/// connection under the app's own name, and a real browser when the site
/// refuses that (it answers 403 to a connection that says it is Chrome and
/// isn't).
http.Client httpClient = http.Client();

/// Maximum the site's index endpoint accepts per page.
const _indexPageSize = 200;

String _abs(String href) => Uri.parse(baseUrl).resolve(href).toString();

final _slugRe = RegExp(r'/novel/([^/?#\s]+)');

String? slugFromInput(String text) =>
    RegExp(r'freewebnovel\.com/novel/([^/?#\s]+)').firstMatch(text)?.group(1);

// ----------------------------------------------------------------- parsing

/// The site only accepts one search every 3 seconds; when it refuses, it
/// returns the search page with this notice in place of the results.
class SearchThrottled extends FetchException {
  SearchThrottled()
    : super(t('the site asks for a few seconds between searches'));
}

List<SearchResult> parseSearch(String body) {
  final out = <SearchResult>[];
  final doc = html.parse(body);
  if (doc.querySelector('div.rank-empty')?.text.contains('wait') ?? false) {
    throw SearchThrottled();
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
    throw ParseException(t('novel page has no title or latest chapter'));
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

final _chapterNumber = RegExp(r'/chapter-(\d+)$');
final _lastOfRange = RegExp(r'C\.\d+\s*-\s*C\.(\d+)');

/// The whole chapter list worked out from the novel's own page, with no index
/// request. The page lists the first chapters and the newest ones and says how
/// many there are; on this site a chapter's link is its number
/// (`/novel/<slug>/chapter-N`), so the ones in between can be built. They get a
/// placeholder title until the index gives the real one.
///
/// Null when the page doesn't follow that pattern (a link that isn't its
/// number, a count that doesn't match): then the list has to be read.
List<ChapterRef>? sketchChapters(String body, String slug) {
  final doc = html.parse(body);
  String link(int n) => '$baseUrl/novel/$slug/chapter-$n';
  final titles = <int, String>{};

  // The first chapters, in order: each must be in its own place.
  final first = doc.querySelectorAll('#idData a[href]');
  for (final (i, a) in first.indexed) {
    if (_abs(a.attributes['href']!) != link(i + 1)) return null;
    titles[i + 1] = a.text.trim();
  }
  // The newest ones, by the number in their link.
  for (final a in doc.querySelectorAll('.m-newest1 a[href]')) {
    final url = _abs(a.attributes['href']!);
    final n = int.tryParse(_chapterNumber.firstMatch(url)?.group(1) ?? '');
    if (n == null || url != link(n)) return null;
    titles[n] = a.text.trim();
  }
  if (titles.isEmpty) return null;
  // How many there are: the page selector's last range ("C.41 - C.75"), or
  // what is listed when everything fits on one page.
  final ranges = doc.querySelectorAll('#indexselect option');
  final total = ranges.isEmpty
      ? first.length
      : int.tryParse(_lastOfRange.firstMatch(ranges.last.text)?.group(1) ?? '');
  // The newest chapter listed and the one the page announces must be the last.
  final newest = titles.keys.reduce((a, b) => a > b ? a : b);
  final announced = doc
      .querySelector('meta[property="og:novel:lastest_chapter_url"]')
      ?.attributes['content'];
  if (total == null || newest != total || announced != link(total)) {
    return null;
  }
  return [
    for (var n = 1; n <= total; n++)
      ChapterRef(titles[n] ?? 'Chapter $n', link(n)),
  ];
}

/// JSON response of `/novel/<slug>?ajax=chapters&page=N`.
IndexPage parseIndexJson(String body) {
  final Object? data;
  try {
    data = jsonDecode(body);
  } on FormatException {
    throw ParseException(t('chapter index is not JSON'));
  }
  if (data is! Map || data['code'] != 200 || data['html'] is! String) {
    throw ParseException(t('chapter index has an unexpected format'));
  }
  final chapters = [
    for (final a
        in html
            .parseFragment(data['html'] as String)
            .querySelectorAll('a[href]'))
      ChapterRef(a.text.trim(), _abs(a.attributes['href']!)),
  ];
  if (chapters.isEmpty) throw ParseException(t('chapter index is empty'));
  return IndexPage(chapters, int.tryParse('${data['totalPage']}') ?? 1);
}

ChapterContent parseChapter(String body) {
  final doc = html.parse(body);
  final article = doc.querySelector('div#article');
  final paragraphs = [
    for (final p in article?.querySelectorAll('p') ?? const [])
      if (p.text.trim().isNotEmpty) p.text.trim(),
  ];
  if (paragraphs.isEmpty) throw ParseException(t('chapter has no text'));
  final title =
      doc.querySelector('span.chapter')?.text.trim() ??
      article?.querySelector('h4')?.text.trim() ??
      '';
  // The site's chapter list has no dates; each chapter's page carries the
  // last-modified date in the structured data.
  final stamp = RegExp(r'"dateModified"\s*:\s*"([^"]+)"').firstMatch(body);
  return ChapterContent(
    title,
    paragraphs.join('\n\n'),
    date: stamp == null ? null : DateTime.tryParse(stamp.group(1)!),
  );
}

// ----------------------------------------------------------------- network

/// How long to wait before each new attempt after an HTTP 429. The tests
/// empty it.
var tooManyWaits = const [Duration(seconds: 2), Duration(seconds: 5)];

/// GET (or search POST, with [formKeyword]). Throws [FetchException] on any
/// network failure, status != 200 or Cloudflare challenge page.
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
    http.Response r;
    // The site answers 429 when requests come too close together (opening a
    // novel right after a list and its covers): wait a little and ask again.
    for (var attempt = 0; ; attempt++) {
      r =
          await (formKeyword == null
                  ? c.get(url, headers: headers)
                  : c.post(
                      url,
                      headers: headers,
                      body: {'keyword': formKeyword},
                    ))
              .timeout(const Duration(seconds: 20));
      if (r.statusCode != 429 || attempt >= tooManyWaits.length) break;
      await Future<void>.delayed(tooManyWaits[attempt]);
    }
    if (r.statusCode == 403 || r.statusCode == 503) {
      throw FetchException('HTTP ${r.statusCode}', blocked: true);
    }
    if (r.statusCode != 200) throw FetchException('HTTP ${r.statusCode}');
    final body = utf8.decode(r.bodyBytes, allowMalformed: true);
    // Don't use just "Just a moment": the phrase may appear in a chapter's
    // text.
    if (body.contains('<title>Just a moment') ||
        body.contains('cf-challenge')) {
      throw FetchException(
        t('site asked for verification (Cloudflare)'),
        blocked: true,
      );
    }
    return body;
  } on TimeoutException {
    throw FetchException(t('timed out'));
  } on SocketException catch (e) {
    throw FetchException(e.message);
  } on http.ClientException catch (e) {
    throw FetchException(e.message);
  }
}

/// If the site asks to wait (limit of one search every 3 s), waits
/// [retryAfter] and tries once more.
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

/// The last novel page fetched: the chapter list is worked out from the same
/// page right after, without asking for it again.
(String slug, String body)? _novelPage;

Future<String> _fetchNovelPage(String slug, http.Client? client) async {
  final body = await fetchHtml(
    Uri.parse('$baseUrl/novel/$slug'),
    client: client,
  );
  _novelPage = (slug, body);
  return body;
}

Future<NovelInfo> fetchNovel(String slug, {http.Client? client}) async =>
    parseNovel(await _fetchNovelPage(slug, client), slug);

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

/// The same list in pieces. The site's index gives 200 chapters per request
/// and limits how fast it can be asked, so a novel with thousands of chapters
/// takes a good while to read whole.
///
/// First comes the whole list worked out from the novel's page
/// ([sketchChapters]), when the page allows it: every chapter is there at once
/// and can be read. Then the index, which is what is true: it gives the real
/// titles and corrects any link the sketch got wrong. With the sketch on
/// screen there is no hurry, so the index is read slowly ([pace] between
/// pages) and the site's limit stays free for reading.
///
/// The index comes oldest page first, then from the newest back: without a
/// sketch that is what lets reading start and keeps the top of the list still.
Stream<ChapterPage> fetchChapterPages(
  String slug, {
  http.Client? client,
  Duration pace = const Duration(milliseconds: 1500),
}) async* {
  final page = _novelPage;
  final sketch = sketchChapters(
    page != null && page.$1 == slug
        ? page.$2
        : await _fetchNovelPage(slug, client),
    slug,
  );
  final total = sketch?.length;
  if (sketch != null) {
    yield (first: 1, chapters: sketch, guessed: true, total: total);
  }
  final first = await _fetchIndexPage(slug, 1, client);
  yield (first: 1, chapters: first.chapters, guessed: false, total: total);
  // Every page but the last is full, so a page's place gives its numbers.
  final size = first.chapters.length;
  for (var p = first.totalPage; p >= 2; p--) {
    if (sketch != null) await Future<void>.delayed(pace);
    yield (
      first: (p - 1) * size + 1,
      chapters: (await _fetchIndexPage(slug, p, client)).chapters,
      guessed: false,
      total: total,
    );
  }
}

/// Chapters after [lastKnownUrl], in order. Reads the index from the end to
/// the start and stops at the page containing the last known one.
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
  throw ParseException(t('last known chapter is no longer in the index'));
}

/// The site's lists (same markup as the search results).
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
