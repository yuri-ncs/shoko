// ==ShokoSource==
// @id      exemplo/freewebnovel
// @name    freewebnovel (script de exemplo)
// @lang    en
// @version 4
// @origin  https://freewebnovel.com
// ==/ShokoSource==
//
// O cabeçalho acima deixa este arquivo ser instalado sozinho (Fontes →
// Adicionar fonte → escolher arquivo). Num repositório, quem manda é o
// shoko.json; mantenha os dois iguais.
//
// Fonte de exemplo do Shoko: o freewebnovel.com escrito como script.
//
// O app já traz este site embutido; este arquivo existe para mostrar o
// contrato de uma fonte e para testar a instalação por repositório. Ele roda
// dentro de uma página do próprio site (a primeira origem declarada no
// shoko.json), então fetch() e DOMParser são os do navegador e as requisições
// são de mesma origem.
//
// O que o app passa para o script: o termo buscado, a chave da obra e URLs.
// O que o script devolve é conferido pelo app (tipos, tamanho, URLs dentro
// das origens) e tratado como texto.

const BASE = 'https://freewebnovel.com';
const PAGE_SIZE = 200; // máximo que o índice do site aceita por página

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

// Lê as linhas de uma página de lista do site (busca, populares, recentes).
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
  // Opcionais: listas para o Explorar. Mesmo formato do search.
  async popular() { return rows(html(await get(`${BASE}/sort/most-popular`))); },
  async latest() { return rows(html(await get(`${BASE}/sort/latest-release`))); },

  // -> [{ key, title, coverUrl }]
  async search(query) {
    const post = async () => html(await get(`${BASE}/search`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: 'keyword=' + encodeURIComponent(query),
    }));
    // O site só aceita uma busca a cada 3 s; quando recusa, manda um aviso no
    // lugar dos resultados. Espera e tenta mais uma vez.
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
    const latest = meta(doc, 'lastest_chapter_url'); // "lastest": é assim no site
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
      url, // opcional: sem ele o app esconde "Copiar link"
    };
  },

  // -> [{ title, url }] em ordem crescente. Com afterUrl, só os posteriores;
  // se afterUrl não existir mais, devolve tudo (o app ignora os que já tem).
  async chapters(key, afterUrl) {
    const first = await indexPage(key, 1);
    if (!afterUrl) {
      const all = [...first.chapters];
      for (let p = 2; p <= first.totalPage; p++) {
        all.push(...(await indexPage(key, p)).chapters);
      }
      return all;
    }
    // Do fim para o começo, parando na página que tem o último conhecido.
    let after = [];
    for (let p = first.totalPage; p >= 1; p--) {
      const chapters = p === 1 ? first.chapters : (await indexPage(key, p)).chapters;
      const i = chapters.findIndex((c) => c.url === afterUrl);
      if (i >= 0) return [...chapters.slice(i + 1), ...after];
      after = [...chapters, ...after];
    }
    return after;
  },

  // -> { title, text, date } com os parágrafos separados por linha em branco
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
    // Opcional: quando o capítulo saiu. Este site só informa na página de
    // cada capítulo, então a lista (chapters) fica sem `date`.
    const date = /"dateModified"\s*:\s*"([^"]+)"/.exec(doc.documentElement.innerHTML)?.[1];
    return { title, text: paragraphs.join('\n\n'), date };
  },
});
