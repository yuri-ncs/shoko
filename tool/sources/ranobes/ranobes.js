// ==ShokoSource==
// @id      shoko/ranobes
// @name    Ranobes
// @lang    en
// @version 1
// @origin  https://ranobes.top
// ==/ShokoSource==
//
// Ranobes source for Shoko. This file installs on its own (Fontes →
// Adicionar fonte → choose a file from the device).
//
// The site has one domain per language with the same structure: ranobes.top
// (English) and ranobes.com (Russian). The script uses the domain it runs on,
// so for Russian just change @origin, @lang and @id in the header.
//
// Site structure:
//   novel     /novels/<id>-<slug>.html   (on the Russian one: /ranobe/…)
//   chapters  /chapters/<id>/page/<n>/   list as JSON inside the page
//   chapter   /<slug>-<id>/<chapter>.html

const BASE = location.origin;
// The novels folder changes with the domain language.
const SECTION = location.hostname.endsWith('.com') ? 'ranobe' : 'novels';
const abs = (href) => new URL(href, BASE).href;

const wait = (ms) => new Promise((ok) => setTimeout(ok, ms));

// The site answers 503/429 to bursts of requests: wait and retry, at most
// twice, before giving up.
async function get(url) {
  for (let attempt = 0; ; attempt++) {
    const r = await fetch(url);
    if (r.ok) return r.text();
    if (r.status === 503 || r.status === 429 || r.status === 403) {
      // "Checking your browser": only solved by actually opening the site.
      // The error flagged `blocked` makes the app offer the verification screen.
      const body = await r.text().catch(() => '');
      if (/Just a moment|Checking your browser|Проверяем браузер|Одну минуту|One moment/i.test(body)) {
        throw Object.assign(new Error('o site pediu verificação de navegador'), { blocked: true });
      }
      if (attempt < 2) {
        await wait(1500 * (attempt + 1));
        continue;
      }
    }
    throw new Error('HTTP ' + r.status);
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

// One page of the chapter index: the site delivers the list ready-made in
// `window.__DATA__`, newest to oldest, 25 per page.
function indexData(html, where) {
  const m = /window\.__DATA__\s*=\s*(\{[\s\S]*?\})\s*;?\s*<\/script>/.exec(html);
  if (!m) throw new Error('índice de capítulos sem dados (' + where + ')');
  const data = JSON.parse(m[1]);
  if (!Array.isArray(data.chapters)) throw new Error('índice de capítulos com formato inesperado');
  return {
    pages: parseInt(data.pages_count, 10) || 1,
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
  const r = await fetch(direct);
  if (r.ok) {
    const html = await r.text();
    if (html.includes('window.__DATA__')) return { base: direct, first: html };
  }
  const link = (await dom(novelUrl(key))).querySelector('a[href*="/chapters/"]')?.getAttribute('href');
  if (!link) throw new Error('não achei o índice de capítulos da obra');
  const base = abs(link).replace(/(\/chapters\/[^/]+\/).*/, '$1');
  return { base, first: await get(base) };
}

registerSource({
  // -> [{ key, title, coverUrl }]
  async search(query) {
    return rows(await dom(`${BASE}/search/${encodeURIComponent(query)}/`));
  },

  // Optional: lists for Explorar.
  async popular() { return rows(await dom(`${BASE}/ranking/`)); },
  async latest() { return rows(await dom(`${BASE}/${SECTION}/`)); },

  // -> { title, coverUrl, latestChapterUrl, author, status, synopsis, url }
  async novel(key) {
    const url = novelUrl(key);
    const doc = await dom(url);
    const title = ownText(doc.querySelector('h1.title')) || ownText(doc.querySelector('h1'));
    const latest = doc.querySelector('.chapters-scroll-list a.chapter-item')?.getAttribute('href');
    if (!title) throw new Error('página da obra sem título');
    if (!latest) throw new Error('esta obra ainda não tem capítulos');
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
    const head = indexData(first, 'página 1');
    const page = async (n) => indexData(await get(`${base}page/${n}/`), 'página ' + n).chapters;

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

    // Everything: one page at a time. In parallel the site answers 503.
    const all = [head.chapters];
    for (let n = 2; n <= head.pages; n++) all.push(await page(n));
    return all.flat().reverse();
  },

  // -> { title, text } with paragraphs separated by a blank line
  async chapter(url) {
    const doc = await dom(url);
    // The id really is "arrticle" (with two "r"s) on the site.
    const body = doc.querySelector('#arrticle');
    if (!body) throw new Error('capítulo sem texto (o site pode exigir login para este)');
    body.querySelectorAll('script, style, ins, iframe, .adsbygoogle, [class*="banner"]').forEach((e) => e.remove());
    body.querySelectorAll('br').forEach((br) => br.replaceWith('\n'));
    const blocks = [...body.querySelectorAll('p')].map((p) => p.textContent);
    // Chapter without <p>: the text comes loose, separated by line breaks.
    const paragraphs = (blocks.length ? blocks : body.textContent.split('\n'))
      .flatMap((t) => t.split('\n'))
      .map((t) => t.replace(/\s+/g, ' ').trim())
      .filter(Boolean);
    if (paragraphs.length === 0) throw new Error('capítulo sem texto');
    return {
      title: ownText(doc.querySelector('h1.title')) || ownText(doc.querySelector('h1')),
      text: paragraphs.join('\n\n'),
    };
  },
});
