# Sources

Source scripts written for Shoko. **Nothing here ships inside the app**: each
`.js` is installed by whoever wants it, in Sources → Add source → "Or pick
a file from the device". The guide to writing one is in
[`docs/sources.md`](../../docs/sources.md).

| Source | File | Site | Language |
|---|---|---|---|
| freewebnovel | [`../sources-example/freewebnovel.js`](../sources-example/freewebnovel.js) | freewebnovel.com | English |
| Ranobes | `ranobes/ranobes.js` | ranobes.top | English |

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
