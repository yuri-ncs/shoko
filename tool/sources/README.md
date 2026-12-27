# Sources

Source scripts written for Shoko. **Nothing here ships inside the app**: each
`.js` is installed by whoever wants it, in Sources → Add source → "Or pick
a file from the device". The guide to writing one is in
[`docs/sources.md`](../../docs/sources.md).

| Source | File | Site | Language |
|---|---|---|---|
| freewebnovel | [`../sources-example/freewebnovel.js`](../sources-example/freewebnovel.js) | freewebnovel.com | English |
| Ranobes | `ranobes/ranobes.js` | ranobes.top | English |
| MangaDex | `mangadex/mangadex.js` | mangadex.org | English and Portuguese (manga) |
| Asura Scans | [asurascans.js](asurascans/asurascans.js) | asurascans.com | English (manga) |
| MangaNato | [manganato.js](manganato/manganato.js) | www.manganato.gg | English (manga) |

Update the installed scripts through Add source to load more Popular and
Latest results as you scroll. Pull down to refresh the current list.
Older versions of the app still receive the first page.

## Asura Scans and MangaNato

Install each JavaScript file separately. Both sources support search,
Popular, Latest and pasted title or chapter links. If the site asks for a
browser check, use **Verify** in Shoko.

- Asura Scans reads public links under `/comics/` and numbered page images.
  When a direct request triggers verification, the source opens the public
  page in Shoko's WebView. Import the new script through Add source and
  refresh existing titles. Early access chapters appear separately until free.
- MangaNato reads its chapter index in batches and uses the site origin as
  the image referrer. If autocomplete requests verification, an exact title
  can still match the public title page. Shoko 1.5.3 and later include the
  site origin as the referrer for covers on approved image hosts.

Run `flutter test test/manga_sources_test.dart` with QuickJS configured to
check both source headers and parsers against synthetic responses.

## MangaDex

- A manga source: search, Popular, Latest, the manga's page, chapters with
  dates, reading, and adding by pasting a link.
- It uses MangaDex's public API, the one the site offers to other apps, under
  its rules: no ads or paid features around its content, and credit to
  MangaDex and to the groups that translate.
- One file for every language: each `@lang` line in its header becomes a
  source in the app ("MangaDex · EN", "MangaDex · PT-BR"). To offer another
  language MangaDex has, add a line.
- Some well-known titles have no chapters hosted on MangaDex in a language
  (they point to the publisher's site instead): opening one says so.
- When several groups translated the same chapter, the list keeps the first of
  each number.

## freewebnovel

- Search, Popular, Latest, novel page, chapters and reading; adding a novel
  by pasting its link.
- It is also the example the guide points to, so it lives in
  `tool/sources-example/` together with its repository file.
- A novel opens whole with one request: the chapter list is worked out from
  the novel's own page (a chapter's address is its number) and the site's
  index, read slowly afterwards, fills in the titles.
- Its id is plain `freewebnovel`: the app's own code used to read this site,
  and novels added back then carry that id. They work again once this file is
  installed.

## Ranobes

- Search, Popular (ranking), Latest, novel page, chapters with dates and
  reading.
- The chapter list is handed over in pieces (`chapterPage`): the site lists
  25 chapters per request, so a long novel opens with the oldest and the
  newest ones while the rest arrives.
- The site has one domain per language with the same structure. For Russian,
  change `@origin` in the header to `https://ranobes.com`, `@lang` to `ru`
  and the `@id` (for example `shoko/ranobes-ru`).
- The site throttles bursts of requests: it answers 429/503 and, if they keep
  coming, starts showing a "checking your browser" page. The script waits and
  retries; when it hits the verification page, it tells the app, which offers
  "Verify".
- Checked end to end against `ranobes.com` with `test.mjs`. The English
  domain sits behind Cloudflare and can only be tested on the device.

## Testing a source on the computer

`test.mjs` runs the script in a headless Chrome, on a page of the site
itself — the same environment as the app — and shows the result of each
operation:

```sh
google-chrome --headless=new --remote-debugging-port=9333 \
  --user-data-dir=/tmp/shoko-chrome about:blank &
node tool/sources/test.mjs tool/sources/ranobes/ranobes.js https://ranobes.com doomsday
```

Take it easy: running the test several times in a row trips the site's limit.
