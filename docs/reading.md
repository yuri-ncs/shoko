# Reading with Shoko

## Start with a site or a local file

For online reading, open **Profile → Sources → Add source**. Choose a
trusted JavaScript file or enter a repository address. The
[source directory](../tool/sources/README.md) lists the available scripts
and languages. To update a standalone script, install its newer file
with the same source ID. Removing a source can leave library entries
without a way to fetch chapters.

For offline books, open **Profile → Import a book**. TXT files can be up
to 16 MiB. EPUB and CBZ archives can be up to 256 MiB, with additional
limits on extracted content. Shoko follows the EPUB reading order and
extracts text. A CBZ becomes one chapter with images in natural filename
order. Individual CBZ images can be up to 24 MiB.

Backups include imported text and comic pages. Keep the original files
for older backups. If a restored book has no content, import the same
file again to reconnect it with its library entry. Editing the file
changes its identity. See [WebDAV backup and sync](webdav.md) for what
travels between devices.

## Find a title in Explore

The directory shows each enabled source, its language and its content
type. The main search checks all enabled sources. Tap a source to search
just that site, browse **Popular** or **Latest**, or paste a supported
title or chapter link. Opening the directory does not fetch every catalog.

| What you see | What to do |
| --- | --- |
| A source is missing | Check that it is installed, enabled and included in your content languages. |
| Initials instead of an icon | You can still open the source. Shoko uses initials when it cannot read a site icon. |
| Verification required | Tap **Verify**, complete the site check and tap **Done**. Retry the operation that failed. |
| The catalog is empty | Try a title search. Some sources only support search. Use the globe to inspect the original site in the in-app browser. |
| Titles appear without covers | Open the site with the globe and return to refresh. A separate image host may be unavailable. |

## Read or listen

Open **Aa** to find text within a chapter, change edge taps or enable
**Only for this book** for supported preferences. The remaining time in
the footer assumes 220 words per minute.

Auto-scroll pauses while the app is inactive. It waits for a translation
to finish before advancing and gives short chapters reading time even
when they fit on the screen. Closing the reader returns brightness control
to Android.

Use **Read aloud** for narration and Android media controls for background
playback. Resuming repeats the current paragraph. The **Sleep timer** stops
narration or auto-scroll at the chapter boundary or after 15, 30 or 60
minutes. A timed countdown continues across chapter changes.

## Translate text and manga

Choose a translator in **Profile → Translation**. On-device translation uses
ML Kit. A configured AI endpoint receives text for translation. Set the
number of chapters to translate ahead to 0, 1, 3 or 5.

On a saved novel, open **Translation glossary** to set preferred terms
for future translations. Use **Aa → Compare texts** to inspect the
original and translation. Retry a paragraph when the two versions align.

The manga reader supports vertical strips and individual pages. Enable
**Two-page spreads** for landscape or tablet reading. **Image adjustments**
controls margin trimming, contrast, saturation and sharpness. Use **Reset
image adjustments** to restore the defaults. Once a page has loaded,
**Translate page** recognizes Latin-script text locally and passes that
text to your selected translator. Recognition is experimental.

## Understand reading statistics

Open **Profile → Reading statistics**. The examples below use fictional
books and Portuguese labels in the dark and light themes.

<img src="images/reading-stats.png" width="300" alt="Seven days of chapter counts with book-shaped bars and the most read books">
<img src="images/reading-stats-month.png" width="300" alt="Monthly calendar with more intense color on days with more chapters">

- **7 days** shows today and the preceding six local calendar days. Each
  bar represents one day. **Month** shows a calendar with reading intensity.
- Use the arrows to compare periods. Tap a day for its exact count and
  tap it again to return to the peak day. The latest tied day wins.
- **Most read** ranks up to three books by chapters opened in the selected
  period. Ties favor the most recently opened book. Tap a book to open it.
- **All history** keeps the same totals as you change periods. A chapter
  counts once, on its most recent opening date. Reopening it can move it
  from one period to another. Finished counts use saved reading progress.

Anonymous reading adds no history. The history button opens the underlying
records. Clearing history removes those statistics while preserving the
reading progress of your books.
