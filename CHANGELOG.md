# Shoko change log

## 1.6.6

- Review a `.shoko` backup in Shoko before restoring it from Android or the app.
- Check GitHub Releases daily and download verified APKs over Wi-Fi.
  Installation requires confirmation.
- Sign production builds with a dedicated release key. Back up your data
  before switching from a debug-signed installation.

## 1.6.5

- The size of the app text can be changed in Appearance: small, default,
  large or larger. The text of the chapters keeps its own size, in the reader.
- Restoring a backup applies its theme and text size right away.
- The Asura Scans script (version 5) adds titles, opens chapters and
  downloads again: the site stopped letting its pages load the way the script
  read them. Import it again through Add source.

## 1.6.4

- Removing a title from the library on its page keeps the page open: it can
  still be read, checked for new chapters and added back. Leaving the page
  without adding it back deletes it.
- A title removed while the new-chapter check or a download is running no
  longer gets notifications or more downloads.

## 1.6.3

- Manga strips hold the scroll at a page that is still loading, and keep
  their place when pictures arrive. They no longer jump to the end or back
  to the first page. A page that failed to load lets the scroll through.
- The library can be sorted by "Recently updated".
- The Ranobes script (version 6) asks for site verification when the site
  shows a captcha. Import it again through Add source.

## 1.6.2

- Popular and Latest load more titles near the end of the list, with
  updated source scripts.

## 1.6.1

- Early access chapters show as unavailable until the site releases them.

## 1.6.0

- Explore weekly reading patterns and active days, inspect a monthly
  calendar and open the most read books for a period. The
  [reader guide](docs/reading.md) explains the counts and includes previews.

## 1.5.4

- Explore can use a site icon linked from its home page when the default
  favicon is empty, including MangaNato's WebP icon.

## 1.5.3

- Covers on approved external image hosts receive the site origin as a
  referrer. This restores MangaNato covers in Popular and Latest.

## 1.5.2

- Source tiles flag pending browser checks. The globe opens the site in
  the shared WebView. Returning refreshes the catalog or active search.

## 1.5.1

- Explore opens with source tiles, languages and content types. Catalog
  requests start when a site is opened. Search works globally or per site.

## 1.5.0

Changes since 1.1.3 include the following.

- **Novel reader** — background narration, media controls, a sleep timer,
  chapter search, per-book preferences and remaining reading time.
  Auto-scroll handles backgrounding, partial translations and short
  chapters. Leaving the reader restores system brightness.
- **Translation** — per-book glossaries, translation comparison, paragraph
  retries and configurable translation ahead.
- **Manga** — two-page spreads, image adjustments, local Latin-script
  recognition and separate Asura Scans and MangaNato scripts.
- **Library** — local EPUB, TXT and CBZ import, history totals, file-backed
  covers, consistent category renaming and cleanup of read manga chapters.
- **Backup** — optional [encrypted WebDAV snapshots and progress sync](docs/webdav.md).

## Upgrading from 1.1.3

Back up the library and keep original imported files. Install an APK for
the same application ID and signing key. Shoko upgrades its SQLite
database on open. Schema 21 moves cover images out of database rows and
schema 22 adds glossary storage. Site scripts are installed separately
and keep their existing identities.
