// Runs a Shoko source in a headless Chrome, on a page of the site itself —
// the same environment the app runs the script in.
//
//   1. Start a Chrome with remote debugging and a temporary profile:
//        google-chrome --headless=new --remote-debugging-port=9333 \
//          --user-data-dir=/tmp/shoko-chrome about:blank
//   2. node tool/sources/test.mjs <source.js> <origin> <query>
//        e.g.: node tool/sources/test.mjs tool/sources/ranobes/ranobes.js https://ranobes.com doomsday
//
// Needs Node 22+ (uses the built-in fetch and WebSocket). Installs nothing.
import { readFileSync } from 'node:fs';

const [file, origin, query = 'a'] = process.argv.slice(2);
if (!file || !origin) {
  console.error('usage: node test.mjs <source.js> <origin> [query]');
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

/** Evaluates [expression] in the page and returns the value (or throws the error from there). */
async function run(expression) {
  const r = await send('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true });
  const e = r.result?.exceptionDetails;
  if (e) throw new Error(e.exception?.description || e.text);
  return r.result.result.value;
}

await new Promise((ok) => setTimeout(ok, 2500)); // the page finishes opening
// VERIFY=1: opens the home page first, so the browser gets through the
// site verification (which in the app is the "Verificação do site" screen).
if (process.env.VERIFY) {
  await send('Page.navigate', { url: origin + '/' });
  await new Promise((ok) => setTimeout(ok, 12000));
  console.log('after verification:', await run('document.title'));
  await send('Page.navigate', { url: origin + '/robots.txt' });
  await new Promise((ok) => setTimeout(ok, 3000));
}
console.log('page:', await run('location.href + " — " + document.title'));
await run(`window.registerSource = (ops) => { window.__ops = ops; };\n${script}\n;Object.keys(window.__ops).join(',')`)
  .then((ops) => console.log('operations:', ops));

const call = (op, ...args) => run(`window.__ops[${JSON.stringify(op)}](...${JSON.stringify(args)})`);
const show = (label, value) => console.log(label, JSON.stringify(value)?.slice(0, 400));

try {
  const found = await call('search', query);
  show(`search "${query}": ${found.length} →`, found.slice(0, 2));
  for (const list of ['popular', 'latest']) {
    if (await run(`typeof window.__ops.${list} === 'function'`)) {
      const items = await call(list);
      show(`${list}: ${items.length} →`, items.slice(0, 1));
    }
  }
  const key = found[0]?.key;
  if (!key) throw new Error('the search returned nothing; try another term');
  const novel = await call('novel', key);
  show('novel:', { ...novel, synopsis: novel.synopsis?.slice(0, 120) });
  let t = Date.now();
  const chapters = await call('chapters', key);
  console.log(`chapters: ${chapters.length} in ${Date.now() - t} ms`);
  show('  first:', chapters[0]);
  show('  last:', chapters.at(-1));
  console.log('  last == latestChapterUrl:', chapters.at(-1)?.url === novel.latestChapterUrl);
  console.log('  unique urls:', new Set(chapters.map((c) => c.url)).size === chapters.length);
  if (chapters.length > 3) {
    t = Date.now();
    const after = await call('chapters', key, chapters.at(-3).url);
    console.log(`  after the third to last: ${after.length} (expected 2) in ${Date.now() - t} ms`);
  }
  const text = await call('chapter', chapters[0].url);
  show(`reading: "${text.title}", ${text.text.length} characters, ${text.text.split('\n\n').length} paragraphs →`, text.text.slice(0, 160));
} catch (e) {
  console.error('FAILED:', e.message.split('\n')[0]);
  process.exitCode = 1;
} finally {
  await fetch(`http://127.0.0.1:${port}/json/close/${tab.id}`).catch(() => {});
  ws.close();
}
