# Sources

Source scripts written for Shoko. **Nothing here ships inside the app**: each
`.js` is installed by whoever wants it, in Sources → Add source → "Or pick
a file from the device". The guide to writing one is in
[`docs/sources.md`](../../docs/sources.md).

| Source | File | Site | Language |
|---|---|---|---|
| Ranobes | `ranobes/ranobes.js` | ranobes.top | English |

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
