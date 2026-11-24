// ==ShokoSource==
// @id      exemplo/freewebnovel
// @name    freewebnovel (script de exemplo)
// @lang    en
// @version 4
// @origin  https://freewebnovel.com
// ==/ShokoSource==
//
// The header above lets this file be installed on its own (Fontes →
// Adicionar fonte → choose a file). In a repository, shoko.json is what
// counts; keep the two in sync.
//
// Shoko example source: freewebnovel.com written as a script.
//
// The app already ships this site built in; this file exists to show the
// contract of a source and to test installation from a repository. It runs
// inside a page of the site itself (the first origin declared in
// shoko.json), so fetch() and DOMParser are the browser's and the requests
// are same-origin.
//
// What the app passes to the script: the search term, the novel key and URLs.
// What the script returns is checked by the app (types, size, URLs within
// the origins) and treated as text.

const BASE = 'https://freewebnovel.com';
const PAGE_SIZE = 200; // maximum the site index accepts per page

const abs = (href) => new URL(href, BASE).href;

async function get(url, options) {
  const r = await fetch(url, options);
  if (!r.ok) throw new Error('HTTP ' + r.status);
  return r.text();
}

const html = (text) => new DOMParser().parseFromString(text, 'text/html');
const meta = (doc, name) =>
  (doc.querySelector(`meta[property="og:novel:${name}"]`)?.content || '').trim();

async function indexPage(key, page) {
  const url = `${BASE}/novel/${encodeURIComponent(key)}?ajax=chapters&page=${page}&pageSize=${PAGE_SIZE}`;
  const data = JSON.parse(await get(url, { headers: { 'X-Requested-With': 'XMLHttpRequest' } }));
  if (data.code !== 200 || typeof data.html !== 'string') {
    throw new Error('índice de capítulos com formato inesperado');
  }
  const chapters = [...html(data.html).querySelectorAll('a[href]')].map((a) => ({
    title: a.textContent.trim(),
    url: abs(a.getAttribute('href')),
  }));
  if (chapters.length === 0) throw new Error('índice de capítulos vazio');
  return { chapters, totalPage: parseInt(data.totalPage, 10) || 1 };
}

// Reads the rows of a site list page (search, popular, latest).
function rows(doc) {
  const out = [];
  for (const row of doc.querySelectorAll('div.li-row')) {
    const a = row.querySelector('h3.tit a');
    const key = /\/novel\/([^/?#\s]+)/.exec(a?.getAttribute('href') || '')?.[1];
    const title = a?.textContent.trim();
    if (!key || !title) continue;
    const cover = row.querySelector('div.pic img')?.getAttribute('src');
    out.push({ key, title, coverUrl: cover ? abs(cover) : '' });
  }
  return out;
}

registerSource({
  // Optional: lists for Explorar. Same format as search.
  async popular() { return rows(html(await get(`${BASE}/sort/most-popular`))); },
  async latest() { return rows(html(await get(`${BASE}/sort/latest-release`))); },

  // -> [{ key, title, coverUrl }]
  async search(query) {
    const post = async () => html(await get(`${BASE}/search`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: 'keyword=' + encodeURIComponent(query),
    }));
    // The site only accepts one search every 3 s; when it refuses, it sends a
    // notice in place of the results. Wait and try once more.
    const throttled = (d) => /wait/i.test(d.querySelector('div.rank-empty')?.textContent || '');
    let doc = await post();
    if (throttled(doc)) {
      await new Promise((ok) => setTimeout(ok, 3500));
      doc = await post();
      if (throttled(doc)) throw new Error('o site pede alguns segundos entre uma busca e outra');
    }
    return rows(doc);
  },

  // -> { title, coverUrl, latestChapterUrl, author, status, synopsis, url }
  async novel(key) {
    const url = `${BASE}/novel/${encodeURIComponent(key)}`;
    const doc = html(await get(url));
    const title = doc.querySelector('h1.tit')?.textContent.trim();
    const latest = meta(doc, 'lastest_chapter_url'); // "lastest": that is how the site spells it
    if (!title || !latest) throw new Error('página da obra sem título ou último capítulo');
    const cover = doc.querySelector('div.pic img')?.getAttribute('src');
    return {
      title,
      coverUrl: cover ? abs(cover) : '',
      latestChapterUrl: abs(latest),
      author: meta(doc, 'author'),
      status: meta(doc, 'status'),
      synopsis: [...doc.querySelectorAll('div.m-desc div.inner p')]
        .map((p) => p.textContent.trim())
        .filter(Boolean)
        .join('\n\n'),
      url, // optional: without it the app hides "Copiar link"
    };
  },

  // -> [{ title, url }] in ascending order. With afterUrl, only the later ones;
  // if afterUrl no longer exists, return everything (the app ignores those it has).
  async chapters(key, afterUrl) {
    const first = await indexPage(key, 1);
    if (!afterUrl) {
      const all = [...first.chapters];
      for (let p = 2; p <= first.totalPage; p++) {
        all.push(...(await indexPage(key, p)).chapters);
      }
      return all;
    }
    // From the end to the start, stopping at the page with the last known one.
    let after = [];
    for (let p = first.totalPage; p >= 1; p--) {
      const chapters = p === 1 ? first.chapters : (await indexPage(key, p)).chapters;
      const i = chapters.findIndex((c) => c.url === afterUrl);
      if (i >= 0) return [...chapters.slice(i + 1), ...after];
      after = [...chapters, ...after];
    }
    return after;
  },

  // -> { title, text, date } with paragraphs separated by a blank line
  async chapter(url) {
    const doc = html(await get(url));
    const article = doc.querySelector('div#article');
    const paragraphs = [...(article?.querySelectorAll('p') || [])]
      .map((p) => p.textContent.trim())
      .filter(Boolean);
    if (paragraphs.length === 0) throw new Error('capítulo sem texto');
    const title =
      doc.querySelector('span.chapter')?.textContent.trim() ||
      article.querySelector('h4')?.textContent.trim() ||
      '';
    // Optional: when the chapter came out. This site only tells on each
    // chapter's page, so the list (chapters) has no `date`.
    const date = /"dateModified"\s*:\s*"([^"]+)"/.exec(doc.documentElement.innerHTML)?.[1];
    return { title, text: paragraphs.join('\n\n'), date };
  },
});
