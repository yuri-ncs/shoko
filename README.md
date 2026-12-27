# Shoko

A web novel and manga reader for Android, built with Flutter. Shoko keeps a
library of the novels and manga you follow, reads them inside the app, tells
you when a new chapter comes out, and works without a Shoko account.
You can optionally connect your own WebDAV folder for backup and progress sync.

The name is 書庫 (*shoko*), Japanese for "library stacks".

## Getting started

1. Install the Android app. For a build from this checkout, follow [Building](#building).
2. Open **Profile → Import a book** to read a local file, or install a
   [source script](tool/sources/README.md) under **Profile → Sources → Add source**.
3. In **Explore**, tap a site to browse its catalog or use the main search
   field to search all enabled sources. Open a result and add it to your library.

See the [reader guide](docs/reading.md) for controls, statistics and
troubleshooting, and the [change log](CHANGELOG.md) for changes through 1.6.3.

## What it does

- **Library** — shelves (Reading / Planned / Finished) plus your own
  categories, search and filters, multi-select, reading history, anonymous
  mode and hidden categories.
- **Reader** — open **Aa** to search a chapter, customize edge taps, or keep
  layout changes specific to one book. The footer estimates remaining time
  at 220 words per minute. Auto-scroll and narration can stop at the end of
  a chapter or after 15, 30, or 60 minutes. Narration can continue in the
  background with Android media controls. Resume repeats the current paragraph.
- **Manga** — chapters made of pictures, read as a strip or page by page,
  with zoom, downloads, optional two-page spreads, margin trimming, and image
  adjustments. Experimental OCR recognizes Latin text on a selected page
  locally and sends the extracted text to your chosen translator.
- **Local files** — use **Profile → Import a book** for TXT, text-based EPUB,
  or CBZ. Keep the originals so you can reimport them after restoring a
  backup.
- **Reading statistics** — switch between seven-day activity and a monthly
  calendar, inspect a day, and open the three most read books in a period.
  Lifetime totals remain visible below the period breakdown.
- **New chapter alerts** — a periodic background check, rich notifications
  with actions, daily or weekly digest, quiet hours, and an in-app inbox.
- **Offline** — chapters are downloaded ahead and stored one gzip file each;
  a pausable queue, Wi-Fi only option, and storage clean-up.
- **Translation** — chapters translated on the device (ML Kit) or by an AI
  server you configure (OpenAI-compatible or Ollama-style endpoint), stored
  next to the original. Use a per-book glossary for future translations,
  choose 0, 1, 3, or 5 chapters to translate ahead, and open **Aa → Compare
  texts** to review translations or retry an aligned paragraph.
- **Installable sources** — add JavaScript files from a trusted repository or
  device storage. Shoko checks repository downloads against the published
  SHA-256 digest. A standalone script has no independent digest to check.
- **Missing chapter detector** — spots gaps in the numbering of a novel's
  chapter list.
- **Backup** — export/import of library, progress and settings, optional
  automatic local backups, and manual [encrypted WebDAV backup and progress
  sync](docs/webdav.md).
- **Privacy** — PIN or fingerprint lock, hiding the app in the app switcher.
- **Appearance** — system, light, dark and AMOLED themes, accent colours and
  alternative app icons.
- **Languages** — English and Portuguese (Brazil).

## How sources work

Shoko ships with **no source**: the app carries no code for any site. A site
comes from a script the reader installs, which registers four functions —
`search`, `novel`, `chapters` and `chapter` (a manga source registers `pages`
instead of `chapter`). Scripts run in the app's own
JavaScript engine (QuickJS) with a plain HTTP connection and a DOM written in
JavaScript, as Mihon runs its extensions; a site that demands a browser check
moves its source to an invisible WebView, where the check can be solved.
The script only ever receives the search text, novel keys and URLs; it has no
access to the library or any other app data.

- [`docs/sources.md`](docs/sources.md) — the guide to writing a source.
- [`tool/sources-example/`](tool/sources-example/) — a complete working
  example with its repository file.
- [`tool/sources/`](tool/sources/) — sources written for Shoko (not bundled in
  the app) and a script to test a source on a computer with headless Chrome.

## Building

Use Flutter 3.50 or newer with Dart 3.12.1 or newer, the Android SDK and JDK 17.
Android is the only platform.

```sh
flutter pub get
flutter run                 # debug build on a connected device
flutter devices
flutter test integration_test -d emulator-5554
flutter build apk --release --split-per-abi
```

Replace `emulator-5554` with your test emulator ID. Use a dedicated emulator
for integration tests because Flutter can uninstall the app and erase its data.
Run these tests before every APK build. The APKs in
`build/app/outputs/flutter-apk/` target ARM64, 32-bit ARM and x86-64.
Use `app-arm64-v8a-release.apk` for an ARM64 phone. Configure a release key
before distribution. This checkout signs release builds with the debug key.

## Tests

```sh
flutter analyze
flutter test
flutter test integration_test -d emulator-5554
```

The Android suite exercises SQLite, media controls, local text import,
chapter search, browser verification, auto-scroll and Latin-script OCR.
For a live background playback check,
install an English TTS voice and run
`flutter test integration_test/android_audio_test.dart -d <android-device> --dart-define=SHOKO_LIVE_TTS=true`.
Press Home during the first paragraph. Return to Shoko just after the second
chapter finishes. The test checks that both chapters ran with the reader in
the background and the second one is visible on return.

The JavaScript engine and manga source tests need the
native library, which the `jsf` package ships for Windows. Point
`JSF_LIBRARY_PATH` at it, or those tests are skipped:

```powershell
$env:JSF_LIBRARY_PATH = "$env:LOCALAPPDATA/Pub/Cache/hosted/pub.dev/jsf-1.2.1/windows/jsf.dll"
flutter test
```

`test/screens_test.dart` is a tool rather than a regression test: it renders
the app screens to `test/screens/*.png` with made-up data, with no device or
emulator, for visual review. It only runs when asked:

```sh
flutter test test/screens_test.dart --update-goldens
```

[`tool/probe/`](tool/probe/) builds a separate app that runs a source script
for real on a phone, without touching the installed Shoko's data.

## Project layout

| Path | What is there |
|---|---|
| `lib/` | The app. Screens are the `*_page.dart` files; `db.dart` is the SQLite layer, `checker.dart` the background check and downloads, `script_source.dart` and `source_*.dart` the installable sources, `translator.dart` the translation, `l10n.dart` and `l10n/` the app languages. |
| `test/` | Unit and widget tests. Sources are tested with fake runners and made-up sites, not saved copies of real pages. |
| `tool/` | Source scripts, the example source and the device probe. |
| `integration_test/` | Android checks for storage, playback, the reader and Explore. |
| `docs/` | Reader, source and WebDAV guides, design specs and original plans. |
| `design/` | The design guide and screen mockups the UI follows. |
| `android/` | The Android project. |

## Adding a language

English is the text written in the code: every UI string goes through
`t('English text')` from `lib/l10n.dart`. A language is a map from the English
text to its translation, like the files in `lib/l10n/`, registered in
`lib/l10n.dart` and listed in `lib/language_page.dart`.
