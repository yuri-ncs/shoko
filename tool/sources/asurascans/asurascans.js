// ==ShokoSource==
// @id      shoko/asurascans
// @name    Asura Scans
// @lang    en
// @type    manga
// @version 5
// @origin  https://asurascans.com
// @origin  https://api.asurascans.com
// @origin  https://cdn.asurascans.com
// ==/ShokoSource==

const site = 'https://asurascans.com';
const api = 'https://api.asurascans.com/api/series';
const slug = /^[a-z0-9][a-z0-9_-]*$/i;
const clean = s => (s || '').replace(/\s+/g, ' ').trim();

function verificationError() {
  return Object.assign(new Error('Verify Asura Scans in the browser'), {blocked: true});
}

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
  if (r.headers.get('cf-mitigated') === 'challenge' || /<title>\s*Just a moment/i.test(text.slice(0, 2048))) {
    throw verificationError();
  }
  if (!r.ok) throw new Error('Asura Scans HTTP ' + r.status);
  return text;
}

async function catalog(query, sort, page) {
  const args = query ? '&search=' + encodeURIComponent(query) : '&sort=' + sort + '&order=desc';
  const offset = ((page ?? 1) - 1) * 20;
  const feed = await get(api + '?offset=' + offset + '&limit=20' + args);
  const {data: rows, meta} = JSON.parse(feed);
  if (!Array.isArray(rows)) throw new Error('Unexpected Asura Scans catalog response');
  const results = rows.map(row => {
    const link = row.public_url || row.publicUrl;
    const key = link ? fromUrl(new URL(link, site).href) : row.slug;
    return {key, title: clean(row.title), coverUrl: row.cover || row.coverUrl || ''};
  }).filter(row => row.key && slug.test(row.key) && row.title).slice(0, 200);
  return page == null ? results : {results, hasMore: meta?.has_more === true};
}

// Everything comes from the site's public API: its pages answer a browser
// check to every fetch and refuse to load in a frame.
async function series(key) {
  if (!slug.test(key)) throw new Error('Invalid Asura Scans title');
  const url = site + '/comics/' + key;
  const byNumber = new Map();
  // One answer holds up to 500 chapters. A short one is the last.
  for (let offset = 0, more = true; more;) {
    const {data: rows} = JSON.parse(await get(api + '/' + key + '/chapters?offset=' + offset));
    if (!Array.isArray(rows)) throw new Error('Unexpected Asura Scans chapter list');
    for (const row of rows) byNumber.set(Number(row.number), row);
    offset += rows.length;
    more = rows.length >= 100;
  }
  const chapters = [], lockedChapters = [];
  for (const [n, row] of [...byNumber].sort((a,b) => a[0] - b[0])) {
    const locked = row.is_premium === true || Date.parse(row.early_access_until) > Date.now();
    (locked ? lockedChapters : chapters).push(
      {title: 'Chapter ' + n, url: url + '/chapter/' + n, date: row.published_at || undefined});
  }
  if (!chapters.length) throw new Error('Asura Scans did not list any public chapters');
  return {url, chapters, lockedChapters};
}

async function novel(key) {
  const {url, chapters, lockedChapters} = await series(key);
  const {series: row} = JSON.parse(await get(api + '/' + key));
  const title = clean(row?.title);
  if (!title) throw new Error('Asura Scans title not found');
  const text = (row.description || '').replace(/<[^>]*>/g, ' ');
  return {
    title, url, lockedChapters, latestChapterUrl: chapters[chapters.length - 1].url,
    coverUrl: row.cover || '',
    synopsis: clean(new DOMParser().parseFromString('<html><body>' + text + '</body></html>', 'text/html').body.textContent),
    author: clean(row.author), status: clean(row.status),
  };
}

async function pages(url) {
  const [, key, n] = parseLink(url) || [];
  if (!n) throw new Error('Invalid Asura Scans chapter link');
  const {data} = JSON.parse(await get(api + '/' + key + '/chapters/' + n));
  if (data?.is_locked || data?.chapter?.is_premium) {
    throw new Error('This chapter is not yet available for free.');
  }
  const rows = data?.chapter?.pages;
  if (!rows?.length || !rows.every(row => /^https:\/\//.test(row.url))) {
    throw new Error('No complete public page list. Open this chapter on Asura Scans.');
  }
  return rows.map(row => ({image: row.url, referer: site + '/'}));
}

registerSource({
  fromUrl, novel, pages,
  search: query => catalog(query.trim(), 'popular'),
  latest: page => catalog('', 'latest', page),
  popular: page => catalog('', 'popular', page),
  async chapters(key, afterUrl) {
    const {chapters} = await series(key);
    return chapters.slice(chapters.findIndex(c => c.url === afterUrl) + 1);
  },
  async chapter() { throw new Error('Asura Scans uses pages'); },
});
