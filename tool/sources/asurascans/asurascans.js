// ==ShokoSource==
// @id      shoko/asurascans
// @name    Asura Scans
// @lang    en
// @type    manga
// @version 1
// @origin  https://asurascans.com
// @origin  https://api.asurascans.com
// @origin  https://cdn.asurascans.com
// ==/ShokoSource==

const site = 'https://asurascans.com';
const slug = /^[a-z0-9][a-z0-9_-]*$/i;
const clean = s => (s || '').replace(/\s+/g, ' ').trim();

function parseLink(url) {
  return /^https:\/\/asurascans\.com\/comics\/([a-z0-9_-]+)(?:\/chapter\/(\d+(?:\.\d+)?))?\/?(?:[?#].*)?$/i.exec(url);
}

function fromUrl(url) {
  const m = parseLink(url);
  return m && slug.test(m[1]) ? m[1] : null;
}

async function get(url) {
  const r = await fetch(url);
  const text = await r.text();
  if (r.status === 403 || /<title>Just a moment/i.test(text.slice(0, 600))) {
    throw Object.assign(new Error('Verify Asura Scans in the browser'), {blocked: true});
  }
  if (!r.ok) throw new Error('Asura Scans HTTP ' + r.status);
  return text;
}

const html = async url => new DOMParser().parseFromString(await get(url), 'text/html');

async function catalog(query, sort) {
  const args = query ? '&search=' + encodeURIComponent(query) : '&sort=' + sort + '&order=desc';
  const feed = await get('https://api.asurascans.com/api/series?offset=0&limit=20' + args);
  const rows = JSON.parse(feed).data;
  if (!Array.isArray(rows)) throw new Error('Unexpected Asura Scans catalog response');
  return rows.map(row => {
    const link = row.public_url || row.publicUrl;
    const key = link ? fromUrl(new URL(link, site).href) : row.slug;
    return {key, title: clean(row.title), coverUrl: row.cover || row.coverUrl || ''};
  }).filter(row => row.key && slug.test(row.key) && row.title).slice(0, 200);
}

function info(doc, name) {
  const label = [...doc.querySelectorAll('span, dt, p')].find(el => clean(el.textContent) === name);
  return clean(label?.nextElementSibling?.textContent);
}

// Only read chapter links and page images published in the public HTML.
async function series(key) {
  if (!slug.test(key)) throw new Error('Invalid Asura Scans title');
  const url = site + '/comics/' + key;
  const doc = await html(url);
  const title = clean(doc.querySelector('h1')?.textContent);
  if (!title) throw new Error('Asura Scans title not found');
  const byNumber = new Map();
  for (const a of doc.querySelectorAll('a[href*="/chapter/"]')) {
    const m = parseLink(new URL(a.getAttribute('href'), site).href);
    if (!m || m[1] !== key || !m[2] || !/^Chapter\s*\d/i.test(clean(a.textContent))) continue;
    if (a.querySelector('[aria-label="Locked"]') || /\b(?:locked|premium only)\b/i.test(a.textContent)) continue;
    const n = m[2];
    const date = a.querySelector('time[datetime]')?.getAttribute('datetime');
    byNumber.set(Number(n), {title: 'Chapter ' + n, url: url + '/chapter/' + n, date: date || undefined});
  }
  const chapters = [...byNumber.entries()].sort((a,b) => a[0] - b[0]).map(pair => pair[1]);
  if (!chapters.length) throw new Error('Asura Scans did not list any public chapters');
  const meta = prop => doc.querySelector('meta[property="og:' + prop + '"]')?.getAttribute('content') || '';
  const cover = [...doc.querySelectorAll('img[alt]')].find(img => img.getAttribute('alt') === title);
  return {chapters, details: {
    title, url, latestChapterUrl: chapters[chapters.length - 1].url,
    coverUrl: meta('image') || cover?.getAttribute('src') || '',
    synopsis: clean(meta('description') || doc.querySelector('meta[name="description"]')?.getAttribute('content')),
    author: info(doc, 'Author'), status: info(doc, 'Status'),
  }};
}

async function pages(url) {
  if (!parseLink(url)?.[2]) throw new Error('Invalid Asura Scans chapter link');
  const doc = await html(url);
  const images = new Map();
  for (const img of doc.querySelectorAll('img[alt]')) {
    const m = /^Page\s+(\d+)(?:\s|$)/i.exec(img.getAttribute('alt'));
    if (!m) continue;
    const src = img.getAttribute('data-src') || img.getAttribute('src');
    if (!src || /^(?:blob|data):/.test(src)) continue;
    const image = new URL(src, url).href;
    if (image.startsWith('https://')) images.set(Number(m[1]), {image, referer: site + '/'});
  }
  const result = [...images.entries()].sort((a,b) => a[0] - b[0]);
  if (!result.length || result.some(([n],i) => n !== i + 1)) {
    throw new Error('No complete public page list. Open this chapter on Asura Scans.');
  }
  return result.map(pair => pair[1]);
}

registerSource({
  fromUrl, pages,
  search: query => catalog(query.trim(), 'popular'),
  latest: () => catalog('', 'latest'),
  popular: () => catalog('', 'popular'),
  async novel(key) { return (await series(key)).details; },
  async chapters(key, afterUrl) {
    const {chapters} = await series(key);
    return chapters.slice(chapters.findIndex(c => c.url === afterUrl) + 1);
  },
  async chapter() { throw new Error('Asura Scans uses pages'); },
});
