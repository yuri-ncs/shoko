// Roda uma fonte do Shoko num Chrome sem tela, na página do próprio site —
// o mesmo ambiente em que o app roda o script.
//
//   1. Suba um Chrome com depuração remota e perfil temporário:
//        google-chrome --headless=new --remote-debugging-port=9333 \
//          --user-data-dir=/tmp/shoko-chrome about:blank
//   2. node tool/fontes/testar.mjs <fonte.js> <origem> <busca>
//        ex.: node tool/fontes/testar.mjs tool/fontes/ranobes/ranobes.js https://ranobes.com doomsday
//
// Precisa do Node 22+ (usa fetch e WebSocket embutidos). Não instala nada.
import { readFileSync } from 'node:fs';

const [file, origin, query = 'a'] = process.argv.slice(2);
if (!file || !origin) {
  console.error('uso: node testar.mjs <fonte.js> <origem> [busca]');
  process.exit(2);
}
const port = process.env.PORT || 9333;
const script = readFileSync(file, 'utf8');

const tab = await (
  await fetch(`http://127.0.0.1:${port}/json/new?${encodeURIComponent(origin + '/robots.txt')}`, { method: 'PUT' })
).json();
const ws = new WebSocket(tab.webSocketDebuggerUrl);
await new Promise((ok, fail) => { ws.onopen = ok; ws.onerror = fail; });
let seq = 0;
const waiting = new Map();
ws.onmessage = (m) => {
  const msg = JSON.parse(m.data);
  waiting.get(msg.id)?.(msg);
  waiting.delete(msg.id);
};
const send = (method, params = {}) =>
  new Promise((ok) => { const id = ++seq; waiting.set(id, ok); ws.send(JSON.stringify({ id, method, params })); });

/** Avalia [expression] na página e devolve o valor (ou lança o erro de lá). */
async function run(expression) {
  const r = await send('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true });
  const e = r.result?.exceptionDetails;
  if (e) throw new Error(e.exception?.description || e.text);
  return r.result.result.value;
}

await new Promise((ok) => setTimeout(ok, 2500)); // a página termina de abrir
// VERIFICAR=1: abre antes a página inicial, para o navegador passar pela
// verificação do site (o que no app é a tela "Verificação do site").
if (process.env.VERIFICAR) {
  await send('Page.navigate', { url: origin + '/' });
  await new Promise((ok) => setTimeout(ok, 12000));
  console.log('depois da verificação:', await run('document.title'));
  await send('Page.navigate', { url: origin + '/robots.txt' });
  await new Promise((ok) => setTimeout(ok, 3000));
}
console.log('página:', await run('location.href + " — " + document.title'));
await run(`window.registerSource = (ops) => { window.__ops = ops; };\n${script}\n;Object.keys(window.__ops).join(',')`)
  .then((ops) => console.log('operações:', ops));

const call = (op, ...args) => run(`window.__ops[${JSON.stringify(op)}](...${JSON.stringify(args)})`);
const show = (label, value) => console.log(label, JSON.stringify(value)?.slice(0, 400));

try {
  const found = await call('search', query);
  show(`busca "${query}": ${found.length} →`, found.slice(0, 2));
  for (const list of ['popular', 'latest']) {
    if (await run(`typeof window.__ops.${list} === 'function'`)) {
      const items = await call(list);
      show(`${list}: ${items.length} →`, items.slice(0, 1));
    }
  }
  const key = found[0]?.key;
  if (!key) throw new Error('a busca não devolveu nada; tente outro termo');
  const novel = await call('novel', key);
  show('obra:', { ...novel, synopsis: novel.synopsis?.slice(0, 120) });
  let t = Date.now();
  const chapters = await call('chapters', key);
  console.log(`capítulos: ${chapters.length} em ${Date.now() - t} ms`);
  show('  primeiro:', chapters[0]);
  show('  último:', chapters.at(-1));
  console.log('  último == latestChapterUrl:', chapters.at(-1)?.url === novel.latestChapterUrl);
  console.log('  urls únicas:', new Set(chapters.map((c) => c.url)).size === chapters.length);
  if (chapters.length > 3) {
    t = Date.now();
    const after = await call('chapters', key, chapters.at(-3).url);
    console.log(`  depois do antepenúltimo: ${after.length} (esperado 2) em ${Date.now() - t} ms`);
  }
  const text = await call('chapter', chapters[0].url);
  show(`leitura: "${text.title}", ${text.text.length} caracteres, ${text.text.split('\n\n').length} parágrafos →`, text.text.slice(0, 160));
} catch (e) {
  console.error('FALHOU:', e.message.split('\n')[0]);
  process.exitCode = 1;
} finally {
  await fetch(`http://127.0.0.1:${port}/json/close/${tab.id}`).catch(() => {});
  ws.close();
}
