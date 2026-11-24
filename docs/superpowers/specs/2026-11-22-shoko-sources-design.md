# Shoko — modular script-based sources

Date: 2026-11-22 · Status: awaiting approval

## Intent

Today Shoko only reads from freewebnovel, and the site is spread throughout
the code. The owner wants to distribute **only the app** and let each person
add whatever novel sources they want, without depending on a new version of
the app. Whoever installs a source is responsible for it; the app mitigates
what it can.

## Goals

- A novel can come from any installed source; search, novel page, chapters,
  reading, background check, download and translation work the same for all.
- Add sources by pasting a repository's address (screen 18 of the design).
- freewebnovel keeps working for those who already use it, without losing
  library or progress.

## Out of scope

Manga and webtoon, an own catalog, local files (screen 19), migrating a novel
between sources (screen 32), sources with login, suggesting or listing
repositories.

## What would be a failure

- Whoever updates the app loses the library or the progress.
- An installed source manages to read app data (library, AI key, PIN).
- A broken source freezes the check of the others or the app.
- The app starts shipping or pointing to third-party repositories.

## Constraints

- Flutter doesn't load compiled code at runtime: the source has to be data or
  an interpreted script.
- The reference site sits behind Cloudflare and only responds to a real
  browser; that is why the app already makes requests inside an invisible
  WebView (`lib/browser_client.dart`). That WebView also runs in the
  background task (verified on the device).
- The owner's rule for the database: every query scoped and with an index that
  serves it.

## Paths considered

- **A. Description file (JSON with addresses and selectors).** Doesn't run
  third-party code, but only works for simple sites; freewebnovel's own
  chapter index (a paginated call) doesn't fit.
- **B. JavaScript script in the invisible WebView.** Covers any site and
  reuses what already exists; in exchange, it executes third-party code.
- **C. Built-in adapters.** Simple and robust, but each source requires a new
  version of the app.

**Chosen by the owner: B**, with safeguards. freewebnovel stays built in, in
Dart, as the factory source (my decision: the app remains useful without any
repository, and it serves as a reference for the contract).

## Design

### Internal contract (`lib/source.dart`)

```dart
abstract class Source {
  String get id;      // stable, unique: "freewebnovel", "repo.exemplo/minha"
  String get name;
  String get lang;    // "en", "pt-BR"…
  Future<List<SearchResult>> search(String query);
  Future<NovelInfo> novel(String key);
  /// All the chapters, or only those after [afterUrl].
  Future<List<ChapterRef>> chapters(String key, {String? afterUrl});
  Future<ChapterContent> chapter(String url);
}
```

`key` is what is called `slug` today: the novel's identifier within the
source. `FreewebnovelSource` wraps the current functions of
`lib/freewebnovel.dart`. `ScriptSource` executes an installed script. A
registry (`sources.dart`) returns a novel's source by `id`; `checker.dart`,
`explore_page.dart`, `novel_page.dart` and `reader_page.dart` start asking the
registry for the source instead of calling `fetchNovel`/`fetchChapter`
directly.

### Source script

A `.js` file that registers the four operations:

```js
registerSource({
  async search(query)            { return [{ key, title, coverUrl }] },
  async novel(key)               { return { title, coverUrl, latestChapterUrl,
                                            author, status, synopsis } },
  async chapters(key, afterUrl)  { return [{ title, url }] },   // ascending order
  async chapter(url)             { return { title, text } },    // paragraphs by \n\n
})
```

The script runs in a page of the **source's own site** (the app opens
`origin + /robots.txt`, as it already does), so the browser's `fetch` and
`DOMParser` apply and requests are same-origin. The app injects the script,
calls the operation and receives the result as JSON through a channel. Each
call has a deadline (60 s) and the result is validated: types, required
fields, maximum size, and chapter URLs within the declared origins.

### Repository

A `.json` over HTTPS:

```json
{ "name": "Fontes do Fulano",
  "sources": [ { "id": "fulano/site-x", "name": "Site X", "lang": "en",
                 "version": 3, "origins": ["https://site-x.example"],
                 "script": "https://…/site-x.js", "sha256": "…" } ] }
```

On pasting the address, the app downloads the `.json`, validates the format,
shows what it is going to install (name, language, domains) and only then
downloads each script and checks the `sha256`. The script is stored in the
database: the source works even if the repository goes offline.

### Database (version 10)

- `sources(id TEXT PRIMARY KEY, name, lang, origins, version, script, sha256,
  repo_url, enabled, position)`.
- `novels` gains `source TEXT NOT NULL DEFAULT 'freewebnovel'`, and uniqueness
  goes from `slug` to `(source, slug)`. In SQLite this requires recreating the
  table: create `novels_new`, copy, swap, all in one transaction. Chapters
  point to `novels.id`, which doesn't change.
- The backup (`exportData`/`importData`) starts carrying `source`; old backups
  come in as `freewebnovel`.

