// ==ShokoSource==
// @id      shoko/mangadex
// @name    MangaDex
// @lang    en
// @lang    pt-BR
// @type    manga
// @version 2
// @origin  https://api.mangadex.org
// @origin  https://mangadex.org
// @origin  https://uploads.mangadex.org
// ==/ShokoSource==
//
// MangaDex source for Shoko. This file installs on its own (Sources → Add
// source → pick a file from the device).
//
// It talks to MangaDex's public API (https://api.mangadex.org/docs/), the one
// the site offers to other apps, under its rules: no ads or paid features
// around its content, credit to MangaDex and to the groups that translate.
//
// The site is in many languages. Each `@lang` line above becomes a source of
// its own in the app ("MangaDex · EN", "MangaDex · PT-BR"), running this same
// file with SOURCE_LANG set to that language: to offer another one, add a line.
//
// Site structure:
//   manga     GET /manga/<id>             key = the manga's id
//   chapters  GET /manga/<id>/feed        up to 500 per request
//   pages     GET /at-home/server/<id>    every picture of the chapter at once
// The chapter and manga addresses handed to the app are the site's own
// (mangadex.org/title/…, /chapter/…), so "open in browser" works.

const API = 'https://api.mangadex.org';
const SITE = 'https://mangadex.org';
const COVERS = 'https://uploads.mangadex.org/covers';
// The language this copy of the script is for, as the API spells it ("pt-br").
const LANG = String(SOURCE_LANG || 'en').toLowerCase();
// What the lists show. The API leaves "pornographic" out by default; this
// keeps the lists to the two mildest ratings.
const RATINGS = ['safe', 'suggestive'];

const wait = (ms) => new Promise((ok) => setTimeout(ok, ms));

// The API allows about five requests a second, and says when it has had
// enough (429): wait and ask once more.
async function api(path, params = []) {
  const query = params.map(([k, v]) => `${encodeURIComponent(k)}=${encodeURIComponent(v)}`).join('&');
  const url = `${API}${path}${query ? '?' + query : ''}`;
  for (let attempt = 0; ; attempt++) {
    const r = await fetch(url);
    if (r.status === 429 && attempt < 2) {
      await wait(1500 * (attempt + 1));
      continue;
    }
    if (!r.ok) throw new Error('HTTP ' + r.status);
    const data = await r.json();
    if (data.result !== 'ok') throw new Error('MangaDex: ' + (data.errors?.[0]?.detail || data.result));
    return data;
  }
}

const UUID = /[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/;
const idOf = (url) => UUID.exec(url || '')?.[0];

// A text the API gives in several languages: ours, else English, else any.
const pick = (texts) => (texts && (texts[LANG] || texts.en || Object.values(texts)[0])) || '';

const related = (item, type) => (item.relationships || []).filter((r) => r.type === type);

function row(manga) {
  const cover = related(manga, 'cover_art')[0]?.attributes?.fileName;
  return {
    key: manga.id,
    title: pick(manga.attributes.title),
    coverUrl: cover ? `${COVERS}/${manga.id}/${cover}.256.jpg` : '',
  };
}

// A list of manga that have chapters in this source's language.
async function list(extra, page) {
  const offset = ((page ?? 1) - 1) * 30;
  const data = await api('/manga', [
    ['limit', Math.min(30, 10000 - offset)],
    ['offset', offset],
    ['includes[]', 'cover_art'],
    ['availableTranslatedLanguage[]', LANG],
    ['hasAvailableChapters', 'true'],
    ...RATINGS.map((r) => ['contentRating[]', r]),
    ...extra,
  ]);
  const results = data.data.map(row).filter((m) => m.title);
  return page == null ? results : {results, hasMore: offset + data.data.length < Math.min(data.total, 10000)};
}

// One request's worth of a manga's chapters in this language, oldest first.
// Chapters hosted elsewhere (the publisher's own site) have no pages here and
// are left out.
async function feed(id, offset, order = 'asc') {
  return api(`/manga/${id}/feed`, [
    ['translatedLanguage[]', LANG],
    ['limit', 500],
    ['offset', offset],
    ['order[chapter]', order],
    ['order[volume]', order],
    ['includeExternalUrl', 0],
    ['includeEmptyPages', 0],
    ...['safe', 'suggestive', 'erotica', 'pornographic'].map((r) => ['contentRating[]', r]),
  ]);
}

const chapterUrl = (id) => `${SITE}/chapter/${id}`;

registerSource({
  // -> [{ key, title, coverUrl }]
  async search(query) {
    return list([['title', query], ['order[relevance]', 'desc']]);
  },

  // Optional: lists for Explore.
  async popular(page) { return list([['order[followedCount]', 'desc']], page); },
  async latest(page) { return list([['order[latestUploadedChapter]', 'desc']], page); },

  // Optional: the manga a pasted address is about.
  fromUrl(url) {
    return /^https:\/\/mangadex\.org\/title\//.test(url) ? idOf(url) || null : null;
  },

  // -> { title, coverUrl, latestChapterUrl, author, status, synopsis, url }
  async novel(key) {
    const manga = (await api(`/manga/${key}`, [['includes[]', 'cover_art'], ['includes[]', 'author']])).data;
    const newest = (await feed(key, 0, 'desc')).data[0];
    if (!newest) throw new Error('this manga has no chapters in this language here');
    const a = manga.attributes;
    return {
      ...row(manga),
      latestChapterUrl: chapterUrl(newest.id),
      author: related(manga, 'author').map((r) => r.attributes?.name).filter(Boolean).join(', '),
      // "ongoing" / "completed" are the words the app knows; the others
      // (hiatus, cancelled) show as they are.
      status: a.status || '',
      synopsis: pick(a.description),
      url: `${SITE}/title/${key}`,
    };
  },

  // -> [{ title, url, date }] in ascending order. With afterUrl, only the later ones.
  async chapters(key, afterUrl) {
    const all = [];
    for (let offset = 0; ; offset += 500) {
      const page = await feed(key, offset);
      all.push(...page.data);
      if (offset + 500 >= page.total || page.data.length === 0) break;
    }
    // The same chapter is often translated by more than one group: keep the
    // first of each number, so the list is the story once.
    const seen = new Set();
    const list = [];
    for (const c of all) {
      const n = c.attributes.chapter;
      if (n != null && seen.has(n)) continue;
      if (n != null) seen.add(n);
      const name = (c.attributes.title || '').trim();
      list.push({
        title: n != null ? `Chapter ${n}${name ? ': ' + name : ''}` : name || 'Oneshot',
        url: chapterUrl(c.id),
        date: c.attributes.publishAt || undefined,
      });
    }
    if (!afterUrl) return list;
    const i = list.findIndex((c) => c.url === afterUrl);
    return i < 0 ? list : list.slice(i + 1);
  },

  // The pages of a chapter: this site hands every picture's address at once.
  // -> [{ image }]
  async pages(url) {
    const id = idOf(url);
    if (!id) throw new Error('not a chapter address');
    const at = await api(`/at-home/server/${id}`);
    const { hash, data } = at.chapter;
    if (!Array.isArray(data) || data.length === 0) throw new Error('chapter without pages');
    return data.map((file) => ({ image: `${at.baseUrl}/data/${hash}/${file}` }));
  },

  // The app reads this source through pages(); a manga chapter has no text.
  async chapter() {
    throw new Error('this source reads pages, not text');
  },
});
