# Shoko example source

This directory **does not ship in the app**. It shows what a script source
looks like, is used to test installation from a repository on the device, and
is the freewebnovel.com source for whoever wants that site: the app itself
carries no site.

- `freewebnovel.js` — the source: registers `search`, `novel`, `chapters` and
  `chapter` with `registerSource({...})`, plus the optional operations (lists
  for Explore, the chapter list in pieces, a novel from its link).
- `shoko.json` — the repository: lists the sources, the sites each one uses
  (`origins`), the script address and its `sha256`.

For a site with early access, `novel(key)` can also return
`lockedChapters: [{title: 'Chapter 49', url: 'https://example.org/chapter/49'}]`.
Use the actual site's origin and keep `latestChapterUrl` at chapter 48 until
chapter 49 is free. The example source only lists readable chapters.

## How to test on the device

**From a file (the simplest way):** copy `freewebnovel.js` to the phone. In
the app: **Profile → Sources → Add source → Or pick a file from the
device**, and select the `.js`. It describes itself in the
`==ShokoSource==` header, so the `.json` is not needed. A source installed
this way has no automatic updates (install the new file to change the
version).

**From an address:** the app only accepts a repository and script over
**HTTPS**. Two simple ways:

1. **Host the two files together** anywhere that serves static files over
   HTTPS (a server of your own, a static page). The `script` in `shoko.json`
   is relative, so the two just need to be in the same folder.
2. **From your own computer, through an HTTPS tunnel:**

   ```sh
   cd tool/sources-example
   python3 -m http.server 8000
   # in another terminal, an HTTPS tunnel to port 8000, for example:
   cloudflared tunnel --url http://localhost:8000
   ```

   The tunnel shows an `https://….trycloudflare.com` address.

In the app: **Profile → Sources → Add source**, paste
`https://<your address>/shoko.json`, check the summary ("1 source · EN",
`freewebnovel.com`) and tap **Add 1 source**.

Then, in **Explore**, the search and the Popular/Latest lists come from
freewebnovel.com. A novel added through it is read, downloaded and checked in
the background by the script.

## Writing your own

The full guide, with the rules and best practices, is in
[`docs/sources.md`](../../docs/sources.md). In short:

```js
registerSource({
  async search(query)           { return [{ key, title, coverUrl }] },
  async novel(key)              { return { title, coverUrl, latestChapterUrl,
                                           author, status, synopsis, url } },
  async chapters(key, afterUrl) { return [{ title, url }] },  // ascending order
  async chapter(url)            { return { title, text } },   // paragraphs split by \n\n
})
```

- The script runs on a page of the **first** origin in `origins`
  (`<origin>/robots.txt`), with the browser's `fetch` and `DOMParser`.
- `key` is the novel's identifier within the source; chapter URLs must be
  absolute, stable, HTTPS and from one of the `origins`.
- With `afterUrl`, return only the later chapters; if it no longer exists,
  return the whole list.
- `url` in `novel()` is optional (it enables "Copy the novel link").
- Each call has 60 s. Throwing an error (`throw new Error('…')`) shows up in
  Advanced → Error logs with the source name.
- The same `id` coming from another repository is rejected.

## Changed the script?

The app checks the `sha256` on install. After editing the `.js`:

```sh
sha256sum freewebnovel.js   # paste the result into "sha256" in shoko.json
```

and bump `version`: the app shows "Version N available" on the Sources screen
and only updates when the owner taps update. (`flutter test` flags it if this
example's `sha256` goes stale.)