### Screens

- **Fontes (Sources) (18)**, opened via Configurações → Fontes (Settings →
  Sources; today "EM BREVE", "COMING SOON"): the notice at the top,
  "INCLUÍDAS" ("INCLUDED") with freewebnovel, "ADICIONADAS POR VOCÊ" ("ADDED
  BY YOU") with drag to prioritize, enable/disable and remove; the "Adicionar
  fonte" ("Add source") sheet with the address field, validation and
  "Adicionar N fontes" ("Add N sources"). "Catálogo Shoko" ("Shoko catalog")
  and "Arquivos locais" ("Local files") from the design are left out.
- **Explorar (Explore)**: the search runs on all enabled sources, in priority
  order, and the results appear grouped by source. A source that fails shows
  an error line and doesn't take the others down. Pasting a link still works
  for freewebnovel.
- **Novel page**: the "Fonte" ("Source") card shows the real source's name.
- Removing a source with novels in the library: the novels stay, marked as
  "sem fonte" ("no source") (they don't update or download) until the source
  comes back.

### Safeguards (what the app mitigates)

1. The script **never receives app data**: only the typed search, the novel's
   key and URLs. There is no way for it to read library, history, PIN or AI
   key.
2. HTTPS only for repository and script; `sha256` checked at installation.
3. **No silent update**: a new version of a source appears as "atualização
   disponível" ("update available") and only comes in when the owner confirms.
4. What the script returns is treated as **text**, never as executed HTML.
5. Navigation of the source's WebView restricted to the declared origins. This
   holds the page, not the requests: the WebView doesn't allow preventing a
   script from calling another domain. In other words, **a malicious source
   can send out what it receives** — the search term and the addresses of the
   novels you open in it. Nothing beyond that reaches the script.
6. Deadline per call and validation of the result; a failure becomes a log
   entry in Avançado → Registros (Advanced → Logs) with the source's name.
7. Clear warning when adding: the source's content and code belong to whoever
   maintains it.

What **cannot** be guaranteed: where the script sends the little it receives
(safeguard 5), nor that the content is what it promises. That stays with
whoever installs, as the owner decided.

## Decisions settled in the design review

Made by me; the owner checks them when reading.

- **Cloudflare verification applies to script sources.** The app detects
  403/503 with a challenge in the response to the source's request and opens
  the verification screen on that source's origin. `CheckResult.blocked`
  starts saying which sources asked for verification.
- **A disabled source** doesn't appear in search, but its novels in the
  library keep opening, checking and downloading. **A removed source** leaves
  the novels "sem fonte". freewebnovel can be disabled and reordered, not
  removed.
- **A source update** is only looked for when the owner opens the Fontes
  screen or taps "Procurar atualizações" ("Check for updates"). The background
  task never talks to repositories.
- **The backup carries the installed sources** (with the script), so that
  restoring on another device doesn't leave the novels "sem fonte". The stored
  `sha256` applies.
- **The source's `lang`**: novels from a source in Portuguese don't go through
  automatic translation.
- **Ids**: `freewebnovel` is reserved. Installing an id that already exists
  coming from another repository is refused, with the message saying which one
  the current one came from.
- **Origins**: the first of `origins` is the page in which the script runs.
  The source's requests — including the cover — go through a client of its own
  (one WebView per source, created when needed). A cover outside the declared
  origins is left without a stored image.
- **URLs**: the contract requires absolute, stable URLs for novel and chapter.
  If `afterUrl` no longer exists in the source, the script returns the whole
  list and the app ignores the chapters it already has (uniqueness by URL
  already guarantees it).
- **Novel address**: `novel()` can return `url`; without it, the "Copiar link"
  ("Copy link") button disappears for that novel.
- **freewebnovel has a row in `sources`** (without script, marked as factory),
  to enable/disable and order the same way as the others.
- **A frozen source doesn't delay the whole check**: after two consecutive
  failures of a source in the same round, its remaining novels are skipped.
- **Database**: the copy into `novels_new` is a whole-table operation, on
  purpose and commented; `(source, slug)` with `source` first serves the
  `WHERE source = ?`; the source listing has a `LIMIT` and doesn't bring the
  script.
- New dependency: `crypto`, for the `sha256` (today it only comes
  indirectly).

## Left to whoever builds

- Internal names, file organization, error texts.
- How to reuse one WebView per source and when to discard it.
- Exact format of the validation and of the size limits.

## How to know it worked

- Tests: source contract with a fake source; database migration v9 → v10
  preserving novels, chapters and progress; validation of repository and of
  script results; search with one source failing.
- An example script for freewebnovel itself, in `tool/`, used only to prove
  the contract on the device (it doesn't ship built in as a third-party
  source).
- On the device: library intact after updating; add the example repository
  through a local address; search, add, read and background-check a novel
  coming from the script.
