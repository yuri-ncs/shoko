// ==ShokoSource==
// @id      shoko/manganato
// @name    MangaNato
// @lang    en
// @type    manga
// @version 3
// @origin  https://www.manganato.gg
// @origin  https://manganato.gg
// @origin  https://img-r1.2xstorage.com
// @origin  https://img-r2.2xstorage.com
// @origin  https://imgs-2.2xstorage.com
// @origin  https://storage.waitst.com
// ==/ShokoSource==

const site = 'https://www.manganato.gg';
const valid = /^[a-z0-9][a-z0-9_-]*$/i;
const clean = value => (value || '').replace(/\s+/g, ' ').trim();

function fromUrl(url) {
  const m = /^https:\/\/(?:www\.)?manganato\.gg\/manga\/([a-z0-9_-]+)(?:\/chapter-[\w.-]+)?\/?(?:[?#].*)?$/i.exec(url);
  return m && valid.test(m[1]) ? m[1] : null;
}

function address(key) {
  if (!valid.test(key)) throw new Error('Invalid MangaNato title');
  return site + '/manga/' + key;
}

async function get(url) {
  const r = await fetch(url);
  const text = await r.text();
  if (/<title>Just a moment/i.test(text.slice(0, 600)) || r.status === 403) {
    throw Object.assign(new Error('Verify MangaNato in the browser'), { blocked: true });
  }
  if (!r.ok) throw new Error('MangaNato HTTP ' + r.status);
  return text;
}

async function documentAt(url) {
  return new DOMParser().parseFromString(await get(url), 'text/html');
}

function card(a) {
  const img = a.querySelector('img');
  return {
    key: fromUrl(new URL(a.getAttribute('href'), site).href),
    title: clean(a.getAttribute('title') || img?.getAttribute('alt') || a.textContent),
    coverUrl: img?.getAttribute('data-src') || img?.getAttribute('src') || '',
  };
}

async function catalog(list, page) {
  const base = site + '/manga-list/' + list;
  const doc = await documentAt(page > 1 ? base + '?page=' + page : base);
  const rows = [...doc.querySelectorAll('a.list-story-item[href]')].map(card);
  const results = rows.filter(r => r.key && r.title);
  if (!results.length) throw new Error('MangaNato catalog unavailable');
  const items = results.slice(0, 200);
  if (page == null) return items;
  const next = base + '?page=' + (page + 1);
  const hasMore = [...doc.querySelectorAll('a[href*="page="]')]
    .some(a => new URL(a.getAttribute('href'), base).href === next);
  return {results: items, hasMore};
}

async function search(query) {
  const word = query.toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '')
    .replace(/[^a-z0-9]+/g, '_').replace(/^_|_$/g, '');
  if (!word) return [];
  let data;
  try {
    data = JSON.parse(await get(site + '/home/search/json?searchword=' + word));
  } catch (error) {
    // The public title page may still be available when autocomplete is down.
    if (!error.blocked) throw error;
    const key = word.replace(/_/g, '-');
    try {
      const doc = await documentAt(address(key));
      const title = clean(doc.querySelector('.manga-info-text h1')?.textContent);
      if (title) return [{key, title, coverUrl: cover(doc)}];
    } catch (_) { /* Keep the original verification request. */ }
    throw error;
  }
  if (!Array.isArray(data)) throw new Error('Unexpected MangaNato search response');
  return data.map(row => ({
    key: row.slug || fromUrl(new URL(row.url, site).href),
    title: clean(row.name), coverUrl: row.thumb || '',
  })).filter(row => row.key && valid.test(row.key) && row.title).slice(0, 200);
}

// The list is newest first. Use the actual page size, even if the server
// caps our requested limit, and stop at the last URL already in the library.
async function listChapters(key, afterUrl, latestOnly = false) {
  const base = address(key);
  const out = [];
  const seen = new Set();
  let offset = 0;
  while (offset < 20000) {
    const path = '/api/manga/' + key + '/chapters?limit=500&offset=' + offset;
    const data = JSON.parse(await get(site + path)).data;
    const rows = data?.chapters;
    if (!Array.isArray(rows) || !rows.length || Number(data.pagination?.offset ?? offset) !== offset) {
      throw new Error('Incomplete MangaNato chapter list');
    }
    const before = seen.size;
    for (const c of rows) {
      if (!/^chapter-[\w.-]+$/.test(c.chapter_slug)) throw new Error('Invalid MangaNato chapter');
      const url = base + '/' + c.chapter_slug;
      if (url === afterUrl) return out.reverse();
      if (seen.has(url)) continue;
      seen.add(url);
      out.push({title: clean(c.chapter_name) || 'Chapter ' + c.chapter_num, url, date: c.updated_at || undefined});
      if (latestOnly) return out;
    }
    offset += rows.length;
    if (!data.pagination?.has_more) return out.reverse();
    if (seen.size === before) throw new Error('Repeated MangaNato chapter list');
  }
  throw new Error('Too many MangaNato chapters');
}

function cover(doc) {
  return doc.querySelector('meta[property="og:image"]')?.getAttribute('content') || '';
}

async function novel(key) {
  const url = address(key);
  const doc = await documentAt(url);
  const title = clean(doc.querySelector('.manga-info-text h1, h1')?.textContent);
  if (!title) throw new Error('MangaNato title not found');
  const info = [...doc.querySelectorAll('.manga-info-text li')].map(li => clean(li.textContent));
  const value = pattern => (info.find(line => pattern.test(line)) || '').replace(/^[^:]*:\s*/, '');
  const body = doc.querySelector('#contentBox');
  body?.querySelector('h2')?.remove();
  const [latest] = await listChapters(key, null, true);
  return {title, url, latestChapterUrl: latest.url,
    coverUrl: cover(doc),
    author: value(/^author/i), status: value(/^status/i), synopsis: clean(body?.textContent)};
}

async function pages(url) {
  if (!fromUrl(url) || !url.includes('/chapter-')) throw new Error('Invalid MangaNato chapter link');
  const doc = await documentAt(url);
  const result = [];
  for (const img of doc.querySelectorAll('.container-chapter-reader img')) {
    const src = img.getAttribute('data-src') || img.getAttribute('src');
    if (!src || /loadingimg\.gif/.test(src)) continue;
    const image = new URL(src, url).href;
    if (!image.startsWith('https://')) throw new Error('Invalid page address');
    result.push({image, referer: site + '/'});
  }
  if (!result.length) throw new Error('MangaNato did not return readable pages');
  return result;
}

registerSource({
  search, fromUrl, novel, pages,
  popular: page => catalog('hot-manga', page),
  latest: page => catalog('latest-manga', page),
  chapters: (key, afterUrl) => listChapters(key, afterUrl),
  async chapter() { throw new Error('MangaNato uses pages'); },
});
