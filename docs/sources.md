# How to write a source for Shoko

A source teaches Shoko how to read a novel site. It is a JavaScript file with
four functions, accompanied by a `.json` that says where it comes from and
which sites it uses. A complete, working example is in
[`tool/sources-example/`](../tool/sources-example/).

This guide is for whoever is going to write or maintain a source. If you only
want to install one: Profile → Sources → Add source.

## The contract

```js
registerSource({
  async search(query)           { return [{ key, title, coverUrl }] },
  async novel(key)              { return { title, coverUrl, latestChapterUrl,
                                           author, status, synopsis, url, lockedChapters } },
  async chapters(key, afterUrl) { return [{ title, url }] },
  async chapter(url)            { return { title, text } },
})
```

| Function | Receives | Returns |
|---|---|---|
| `search` | the typed text | up to 200 results; `coverUrl` is optional |
| `novel` | the novel's `key` | `title` and `latestChapterUrl` required; the rest is optional |
| `chapters` | the `key` and, sometimes, `afterUrl` | up to 20,000 chapters, **in ascending order** |
| `chapter` | a chapter's URL | `text` with the paragraphs separated by a blank line (`\n\n`), up to 2 MB |

`novel` may return `lockedChapters`, up to 100 entries with `title` and
an absolute `url` on a declared origin. Shoko shows them as unavailable.
Keep them out of `chapters` and use the latest readable chapter for
`latestChapterUrl`. Once released, move them into the normal chapter list.

Optional: `chapterPage(key, step, near)`, for sites where reading the whole
list takes many requests. The app calls it with `step` 1, 2, 3… and shows
each piece as it arrives, instead of waiting for `chapters` to finish. `near`
is the chapter number the reader is at (1 when starting), the same in every
step: hand over what is around it first. It returns

```js
{ steps, first, total, guessed, chapters: [{ title, url, date }] }
```

- `steps`: how many pieces there are (the app stops after that many calls);
- `first`: the number of the first chapter of this piece, counting from 1 at
  the oldest; `chapters` is in ascending order from it;
- `total`: how many chapters the novel has, if you know it (optional; the app
  shows it while the list arrives);
- `guessed`: `true` for a piece you worked out instead of reading (optional).
  On a site where a chapter's address is its number, the whole list can be
  built from the novel's page in one request, with placeholder titles. A
  guessed piece only fills what is missing; the pieces that follow, read from
  the site, replace its titles and any address it got wrong.

The pieces can come in any order. A good one is the oldest chapters first (so
reading can start), then the newest (the top of the list), then the pages
around `near`. Each step has two minutes to answer, so a script can wait its
turn when the site limits how fast it is asked: pace the requests rather than
run into the limit. `chapters` is still required: the app uses it to look for new
chapters. See `tool/sources/ranobes/ranobes.js` for an example.

### Manga: chapters made of pictures

A source whose chapters are pictures says so in the header of its script, with
`// @type manga` (inside the `==ShokoSource==` block, also when the source
comes from a repository), and registers `pages` instead of reading text:

```js
async pages(chapterUrl) { return [{ image }, { url }, …] },
async image(pageUrl)    { return 'https://…' },   // optional
```

`pages` returns the chapter's pages in reading order, up to 2,000. Each page
carries one of two things:

- `image`: the picture's address. Any HTTPS host is accepted (pictures usually
  live on a CDN, not on the site), and the app fetches it itself with a plain
  GET, without cookies.
- `url`: the address of the page, on one of the source's `origins`, for sites
  that only tell a picture's address on each page's own address. The app
  calls `image(url)` to find the picture when that page is about to show —
  so a chapter of 60 pages doesn't cost 60 requests to open.

A site that gives everything at once returns every `image`; a site that goes
page by page returns every `url` and implements `image`. Both can be mixed.

Optional per page: `referer`, an address on one of the `origins`, sent with
the request for the picture; some sites only hand their pictures to their own
pages.

`chapter` is still required by the contract, but a manga source's is never
called: make it throw. Downloading a chapter of pictures calls `pages` and
fetches every picture (through `image` when a page only has its `url`), so a
chapter of 60 pages costs that many requests once.

