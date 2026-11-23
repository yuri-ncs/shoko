// ==ShokoSource==
// @id      shoko/ranobes
// @name    Ranobes
// @lang    en
// @version 1
// @origin  https://ranobes.top
// ==/ShokoSource==
//
// Fonte do Ranobes para o Shoko. Este arquivo se instala sozinho (Fontes →
// Adicionar fonte → escolher um arquivo do aparelho).
//
// O site tem um domínio por idioma com a mesma estrutura: ranobes.top
// (inglês) e ranobes.com (russo). O script usa o domínio em que está rodando,
// então para o russo basta trocar @origin, @lang e @id no cabeçalho.
//
// Estrutura do site:
//   obra      /novels/<id>-<slug>.html   (no russo: /ranobe/…)
//   capítulos /chapters/<id>/page/<n>/   lista em JSON dentro da página
//   capítulo  /<slug>-<id>/<capítulo>.html

const BASE = location.origin;
// A pasta das obras muda com o idioma do domínio.
const SECTION = location.hostname.endsWith('.com') ? 'ranobe' : 'novels';
const abs = (href) => new URL(href, BASE).href;

const wait = (ms) => new Promise((ok) => setTimeout(ok, ms));

// O site responde 503/429 a rajadas de pedidos: espera e tenta de novo, no
// máximo duas vezes, antes de desistir.
async function get(url) {
  for (let attempt = 0; ; attempt++) {
    const r = await fetch(url);
    if (r.ok) return r.text();
    if (r.status === 503 || r.status === 429 || r.status === 403) {
      // "Verificando o navegador": só se resolve abrindo o site de verdade.
      // O erro marcado com `blocked` faz o app oferecer a tela de verificação.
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

// Só o texto próprio do elemento, sem o dos filhos (o h1 traz subtítulo junto).
const ownText = (el) =>
  [...(el?.childNodes || [])]
    .filter((n) => n.nodeType === 3)
    .map((n) => n.textContent)
    .join(' ')
    .replace(/\s+/g, ' ')
    .trim();

// A chave da obra é o caminho dela sem ".html": "novels/123-nome-da-obra".
const keyOf = (href) => /\/((?:novels|ranobe)\/\d+-[^/.?#]+)\.html/.exec(href || '')?.[1];
const novelUrl = (key) => `${BASE}/${key}.html`;

const bgImage = (el) => /url\(["']?([^"')]+)/.exec(el?.getAttribute('style') || '')?.[1];

// Linhas das páginas de lista (busca e catálogo) e do ranking.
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

// Uma página do índice de capítulos: o site entrega a lista pronta em
// `window.__DATA__`, do mais novo para o mais antigo, 25 por página.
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
      // "2026-11-18 05:19:30" -> ISO; o app mostra a data na lista.
      date: c.date ? String(c.date).replace(' ', 'T') : undefined,
    })),
  };
}

// Endereço do índice de uma obra. Normalmente é /chapters/<id>/; se o domínio
// usar outro formato, pega o link que a página da obra traz.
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

  // Opcionais: listas para o Explorar.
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
    // Sinopse longa vem em duas versões (curta e completa): fica a completa.
    const text = doc.querySelector('.moreless__full') || doc.querySelector('.moreless');
    // A sinopse usa <br>: vira quebra de parágrafo.
    text?.querySelectorAll('br').forEach((br) => br.replaceWith('\n'));
    return {
      title,
      coverUrl: cover ? abs(cover) : '',
      latestChapterUrl: abs(latest),
      author: doc.querySelector('a[href*="/tags/authors/"]')?.textContent.trim() || '',
      // "Ongoing" / "Completed", tirado do endereço da etiqueta (não depende do idioma).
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

  // -> [{ title, url, date }] em ordem crescente. Com afterUrl, só os posteriores.
  async chapters(key, afterUrl) {
    const { base, first } = await indexBase(key);
    const head = indexData(first, 'página 1');
    const page = async (n) => indexData(await get(`${base}page/${n}/`), 'página ' + n).chapters;

    // Só os novos: o índice começa pelos mais recentes, então quase sempre
    // basta a primeira página.
    if (afterUrl) {
      let newer = [];
      for (let n = 1; n <= head.pages; n++) {
        const list = n === 1 ? head.chapters : await page(n);
        const i = list.findIndex((c) => c.url === afterUrl);
        if (i >= 0) return [...newer, ...list.slice(0, i)].reverse();
        newer = [...newer, ...list];
      }
      return newer.reverse(); // afterUrl sumiu do site: devolve tudo
    }

    // Tudo: uma página por vez. Em paralelo o site responde 503.
    const all = [head.chapters];
    for (let n = 2; n <= head.pages; n++) all.push(await page(n));
    return all.flat().reverse();
  },

  // -> { title, text } com os parágrafos separados por linha em branco
  async chapter(url) {
    const doc = await dom(url);
    // O id é "arrticle" mesmo (com dois "r") no site.
    const body = doc.querySelector('#arrticle');
    if (!body) throw new Error('capítulo sem texto (o site pode exigir login para este)');
    body.querySelectorAll('script, style, ins, iframe, .adsbygoogle, [class*="banner"]').forEach((e) => e.remove());
    body.querySelectorAll('br').forEach((br) => br.replaceWith('\n'));
    const blocks = [...body.querySelectorAll('p')].map((p) => p.textContent);
    // Capítulo sem <p>: o texto vem solto, separado por quebras de linha.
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
