# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Shoko is a web novel and manga reader built with Flutter, for Android only. Everything runs on the phone: there is no backend and no account (WebDAV backup to the user's own server is optional). The app carries **no code for any site**. Every site comes from a JavaScript source script that the user installs.

## Commands

```sh
flutter pub get
flutter run                                         # debug build on a connected device
flutter build apk --release --split-per-abi         # signed with the debug key
flutter analyze
flutter test
flutter test test/db_test.dart                      # one file
flutter test test/db_test.dart --name "migrat"      # tests whose name matches
flutter test integration_test -d <device>           # on Android itself; before every APK
```

- `integration_test/` checks what only Android's SQLite does (a row over 2 MB fails the whole query, 999 values per statement on Android 11 and older); `test/` runs desktop SQLite and can't see it. Run it before every APK. The emulator here is `shoko`: `flutter emulators --launch shoko`. Never run `integration_test` on the user's phone: Flutter can uninstall the app when it ends, and the library goes with it.

- `test/direct_runner_test.dart`, `test/engine_shortcuts_test.dart` and `test/manga_sources_test.dart` need the QuickJS native library from the `jsf` package. Without it their engine tests are **skipped**, and the run still passes. Run them on this Windows machine like this:
  `JSF_LIBRARY_PATH="$LOCALAPPDATA/Pub/Cache/hosted/pub.dev/jsf-1.2.1/windows/jsf.dll" flutter test` (Bash; in PowerShell set `$env:JSF_LIBRARY_PATH` first)
- `test/screens_test.dart` is a tool, not a regression test. It renders every screen to `test/screens/*.png` with made-up data, and only runs when you pass `--update-goldens`.
- Source scripts: check syntax with `node --check file.js`. To run a script against the real site, use `tool/sources/test.mjs` with headless Chrome (the steps are in `tool/sources/README.md`). `tool/probe/` builds a separate app (`app.shoko.shoko.probe`, built with `--android-project-arg probe=1`) that runs a script end to end on a phone and writes the results to logcat.

## Architecture

### Sources (the core of the app)

