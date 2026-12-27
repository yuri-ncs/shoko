// ==ShokoSource==
// @id      freewebnovel
// @name    freewebnovel.com
// @lang    en
// @version 6
// @origin  https://freewebnovel.com
// ==/ShokoSource==
//
// The header above lets this file be installed on its own (Sources →
// Add source → pick a file). In a repository, shoko.json is what
// counts; keep the two in sync.
//
// freewebnovel.com as a Shoko source, and the example the guide
// (docs/sources.md) points to: it uses every part of the contract.
//
// The app ships with no source: this file is installed by whoever wants the
// site. It runs inside a page of the site itself (the first origin declared),
// so fetch() and DOMParser are the browser's and the requests are same-origin.
//
// What the app passes to the script: the search term, the novel key and URLs.
// What the script returns is checked by the app (types, size, URLs within
// the origins) and treated as text.
//
// The id is plain `freewebnovel` because that is the one the app's own code
// used when it carried this site: novels added back then keep working once
// this file is installed.

const BASE = 'https://freewebnovel.com';
const PAGE_SIZE = 200; // maximum the site index accepts per page

const abs = (href) => new URL(href, BASE).href;
const wait = (ms) => new Promise((ok) => setTimeout(ok, ms));

// The site answers 429 when requests come too close together (some fifteen in
// a row): wait a little and ask again, twice at most.
async function get(url, options) {
  for (let attempt = 0; ; attempt++) {
    const r = await fetch(url, options);
    if (r.ok) return r.text();
    if (r.status === 429 && attempt < 2) {
      await wait(attempt === 0 ? 2000 : 5000);
      continue;
    }
    throw new Error('HTTP ' + r.status);
  }
}

const html = (text) => new DOMParser().parseFromString(text, 'text/html');
const meta = (doc, name) =>
  (doc.querySelector(`meta[property="og:novel:${name}"]`)?.content || '').trim();
const novelUrl = (key) => `${BASE}/novel/${encodeURIComponent(key)}`;

// The novel page last fetched, by key: the chapter list is worked out from the
// same page right after, without asking for it again.
const pages = new Map();
async function novelPage(key) {
  const doc = html(await get(novelUrl(key)));
  pages.clear();
  pages.set(key, doc);
  return doc;
}

async function indexPage(key, page) {
  const url = `${novelUrl(key)}?ajax=chapters&page=${page}&pageSize=${PAGE_SIZE}`;
  const data = JSON.parse(await get(url, { headers: { 'X-Requested-With': 'XMLHttpRequest' } }));
  if (data.code !== 200 || typeof data.html !== 'string') {
    throw new Error('chapter index in an unexpected format');
  }
  const chapters = [...html(data.html).querySelectorAll('a[href]')].map((a) => ({
    title: a.textContent.trim(),
    url: abs(a.getAttribute('href')),
  }));
  if (chapters.length === 0) throw new Error('empty chapter index');
  return { chapters, totalPage: parseInt(data.totalPage, 10) || 1 };
}

