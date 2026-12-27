// ==ShokoSource==
// @id      shoko/ranobes
// @name    Ranobes
// @lang    en
// @version 6
// @origin  https://ranobes.top
// ==/ShokoSource==
//
// Ranobes source for Shoko. This file installs on its own (Sources →
// Add source → pick a file from the device).
//
// The site has one domain per language with the same structure: ranobes.top
// (English) and ranobes.com (Russian). The script uses the domain it runs on,
// so for Russian just change @origin, @lang and @id in the header.
//
// Site structure:
//   novel     /novels/<id>-<slug>.html   (on the Russian one: /ranobe/…)
//   chapters  /chapters/<id>/page/<n>/   list as JSON inside the page; <id> is
//             the number the novel's address starts with
//   chapter   /<slug>-<id>/<chapter>.html

const BASE = location.origin;
// The novels folder changes with the domain language.
const SECTION = location.hostname.endsWith('.com') ? 'ranobe' : 'novels';
const abs = (href) => new URL(href, BASE).href;

const wait = (ms) => new Promise((ok) => setTimeout(ok, ms));

// The site limits how fast it can be asked. Measured on ranobes.top: after
// about five requests in a row it answers 429 until the pace drops to one
// every couple of seconds, and if the 429s keep coming it closes the door for
// a minute (503 with `Retry-After: 60` and a "Just a moment" page). So every
// request waits its turn here, at a pace that stays under that, and a 429
// makes everything slow down instead of insisting.
//
// A long chapter list is hundreds of requests. Those are `background`: they
// leave one turn free, so opening a chapter or searching meanwhile doesn't
// wait behind them.
const BURST = 3, EVERY = 3000;
let turns = BURST, filledAt = Date.now();
async function turn(background) {
  for (;;) {
    const now = Date.now();
    const gained = Math.floor((now - filledAt) / EVERY);
    if (gained > 0) {
      turns = Math.min(BURST, turns + gained);
      filledAt = turns === BURST ? now : filledAt + gained * EVERY;
    }
    if (turns > (background ? 1 : 0)) {
      turns--;
      return;
    }
    await wait(Math.max(50, EVERY - (now - filledAt)));
  }
}

async function get(url, { background = false } = {}) {
  for (let attempt = 0; ; attempt++) {
    await turn(background);
    const r = await fetch(url);
    if (r.ok) return r.text();
    // 429 is the limit above (its page also says "Just a moment"). Ask again
    // only once, after a good while and with no turns left: the next 429s are
    // what gets the door closed.
    if (r.status === 429 && attempt < 1) {
      turns = 0;
      filledAt = Date.now() + 8000;
      await wait(8000);
      continue;
    }
    if (r.status === 503 || r.status === 403) {
      const body = await r.text().catch(() => '');
      // A captcha comes with `Retry-After` too, but waiting never solves it.
      const captcha = /captcha/i.test(body);
      // The door closed for a while: the site says for how long.
      const pause = parseInt(r.headers.get('retry-after'), 10);
      if (pause > 0 && !captcha) throw new Error(`the site asked to wait ${pause} s before asking again`);
      // "Checking your browser": only solved by actually opening the site.
      // The error flagged `blocked` makes the app offer the verification screen.
      if (captcha || /Just a moment|Checking your browser|Проверяем браузер|Одну минуту|One moment/i.test(body)) {
        throw Object.assign(new Error('the site asked for a browser check'), { blocked: true });
      }
    }
    throw new Error(r.status === 429 ? 'the site is limiting requests (429); try again in a minute' : 'HTTP ' + r.status);
  }
}
const dom = async (url) => new DOMParser().parseFromString(await get(url), 'text/html');

// Only the element's own text, without its children's (the h1 carries a subtitle).
const ownText = (el) =>
  [...(el?.childNodes || [])]
    .filter((n) => n.nodeType === 3)
    .map((n) => n.textContent)
    .join(' ')
    .replace(/\s+/g, ' ')
    .trim();