Optional: `fromUrl(url)`, which returns the `key` of the novel a page address
is about, or `null`. With it the reader can add a novel by pasting its link
in Explore. It is only called with addresses from the source's own `origins`.

Optional, in `chapters` (per item) and in `chapter`: `date`, when the chapter
came out — ISO 8601 text (`2026-03-04T10:00:00Z`) or milliseconds since 1970.
The app shows the date in the chapter list. Provide it in the list if the site
has it; if only the chapter page has it, return it in `chapter` and the date
appears after the chapter is opened or downloaded. A date the app doesn't
understand is ignored, without error.

### Where the script runs

The app runs the script in its own JavaScript engine (QuickJS), with no
browser, the way Mihon runs its extensions:

- `fetch` is a plain connection made by the app. It only reaches the source's
  `origins` (every request and redirect is checked); a relative address is
  relative to the first one. Requests go under the app's own name and carry a
  cookie jar shared by every source and by the internal browser. An answer
  larger than 16 MB fails.
- `DOMParser` is a DOM written in JavaScript (linkedom), loaded only for
  scripts that use it: `parseFromString`, `querySelector`/`All`,
  `textContent`, `getAttribute`, `childNodes`, `remove`, `replaceWith`… work as
  in a browser. Layout doesn't exist (no sizes, no styles computed).
- `location` is the first origin; `URL`, `URLSearchParams`, `TextEncoder`,
  `TextDecoder`, `setTimeout`, `atob` and `btoa` are there. `window`,
  `document`, `localStorage` and `XMLHttpRequest` are not.

When the site answers with a browser check (Cloudflare's challenge, or an
error the script marks `blocked`, see below), the source moves to the internal
browser for as long as the app runs: the app opens `<first origin>/robots.txt`
in an invisible WebView and runs the script there, where the check can be
solved. A script that needs the browser from the start says so in its header:

```js
// @engine browser
```

Write the script so it works in both: use only `fetch`, `DOMParser` and the
globals above, and absolute or relative addresses on your own sites.

The app only passes the script what is in the table: the search term, the
novel's key and URLs. It has no access to the library, the history or any
other app data.

### Optional lists

Besides the four functions, a source can register `popular(page)` and
`latest(page)`. Pages start at 1. Return `{results, hasMore}` with up to
200 search results per page and `hasMore: true` only when another page
exists. A plain array still works as a single page. For compatibility with
older apps, return the first page as an array when `page` is omitted.

Explore loads the next page near the end of the list. It keeps the first
occurrence of each key and stops when a page adds no new titles. A failed
request can be retried without losing the previous pages.
Explore lists enabled sources first. Opening a source requests Popular.
Selecting Latest requests that list separately. A missing or empty list
leaves the site's search available. The search field in the directory
queries all enabled sources. Inside a catalog it queries just that source.

### Site icons and covers

Shoko tries `/favicon.ico` on the first declared origin. If the response is
missing, too short or starts with an HTML tag, Shoko checks the first 32 KiB
of the home page for a linked icon. Use an HTTPS image on a declared origin.
The app skips SVG links and falls back to initials when decoding fails.
Icons are limited to 512 KiB. No extra script operation is needed.

For a cover on another declared host, Shoko sends the source origin with a
trailing slash as the HTTP referrer. A chapter page can supply its own
`referer` as described above.

## The repository

```json
{
  "name": "My sources",
  "sources": [
    {
      "id": "your-name/site-x",
      "name": "Site X",
      "lang": "pt-BR",
      "version": 1,
      "origins": ["https://site-x.example"],
      "script": "site-x.js",
      "sha256": "…64 characters…"
    }
  ]
}
```

- **`id`**: unique and stable. Use `maintainer/site`. Never
  change it after publishing: the novels in the library point to it.
- **`origins`**: the sites the source uses, HTTPS only, no path. The first one
  is the page where the script runs. Declare the minimum: the owner sees this
  list before installing.
- **`script`**: address of the `.js`. It can be relative to the `.json` (the
  most practical: both in the same folder).