// The whole chapter list worked out from the novel's own page, with no index
// request. The page lists the first chapters and the newest ones and says how
// many there are; on this site a chapter's link is its number
// (/novel/<key>/chapter-N), so the ones in between can be built. They get a
// placeholder title until the index gives the real one.
//
// Null when the page doesn't follow that pattern (a link that isn't its
// number, a count that doesn't match): then the list has to be read.
function sketch(doc, key) {
  const link = (n) => `${novelUrl(key)}/chapter-${n}`;
  const titles = new Map();
  // The first chapters, in order: each must be in its own place.
  const first = [...doc.querySelectorAll('#idData a[href]')];
  for (let i = 0; i < first.length; i++) {
    if (abs(first[i].getAttribute('href')) !== link(i + 1)) return null;
    titles.set(i + 1, first[i].textContent.trim());
  }
  // The newest ones, by the number in their link.
  for (const a of doc.querySelectorAll('.m-newest1 a[href]')) {
    const url = abs(a.getAttribute('href'));
    const n = parseInt(/\/chapter-(\d+)$/.exec(url)?.[1], 10);
    if (!n || url !== link(n)) return null;
    titles.set(n, a.textContent.trim());
  }
  if (titles.size === 0) return null;
  // How many there are: the page selector's last range ("C.41 - C.75"), or
  // what is listed when everything fits on one page.
  const ranges = [...doc.querySelectorAll('#indexselect option')];
  const total = ranges.length
    ? parseInt(/C\.\d+\s*-\s*C\.(\d+)/.exec(ranges.at(-1).textContent)?.[1], 10)
    : first.length;
  // The newest chapter listed and the one the page announces must be the last.
  const announced = meta(doc, 'lastest_chapter_url'); // "lastest": the site's spelling
  if (!total || Math.max(...titles.keys()) !== total || !announced || abs(announced) !== link(total)) {
    return null;
  }
  return Array.from({ length: total }, (_, i) => ({
    title: titles.get(i + 1) || 'Chapter ' + (i + 1),
    url: link(i + 1),
  }));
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

// What chapterPage() learned about a novel in its first step, by key.
const lists = new Map();

async function catalog(sort, page) {
  const base = BASE + '/sort/' + sort;
  const doc = html(await get(page > 1 ? base + '/' + page : base));
  const results = rows(doc);
  // Older versions of Shoko call without a page and expect an array.
  if (page == null) return results;
  const next = base + '/' + (page + 1);
  const hasMore = [...doc.querySelectorAll('a[href]')]
    .some(a => abs(a.getAttribute('href')) === next);
  return {results, hasMore};
}

registerSource({
  popular: page => catalog('most-popular', page),
  latest: page => catalog('latest-release', page),

  // Optional: the key of the novel a pasted address is about, or null. Lets
  // the reader add a novel by pasting the link to its page (or to a chapter).
  fromUrl(url) {
    return /^https:\/\/freewebnovel\.com\/novel\/([^/?#\s]+)/.exec(url)?.[1] || null;
  },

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
      await wait(3500);
      doc = await post();
      if (throttled(doc)) throw new Error('the site asks for a few seconds between searches');
    }
    return rows(doc);
  },

  // -> { title, coverUrl, latestChapterUrl, author, status, synopsis, url }
  async novel(key) {
    const doc = await novelPage(key);
    const title = doc.querySelector('h1.tit')?.textContent.trim();
    const latest = meta(doc, 'lastest_chapter_url');
    if (!title || !latest) throw new Error('novel page without a title or latest chapter');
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
      url: novelUrl(key), // optional: without it the app hides the novel's link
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

  // Optional: the same list in pieces, so the app shows the novel while the
  // list arrives. The index gives 200 chapters per request and the site
  // limits how fast it can be asked: a novel with thousands of chapters takes
  // a good while to read whole.
  //
  // Step 1 is the whole list worked out from the novel's page (see `sketch`),
  // marked `guessed`: every chapter is there at once and can be read, and the
  // app shows the exact count. The steps after it are the index, which is
  // what is true: the real titles, and the right link where the sketch got one
  // wrong. With the sketch on screen there is no hurry, so the index is read
  // slowly and the site's limit stays free for reading.
  //
  // Without a sketch (a page that doesn't follow the pattern) the steps are
  // just the index: its first page, then from the newest back.
  // -> { steps, first, total, guessed, chapters: [{ title, url }] ascending }
  async chapterPage(key, step) {
    let list = step === 1 ? null : lists.get(key);
    if (!list) {
      const guess = sketch(pages.get(key) || (await novelPage(key)), key);
      list = guess
        ? { guess, total: guess.length, pages: Math.ceil(guess.length / PAGE_SIZE) }
        : { guess: null, first: await indexPage(key, 1) };
      if (!guess) list.pages = list.first.totalPage;
      lists.clear();
      lists.set(key, list);
    }
    const steps = list.pages + (list.guess ? 1 : 0);
    if (list.guess && step === 1) {
      return { steps, first: 1, total: list.total, guessed: true, chapters: list.guess };
    }
    // Which index page this step is: the first one, then from the last back.
    const turn = step - (list.guess ? 1 : 0);
    const p = turn === 1 ? 1 : list.pages - (turn - 2);
    if (list.guess && turn > 1) await wait(1500);
    const page = !list.guess && p === 1 ? list.first : await indexPage(key, p);
    return { steps, first: (p - 1) * PAGE_SIZE + 1, total: list.total, chapters: page.chapters };
  },

  // -> { title, text, date } with paragraphs separated by a blank line
  async chapter(url) {
    const doc = html(await get(url));
    const article = doc.querySelector('div#article');
    const paragraphs = [...(article?.querySelectorAll('p') || [])]
      .map((p) => p.textContent.trim())
      .filter(Boolean);
    if (paragraphs.length === 0) throw new Error('chapter without text');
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