// The novel key is its path without ".html": "novels/123-novel-name".
const keyOf = (href) => /\/((?:novels|ranobe)\/\d+-[^/.?#]+)\.html/.exec(href || '')?.[1];
const novelUrl = (key) => `${BASE}/${key}.html`;

const bgImage = (el) => /url\(["']?([^"')]+)/.exec(el?.getAttribute('style') || '')?.[1];

// Rows of the list pages (search and catalog) and of the ranking.
function rows(doc) {
  const out = [];
  for (const item of doc.querySelectorAll('.short-cont, article.rank-story')) {
    const a = item.querySelector('h2.title a');
    const key = keyOf(a?.getAttribute('href'));
    const title = a?.textContent.replace(/\s+/g, ' ').trim();
    if (!key || !title) continue;
    const cover =
      bgImage(item.querySelector('figure.cover')) ||
      item.querySelector('figure img')?.getAttribute('src');
    out.push({ key, title, coverUrl: cover ? abs(cover) : '' });
  }
  return out;
}

async function catalog(section, page) {
  const base = BASE + '/' + section + '/';
  const doc = await dom(page > 1 ? base + 'page/' + page + '/' : base);
  const results = rows(doc);
  if (page == null) return results;
  const next = base + 'page/' + (page + 1);
  const hasMore = [...doc.querySelectorAll('a[href*="/page/"]')]
    .some(a => abs(a.getAttribute('href')).replace(/\/$/, '') === next);
  return {results, hasMore};
}

// One page of the chapter index. The site delivers the list ready-made as
// JSON inside the page (a <script id="chapters-data">; older pages assign it to
// `window.__DATA__` directly), newest to oldest, about 25 per page. Along
// with the chapters it says how many pages and chapters the novel has, and the
// number of the oldest chapter on this page.
function indexData(html, where) {
  let data;
  try {
    const tag = new DOMParser().parseFromString(html, 'text/html').getElementById('chapters-data');
    const old = /window\.__DATA__\s*=\s*(\{[\s\S]*?\})\s*;?\s*<\/script>/.exec(html);
    data = JSON.parse(tag ? tag.textContent : old[1]);
  } catch (e) {
    throw new Error('chapter index without data (' + where + ')');
  }
  if (!Array.isArray(data.chapters)) throw new Error('chapter index in an unexpected format');
  const number = (v) => (Number.isInteger(+v) && +v > 0 ? +v : null);
  return {
    pages: number(data.pages_count) || 1,
    total: number(data.count_all),
    // Number (1 = the novel's first) of the oldest chapter on this page.
    from: number(data.toc_from),
    chapters: data.chapters.map((c) => ({
      title: String(c.title || '').trim(),
      url: abs(c.link),
      // "2026-11-18 05:19:30" -> ISO; the app shows the date in the list.
      date: c.date ? String(c.date).replace(' ', 'T') : undefined,
    })),
  };
}

// Address of a novel's index. Normally /chapters/<id>/; if the domain uses
// another format, take the link the novel page carries.
async function indexBase(key) {
  const id = /\/(\d+)-/.exec('/' + key)?.[1];
  const direct = `${BASE}/chapters/${id}/`;
  await turn(false);
  const r = await fetch(direct);
  if (r.ok) {
    const html = await r.text();
    if (html.includes('__DATA__')) return { base: direct, first: html };
  }
  const link = (await dom(novelUrl(key))).querySelector('a[href*="/chapters/"]')?.getAttribute('href');
  if (!link) throw new Error("could not find the novel's chapter index");
  const base = abs(link).replace(/(\/chapters\/[^/]+\/).*/, '$1');
  return { base, first: await get(base) };
}

// What chapterPage() learned about a novel's index, by key: the page lives
// on between the app's calls, so the steps after the first don't ask again.
const indexes = new Map();

registerSource({
  // -> [{ key, title, coverUrl }]
  async search(query) {
    try {
      return rows(await dom(`${BASE}/search/${encodeURIComponent(query)}/`));
    } catch (e) {
      // Nothing found: the site answers 404, with a page saying "found 0".
      if (/HTTP 404/.test(String(e))) return [];
      throw e;
    }
  },

  // Optional: lists for Explore.
  popular: page => catalog('ranking', page),
  latest: page => catalog(SECTION, page),

  // -> { title, coverUrl, latestChapterUrl, author, status, synopsis, url }
  async novel(key) {
    const url = novelUrl(key);
    const doc = await dom(url);
    const title = ownText(doc.querySelector('h1.title')) || ownText(doc.querySelector('h1'));
    const latest = doc.querySelector('.chapters-scroll-list a.chapter-item')?.getAttribute('href');
    if (!title) throw new Error('novel page without a title');
    if (!latest) throw new Error('this novel has no chapters yet');
    const cover =
      doc.querySelector('.r-fullstory-poster img')?.getAttribute('src') ||
      doc.querySelector('meta[property="og:image"]')?.content;
    // A long synopsis comes in two versions (short and full): keep the full one.
    const text = doc.querySelector('.moreless__full') || doc.querySelector('.moreless');
    // The synopsis uses <br>: becomes a paragraph break.
    text?.querySelectorAll('br').forEach((br) => br.replaceWith('\n'));
    return {
      title,
      coverUrl: cover ? abs(cover) : '',
      latestChapterUrl: abs(latest),
      author: doc.querySelector('a[href*="/tags/authors/"]')?.textContent.trim() || '',
      // "Ongoing" / "Completed", taken from the tag address (language-independent).
      status: /\/tags\/status-end\/([^/]+)/.exec(
        doc.querySelector('a[href*="/tags/status-end/"]')?.getAttribute('href') || '',
      )?.[1] || '',
      synopsis: (text?.textContent || '')
        .split('\n')
        .map((line) => line.trim())
        .filter(Boolean)
        .join('\n\n'),
      url,
    };
  },

  // -> [{ title, url, date }] in ascending order. With afterUrl, only the later ones.
  async chapters(key, afterUrl) {
    const { base, first } = await indexBase(key);
    const head = indexData(first, 'page 1');
    const page = async (n) =>
      indexData(await get(`${base}page/${n}/`, { background: !afterUrl }), 'page ' + n).chapters;

    // Only the new ones: the index starts with the most recent, so the first
    // page is almost always enough.
    if (afterUrl) {
      let newer = [];
      for (let n = 1; n <= head.pages; n++) {
        const list = n === 1 ? head.chapters : await page(n);
        const i = list.findIndex((c) => c.url === afterUrl);
        if (i >= 0) return [...newer, ...list.slice(0, i)].reverse();
        newer = [...newer, ...list];
      }
      return newer.reverse(); // afterUrl is gone from the site: return everything
    }

    // Everything: one page at a time, each waiting its turn.
    const all = [head.chapters];
    for (let n = 2; n <= head.pages; n++) all.push(await page(n));
    return all.flat().reverse();
  },

  // Optional: the same list in pieces, so the app can show a long novel
  // while the rest arrives. The site lists about 25 chapters per request and
  // limits the requests (see `turn`): a novel with 5,000 chapters is 200
  // pages, some ten minutes at a pace the site accepts.
  //
  // Step 1 is the oldest chapters (the site's last page), to start reading;
  // step 2 the newest (its first page, already fetched: no request). After
  // that come the pages around chapter number `near` (where the reader is:
  // the app says), closest first and, at the same distance, the ones ahead.
  // For someone starting the novel that is reading order.
  //
  // Every page says how many chapters the novel has and the number of its own
  // oldest chapter, so each piece knows its place without counting.
  // -> { steps, first, total, chapters: [{ title, url, date }] ascending }
  async chapterPage(key, step, near) {
    let ix = step === 1 ? null : indexes.get(key);
    if (!ix) {
      const { base, first } = await indexBase(key);
      const head = indexData(first, 'page 1');
      const pages = head.pages;
      const tail = pages > 1 ? indexData(await get(`${base}page/${pages}/`), 'page ' + pages) : head;
      // The pages are filled from the oldest chapter: the last one holds
      // `tail` chapters and the ones above it 25 each. That gives the page a
      // chapter number is on.
      const at = Math.max(1, Math.min(+near || 1, head.total || 1));
      const size = 25, left = tail.chapters.length;
      const pageOf = at <= left ? pages : Math.max(1, pages - 1 - Math.floor((at - left - 1) / size));
      const rest = [];
      for (let n = 2; n < pages; n++) rest.push(n);
      // Closest to where the reader is; a tie goes to the page ahead (a lower
      // number: the site counts pages from the newest).
      rest.sort((a, b) => Math.abs(a - pageOf) - Math.abs(b - pageOf) || a - b);
      ix = { base, pages, head, tail, order: pages > 1 ? [pages, 1, ...rest] : [1] };
      indexes.set(key, ix);
    }
    const n = ix.order[step - 1];
    if (!n) throw new Error('chapter index: no step ' + step);
    const page = n === 1
      ? ix.head
      : n === ix.pages
      ? ix.tail
      : indexData(await get(`${ix.base}page/${n}/`, { background: true }), 'page ' + n);
    // A page that doesn't say where its chapters go (the older layout, still
    // on the Russian domain): the pieces can't be placed, so the list comes
    // whole, as one piece.
    if (!page.from || !page.total) {
      return { steps: 1, first: 1, chapters: await this.chapters(key) };
    }
    return { steps: ix.pages, first: page.from, total: page.total, chapters: [...page.chapters].reverse() };
  },

  // -> { title, text } with paragraphs separated by a blank line
  async chapter(url) {
    const doc = await dom(url);
    // The id really is "arrticle" (with two "r"s) on the site.
    const body = doc.querySelector('#arrticle');
    if (!body) throw new Error('chapter without text (the site may require a login for this one)');
    body.querySelectorAll('script, style, ins, iframe, .adsbygoogle, [class*="banner"]').forEach((e) => e.remove());
    body.querySelectorAll('br').forEach((br) => br.replaceWith('\n'));
    const blocks = [...body.querySelectorAll('p')].map((p) => p.textContent);
    // Chapter without <p>: the text comes loose, separated by line breaks.
    const paragraphs = (blocks.length ? blocks : body.textContent.split('\n'))
      .flatMap((t) => t.split('\n'))
      .map((t) => t.replace(/\s+/g, ' ').trim())
      .filter(Boolean);
    if (paragraphs.length === 0) throw new Error('chapter without text');
    return {
      title: ownText(doc.querySelector('h1.title')) || ownText(doc.querySelector('h1')),
      text: paragraphs.join('\n\n'),
    };
  },
});
