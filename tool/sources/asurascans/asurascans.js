// ==ShokoSource==
// @id      shoko/asurascans
// @name    Asura Scans
// @lang    en
// @type    manga
// @version 4
// @origin  https://asurascans.com
// @origin  https://api.asurascans.com
// @origin  https://cdn.asurascans.com
// ==/ShokoSource==

const site = 'https://asurascans.com';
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

// The site can serve a public document on navigation while rejecting fetch.
// QuickJS has no browsing context. Shoko retries challenges in the WebView.
async function html(url) {
  if (typeof document === 'undefined') {
    return new DOMParser().parseFromString(await get(url), 'text/html');
  }
  const frame = document.createElement('iframe');
  frame.hidden = true;
  frame.src = url;
  let timer;
  try {
    await new Promise((resolve, reject) => {
      timer = setTimeout(() => reject(new Error('Asura Scans did not load')), 30000);
      frame.onload = resolve;
      frame.onerror = () => reject(new Error('Asura Scans navigation failed'));
      document.body.appendChild(frame);
    });
    const doc = frame.contentDocument;
    if (!doc || doc.location.origin !== site) throw new Error('Asura Scans document unavailable');
    if (/^Just a moment/i.test(doc.title)) throw verificationError();
    const target = parseLink(url);
    const loaded = parseLink(doc.location.href);
    if (!loaded || loaded[1] !== target[1] || loaded[2] !== target[2]) {
      throw new Error('Asura Scans redirected to a different page');
    }
    return doc;
  } finally {
    clearTimeout(timer);
    frame.remove();
  }
}

async function catalog(query, sort, page) {
  const args = query ? '&search=' + encodeURIComponent(query) : '&sort=' + sort + '&order=desc';
  const offset = ((page ?? 1) - 1) * 20;
  const feed = await get('https://api.asurascans.com/api/series?offset=' + offset + '&limit=20' + args);
  const {data: rows, meta} = JSON.parse(feed);
  if (!Array.isArray(rows)) throw new Error('Unexpected Asura Scans catalog response');
  const results = rows.map(row => {
    const link = row.public_url || row.publicUrl;
    const key = link ? fromUrl(new URL(link, site).href) : row.slug;
    return {key, title: clean(row.title), coverUrl: row.cover || row.coverUrl || ''};
  }).filter(row => row.key && slug.test(row.key) && row.title).slice(0, 200);
  return page == null ? results : {results, hasMore: meta?.has_more === true};
}

function info(doc, name) {
  const label = [...doc.querySelectorAll('span, dt, p')].find(el => clean(el.textContent) === name);
  return clean(label?.nextElementSibling?.textContent);
}

// Astro tags values as [type, value]. Early access can look like a normal
// link, so check the chapter data as well as the visible lock icon.
function premiumNumbers(doc) {
  const numbers = new Set();
  for (const island of doc.querySelectorAll('astro-island[props]')) {
    const raw = island.getAttribute('props');
    if (!raw.includes('is_premium')) continue;
    let data;
    try { data = JSON.parse(raw); } catch (_) { continue; }
    const pending = [data];
    while (pending.length) {
      const item = pending.pop();
      if (!item || typeof item !== 'object') continue;
      if (item.is_premium?.[1] === true && item.number) {
        numbers.add(Number(item.number[1]));
      }
      for (const value of Object.values(item)) {
        if (value && typeof value === 'object') pending.push(value);
      }
    }
  }
  return numbers;
}

async function series(key) {
  if (!slug.test(key)) throw new Error('Invalid Asura Scans title');
  const url = site + '/comics/' + key;
  const doc = await html(url);
  const title = clean(doc.querySelector('h1')?.textContent);
  if (!title) throw new Error('Asura Scans title not found');
  const byNumber = new Map();
  const premium = premiumNumbers(doc);
  for (const a of doc.querySelectorAll('a[href*="/chapter/"]')) {
    const m = parseLink(new URL(a.getAttribute('href'), site).href);
    if (!m || m[1] !== key || !m[2] || !/^Chapter\s*\d/i.test(clean(a.textContent))) continue;
    const n = m[2];
    if (a.querySelector('[aria-label="Locked"]') || /\b(?:locked|premium only)\b/i.test(a.textContent)) {
      premium.add(Number(n));
    }
    const date = a.querySelector('time[datetime]')?.getAttribute('datetime');
    byNumber.set(Number(n), {title: 'Chapter ' + n, url: url + '/chapter/' + n, date: date || undefined});
  }
  const chapters = [], lockedChapters = [];
  for (const [number, chapter] of [...byNumber].sort((a,b) => a[0] - b[0])) {
    (premium.has(number) ? lockedChapters : chapters).push(chapter);
  }
  if (!chapters.length) throw new Error('Asura Scans did not list any public chapters');
  const meta = prop => doc.querySelector('meta[property="og:' + prop + '"]')?.getAttribute('content') || '';
  const cover = [...doc.querySelectorAll('img[alt]')].find(img => img.getAttribute('alt') === title);
  return {chapters, details: {
    title, url, lockedChapters, latestChapterUrl: chapters[chapters.length - 1].url,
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
  if (!result.length && (premiumNumbers(doc).has(Number(parseLink(url)[2])) ||
      /checking chapter access/i.test(doc.body?.textContent || ''))) {
    throw new Error('This chapter is not yet available for free.');
  }
  if (!result.length || result.some(([n],i) => n !== i + 1)) {
    throw new Error('No complete public page list. Open this chapter on Asura Scans.');
  }
  return result.map(pair => pair[1]);
}

registerSource({
  fromUrl, pages,
  search: query => catalog(query.trim(), 'popular'),
  latest: page => catalog('', 'latest', page),
  popular: page => catalog('', 'popular', page),
  async novel(key) { return (await series(key)).details; },
  async chapters(key, afterUrl) {
    const {chapters} = await series(key);
    return chapters.slice(chapters.findIndex(c => c.url === afterUrl) + 1);
  },
  async chapter() { throw new Error('Asura Scans uses pages'); },
});