- `lib/source.dart`: the `Source` interface. No screen or background task talks to a site directly; everything goes through this interface. `PagedSource` (the chapter list delivered in pieces through `chapterPage`), `PagesSource` (manga, where chapters are pictures), `ListingSource` (Explore's Popular and Latest, a page at a time) and `LinkSource` (adding a novel by its link) are optional extensions.
- `lib/sources.dart`: `loadSources(db)` builds the global `sourceRegistry` from the `sources` table. It runs when the app opens, in the background task, and whenever the sources change. A script with several `@lang` header lines becomes one source per language, with id `<id>-<lang>`.
- How a script runs: a `SourceRunner` (`lib/direct_runner.dart`) tries a `DirectScriptRunner` first. That runner uses QuickJS through `jsf`, and loads the linkedom DOM from `assets/js/dom.js` only when a script needs it.
  - **Each source's engine runs on its own isolate (`_Engine`).** Parsing a big page takes about a second of CPU, and on the UI isolate it froze the screen. The script's `fetch` is relayed back (`_Relay`) to `SiteTransport` on the spawning isolate. `SiteTransport` makes plain HTTP calls, only allows the source's declared origins, and shares one cookie jar.
  - The prelude `_browserBasics` replaces the engine's slow JavaScript `URL` and `TextDecoder` with fast paths for already-canonical input, and falls back to the full versions otherwise. `test/engine_shortcuts_test.dart` checks that the results are identical; keep it passing, because a chapter URL is its identity.
  - A call that runs out of time drops its engine, and the next call starts a fresh one. An answer over 16 MB (`_maxAnswerBytes`) fails the request. When a source is updated or removed, its old runner is disposed: a screen or download still holding it gets "the source was updated or removed" instead of starting a new engine.
  - Long results (thousands of chapters) are decoded (`_decode`) and validated (`checkChaptersApart`) with `Isolate.run`. When a call fails with `ScriptError.blocked` (a Cloudflare challenge, or the script throwing `{blocked: true}`), or the script header says `// @engine browser`, the runner switches to `WebScriptRunner` (`lib/script_source.dart`). That runner uses a hidden WebView opened on `<first origin>/robots.txt`, through `HiddenPage` in `lib/browser_client.dart`. The source stays in the browser until the app restarts.
- `lib/script_source.dart` `ScriptSource` turns script results into models. Every result goes through the `check*` validators in `lib/source_repo.dart`, which is the trust boundary: results must use HTTPS, stay within the declared origins, and respect size and count limits. A result that breaks a rule is rejected whole.
- Installing: `lib/source_install.dart` reads a repository `.json` (from a URL or from local files) and checks each script's sha256. It can also read a single `.js` file with a `// ==ShokoSource==` header. Updates are only offered, never applied automatically.
- Imported books (`lib/book_import.dart`: EPUB, TXT, CBZ) are novels with source `local-book` or `local-cbz` and **no `Source` in the registry**; the slug is the file's sha256, so importing the same file again fills in what is missing. Their chapter files are the only copy in the app: anything that checks, migrates, frees or deletes chapters must leave them out, with `isLocalBook` (`lib/sources.dart`) in Dart and `source NOT IN ('local-book','local-cbz')` in SQL. To choose the reader, use `readsPages(id)`, which also answers for them.
- Early-access chapters (`lockedChapters` in the script's `novel`) are not rows in `chapters`: they are a URL-to-title JSON in `novels.locked_chapters`, rewritten by `Db.saveMeta`.
- The script contract is documented for script authors in `docs/sources.md`. **If you change the contract, update that guide and `tool/sources-example/` in the same change.** Scripts in `tool/sources/` are not bundled in the app.

### Data and background work

- `lib/db.dart`: one sqflite database (its schema version is in `Db.open`). Chapter text is **not** stored in the database; each chapter is a gzip file in a folder next to it. A downloaded manga chapter is one picture file per page in `<novel>/<chapter>/`, and its gzip file holds only the page count. The UI and the Workmanager task open the same file with `singleInstance: false`.
- Pictures are files, never database rows. A cover is `<novel>/cover-<hash>` next to the chapters (`Db.saveCover`), named in `novels.cover_file`; `NovelRow.cover` is that `File`. Up to version 20 covers were BLOBs in the novel's row: every library listing carried them, and on Android a row over 2 MB fails the whole query, so one big cover took the library down. The old column stays, emptied at open (`_moveCoversToFiles`). The name comes from the bytes so a new cover gets a new path: screens cache images by path.
- A category's name is stored in the novels and in several settings (the list, hidden, download, "add new novels to"). Rename or delete it only through `Db.renameShelf`; a new setting that stores one goes in `_renameShelves` and its test.
- Every settings key is in `keptOnReset` (`lib/db.dart`, what "Reset settings" keeps) or in the reset list of `test/settings_keys_test.dart`. A new key fails that test until you choose.
- Reading progress has two layers. The novel's pointer (`pointer_ord`, `pointer_offset`, `pointer_done`) is the furthest chapter opened: "Continue" and "download next" work from it. Each chapter also has `chapters.progress`, from 0 to 1. A chapter counts as read only when it reached the end (`progress >= 1`). When `progress` is NULL the chapter goes by the pointer: read if it comes before it. Opening a later chapter leaves the earlier ones unread. "Read to here" and "mark novel read" reset every chapter to NULL. Use `NovelRow.progressOf` / `isRead` in Dart, and `_isRead` (`lib/db.dart`) for the same rule in SQL (the Unread filter, Storage's "already read"); the unread-count SQL in `_novelCols` is written apart, to count by index ranges. `db_test` checks they all agree with `isRead`.
- Chapter lists (the novel page, the reader's chapter sheet) never load every chapter: `ChapterWindow` (`lib/chapter_window.dart`) reads a count and pages of 200 rows through `Db.chapterPage`. The Unread filter is SQL in `Db._kept` that mirrors `isRead`; `db_test` checks they agree, so change both together.
- To add a schema version: bump `version`, add an `if (from < N)` step in `onUpgrade`, **and also run that step in `onCreate`**, because a fresh install replays the migrations there. Cover it in `test/migration_test.dart` or `test/db_test.dart`.
- Backups (`Db.exportData` / `Db.importData`) name their columns one by one. A new column that holds the user's state (per novel or per chapter) must be added there too, and a backup made before it must still restore, with the default.
- `lib/webdav_backup.dart` uploads that same export, without the settings, and syncs progress in a separate file. Both are encrypted on the device, and writes use the ETag so another device's file is never overwritten blindly. Progress is matched by source + slug and chapter URL, never by `ord`, and only moves forward. Details in `docs/webdav.md`.
- Reading statistics (`Db.readingStats`) have no table of their own: they are counted from `history`, which holds one row per chapter (rereading moves it to the new day).
- A query with an `IN (...)` list over user selections goes through `Db._chunks`: SQLite on Android 11 and older takes at most 999 values per statement.
- Show a chapter's name with `chapterName` / `chapterNo` (`lib/db.dart`). The source's title carries the site's real number; `ord` is only the place in the list and drifts after a prologue or a "10.5".
- Values stored in the database and in settings are English strings, such as the shelf names `'Reading'` and `'Planned'` in `lib/l10n.dart`. They are translated only for display, through `storedLabel`.
- `lib/checker.dart`: the new-chapter check, downloads, notifications, and the Workmanager `callbackDispatcher`. The dispatcher runs in a separate background isolate, so it reopens the database and calls `loadSources` again; it cannot rely on state held by the UI. `checkAll` starts with the novel checked longest ago, so a run Android cuts short resumes where it stopped; the `_checking` set makes concurrent checks (background, pull to refresh, Updates) split the novels instead of repeating them; downloads take turns through `_downloadTurn`; the background run stops starting new work after 8 minutes (`until`).
- `lib/translator.dart`: translation on the device (ML Kit) or through an AI endpoint in the chat-completions format. The API key lives in secure storage, not in the database or in backups.
- `lib/translation_tools.dart` translates ahead (`warmTranslations`). It and the reader share `inFlightTranslations` and `prefetchingChapterContent`, so a chapter is never fetched or translated twice at once: new code that does either registers there too. Glossary terms are per novel and target language.

### UI and text

- Widgets import `package:material_ui/material_ui.dart`, not `package:flutter/material.dart`. Follow that in new files.
- Screens are the `lib/*_page.dart` files. The design comes from `design/` (`Shoko Guide.dc.html` and the numbered mockups `design/screens/sNN.html`). Code and commit messages often refer to screens by number ("screen 06").
- The app lock (`lib/lock.dart`) is drawn by `lockGate` in `MaterialApp.builder`, above the Navigator, not as a route: a screen pushed while locked (from a notification or a shortcut) opens under it, and no `pop` can close it. Keep it out of the route stack.
- Both readers record an opened chapter through `chapterOpened` (`lib/reader_page.dart`): reading point, history, keep-screen-on, delete-after-reading. A rule for every opened chapter goes there.
- The novel reader opens another chapter only through `_go`. Its route comes in along the gesture (`chapterEntry`): from below in Scroll mode, from the side in Pages, a fade for a jump. Whatever must carry over to the next chapter (reading aloud, auto-scroll) goes through `_go` as a `ReaderPage` argument, and what the reader holds for the screen (wakelock, brightness) is let go in `dispose` only when not `_leaving`.
- In the novel reader, preferences a book can override (layout, gestures) are read and written through `BookPreferences` (`lib/reader_tools.dart`), not `db.getSetting`: a book can have its own values over the app's.
- Reading aloud in the background: `lib/reader_audio.dart` talks to `ReaderAudioBridge.kt` / `ReaderAudioService.kt` over the `shoko/reader_audio` channel. The Kotlin service holds the media notification and controls; the speech itself is `flutter_tts`, driven by the reader.
- Reloading after a page closes: a tab reloads through `libraryChanged`, which `main.dart` bumps on every pop, so it doesn't reload again after its own push. Any other screen reloads in `didPopNext` (`RouteAware` with `pageRoutes`, as `NovelPage` and `HistoryPage` do). Never wait for a pushed `ReaderPage` to reload: the reader replaces itself chapter after chapter, so that wait ends at the first next chapter.
- Bytes from the network are read with `readUpTo` and a limit (`maxPictureBytes` for pictures): pictures come from any HTTPS host a source names.
- A closure passed to `Isolate.run` must not capture a `State` or widget: it fails with "object is unsendable" (v1.1.1 left a novel page black this way). Call a top-level function that receives only plain data, as `lib/gaps.dart` does.
- Every UI string is written in English inside `t('...')` from `lib/l10n.dart`, with `{name}` placeholders. The English text is also the lookup key. When you add or change a string, add its Portuguese entry to the matching `lib/l10n/pt_*.dart` table.

### Tests

- Database tests use `sqflite_common_ffi`: `Db.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi)`, after calling `sqfliteFfiInit()`.
- Source logic is tested with fake `ScriptRunner` subclasses and made-up sites. There are no saved copies of real sites' pages.
- Every fix comes with the test that would have caught it: write it, see it fail, then fix.
- `test/conventions_test.dart` searches the source for mistakes that already shipped once: a `t()` text with no Portuguese, a reload after a push (see above), reader bookkeeping outside `chapterOpened`, `db.history()` outside its screen, network bytes read without a limit, pictures stored in the database. A text search can be wrong about a file: add the file to that rule's exceptions, with the reason.
- `test/big_library_test.dart` builds a library at real size (300 novels, one with 5,000 chapters) and counts SQL statements with sqflite's logger. What a screen reads on every return stays a fixed number of queries; add a count there for a new one.

## Conventions

- Source scripts are verified by sha256 over their exact bytes, and `.gitattributes` forces LF line endings for `*.js` and `*.mjs`. Any change to a published script needs a higher `version` and a new `sha256` in its repository `.json`. Never change a source's `id`, or the format of its keys and chapter URLs: novels already in users' libraries point to them.
- Every APK handed to the user gets a higher `version` in `pubspec.yaml` (the name and the `+build` number) and an entry in `WhatsNewPage.releases` (`lib/settings_page.dart`), with its Portuguese strings, and one in `CHANGELOG.md`. Same version = no way to tell builds apart.
- Known limits are marked in the code with `// shortcut: <limit>, <when to upgrade>`.
- Code, comments and docs are in English. `AGENTS.md` repeats the basics of this file for other agents: change both when a command or convention changes.
- Commit messages: a plain sentence as the subject (no `feat:` prefixes), then a body grouped under short headings that describe the change from the user's side.