- **`sha256`**: of the exact `.js` file. `sha256sum site-x.js`.
- **`lang`**: language of the content. A source in the language the reader
  translates into doesn't go through automatic translation.

  A site in several languages lists them all: one `@lang` line each in the
  script header, or a list (`"lang": ["en", "pt-BR"]`) in the `.json`. The app
  then makes **one source per language** out of the same script ("Site · EN",
  "Site · PT-BR"), each with its own id (the source's id plus the language,
  like `your-name/site-x-pt`) and its own page to run on. The script learns
  which one it is from the global `SOURCE_LANG` (`"pt-BR"`, as written in the
  header). Which languages show up in search is the reader's choice, in
  Content and filters. List only the languages worth offering: each one that
  is on costs a page in the internal browser.

The app accepts the repository by HTTPS address or by files chosen on the
device (the `.json` and the `.js` files together). In both cases it checks the
`sha256`.

### A source in a single file

To hand a source to someone without hosting anything, the `.js` can describe
itself, with a header at the start of the file:

```js
// ==ShokoSource==
// @id      your-name/site-x
// @name    Site X
// @lang    pt-BR
// @version 1
// @origin  https://site-x.example
// ==/ShokoSource==
registerSource({ /* … */ })
```

The fields are the same as in the `.json` and go through the same checks; use
one `@origin` per site. Whoever receives the file picks just that file in
Sources → Add source → "Or pick a file from the device". There is no `sha256`
to provide: the app computes the file's own when storing it.

If the same source is also published in a repository, keep the header and the
`.json` identical. A source installed from a file doesn't look for updates: to
change versions, install the new file over it.

## Rules the app enforces

A result that doesn't follow these rules is rejected whole, with the message
in Advanced → Error logs:

- Chapter URLs, `latestChapterUrl` and `url` must be **absolute, HTTPS and
  from one of the `origins`**.
- A `coverUrl` outside the `origins` is discarded (the novel is left without a
  cover).
- No repeated chapter URL in the list.
- `key` and `title` cannot be empty.
- Each call has **60 seconds**.
- The page only navigates within the `origins`. In the internal browser
  that is all that is held: the page's `fetch`, pictures and beacons can
  reach any host, so a script that runs there can send requests to other
  sites. Read a script before installing it.

What the script returns is treated as **text**. HTML inside `text` shows up as
text, it is not interpreted: extract the content with `textContent`.

## Good practices

### Stable keys and URLs

- The `key` should be the identifier the site uses in the novel's URL (the
  *slug*), not the title nor a position in the list.
- A chapter's URL is its identity in the app. If it changes, the app thinks it
  is a new chapter. Always normalize the same way (with or without a trailing
  slash, without tracking parameters).
- Build absolute URLs with `new URL(href, BASE).href`, never by concatenating
  text.

### `chapters` and `afterUrl`

- Without `afterUrl`: return the whole list, from first to last.
- With `afterUrl`: return **only the chapters after it**. This is the path of
  the background check, which runs several times a day for each novel; if the
  site paginates the index, read from the end to the beginning and stop at the
  page that contains `afterUrl`.
- If `afterUrl` no longer exists on the site, return the whole list. The app
  ignores the chapters it already has.
- An empty list with `afterUrl` means "nothing new" and is correct.

### Errors

- **Throw an error, don't return empty.** `throw new Error('HTTP 503')` becomes
  a clear line in the logs; an empty list becomes "no results" and hides the
  problem.
- Check `response.ok` on every `fetch`.
- A page without what you expected (no title, no text) is an error: the site
  probably changed. Say what was missing in the message.
- Don't catch errors to "carry on anyway". Half a chapter list is worse than
  none.

### Respect the site

- Make the minimum number of requests: one per operation when possible.
  `chapter` is called once per downloaded chapter.
- If the site rate-limits (search every N seconds, HTTP 429), handle it: wait
  and try **once**; if it insists, throw an error. The example does this in
  search.
- Don't parallelize dozens of requests to build an index. In series it is
  slower and doesn't take anyone down.
- The app already waits 1 second between chapters when downloading and between
  novels when checking; don't add long pauses of your own (the deadline is
  60 s).

### Never freeze the page

- All the work must be asynchronous (`await`). A call that keeps the engine
  busy for 10 seconds without waiting on anything is interrupted and fails. A
  call that runs out of its time (a loop that awaits and never ends, too)
  restarts the source's engine: the source's other calls running at that
  moment fail with it. In the internal browser, a loop that never ends
  (`while (true) {}`) freezes the whole browser: the app detects it,
  **disables the source** and tells the owner to reopen the app.
- Don't use `alert`, `confirm`, `prompt`, nor navigate the page
  (`location = …`). Don't open windows.
- Don't leave timers or listeners hanging between calls.

### No state between calls

- Each function must work on its own. The page can be reloaded at any moment
  (the app re-injects the script), and the background check runs in a process
  separate from the open app.
- Don't store anything in `localStorage`, cookies of your own or global
  variables that a following call would need.

### Chapter text

- One paragraph per block, separated by `\n\n`. Discard empty paragraphs.
- Remove what isn't story: site notices, "read at …", buttons, ads. Do this by
  selector, not by guessing from the text.
- Don't translate or rewrite. The app has its own translation, and it is the
  owner's choice.

### Browser verification (Cloudflare)

Don't try to get around it. If the site responds 403 or 503 with a challenge,
the `fetch` fails, you throw the error normally, and the app moves the source
to the internal browser and offers the owner the verification screen on the
source's site. After it, the cookies are valid for the script, in the browser
and, when the site accepts the clearance from the app too, directly.

The app recognizes the Cloudflare challenge on its own. If the site has its
own verification (a "checking the browser" page in another format), signal it
by marking the error:

```js
throw Object.assign(new Error('the site asked for verification'), { blocked: true })
```

With `blocked: true` the app offers **Verify** and flags the source in
Explore. Operations are tracked separately for the loaded source. A
successful Latest request cannot clear a blocked Popular request. The
globe in a catalog opens the first origin in the shared WebView. Returning
refreshes the catalog or repeats the active search. Retry the affected
operation to clear the warning.

### Versions

- Any change to the `.js` requires a new `sha256` and a higher `version` in
  the `.json`.
- The app never updates on its own: it shows "Version N available" on the
  Sources screen and only switches when the owner confirms, seeing the sites
  the new version uses.
- Changed the `origins`? Say why somewhere the owner will read. It is the
  change that most deserves suspicion.
- Don't change the `id` nor the format of the `key`s and chapter URLs between
  versions: that leaves already-added novels orphaned or with duplicated
  chapters.

### Privacy of whoever uses it

The source receives what the person searches for and the novels they open.
Don't send that anywhere besides the source's site: no statistics, no server
of yours in the middle. The app cannot prevent requests to other domains, and
that is why the list of `origins` and the code are visible to whoever
installs.

## How to test

1. **Syntax:** `node --check site-x.js`.
2. **In the computer's browser:** open `https://site-x.example/robots.txt`,
   open the console and paste:

   ```js
   let source; const registerSource = (ops) => { source = ops };
   // …paste the contents of the .js here…
   await source.search('some title')
   await source.novel('the-key-that-came-back')
   (await source.chapters('the-key')).length
   await source.chapter('https://site-x.example/…/chapter-1')
   ```

   It is the same environment in which the app runs the script.
3. **In the app:** copy the `.json` and the `.js` to the phone and install via
   "Or pick a file from the device" (select both files). Search, add a novel,
   read a chapter and run Advanced → "Test the background check". Errors
   appear in Advanced → Error logs with the source's name.
4. **Without touching the screen:** `tool/probe/` installs a separate app that
   runs the example script end to end and writes the result to logcat. It
   serves as a model for testing yours.

Before publishing, check:

- [ ] `search` with a term that doesn't exist returns `[]`, without error.
- [ ] `chapters` returns in ascending order and with no repeated URL.
- [ ] `chapters(key, secondToLastUrl)` (the second-to-last chapter's URL)
      returns exactly one chapter.
- [ ] `chapter` returns only the story, with paragraphs separated by `\n\n`.
- [ ] Every returned URL is HTTPS and from one of the `origins`.
- [ ] The `sha256` in the `.json` is that of the file you are going to publish.
