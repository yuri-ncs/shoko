# Shoko

A web novel and manga reader for Android, built with Flutter. Shoko keeps a
library of the novels and manga you follow, reads them inside the app, tells
you when a new chapter comes out, and does all of it on the phone: no account,
no server, no sync.

The name is 書庫 (*shoko*), Japanese for "library stacks".

## What it does

- **Library** — shelves (Reading / Planned / Finished) plus your own
  categories, search and filters, multi-select, reading history, anonymous
  mode and hidden categories.
- **Reader** — scroll or pages mode, themes, fonts and spacing, reading
  position saved as you go, automatic advance to the next chapter.
- **Manga** — chapters made of pictures, read as a strip or page by page,
  with zoom and downloads.
- **New chapter alerts** — a periodic background check, rich notifications
  with actions, daily or weekly digest, quiet hours, and an in-app inbox.
- **Offline** — chapters are downloaded ahead and stored one gzip file each;
  a pausable queue, Wi-Fi only option, and storage clean-up.
- **Translation** — chapters translated on the device (ML Kit) or by an AI
  server you configure (OpenAI-compatible or Ollama-style endpoint), stored
  next to the original.
- **Installable sources** — a site is taught to Shoko by a small JavaScript
  file. Sources are installed from a repository address or a local file, and
  are verified by sha256. The app itself comes with none.
- **Missing chapter detector** — spots gaps in the numbering of a novel's
  chapter list.
- **Backup** — export/import of library, progress and settings, with optional
  automatic backups.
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

Requirements: Flutter 3.50 or newer (Dart 3.12), the Android SDK and JDK 17.
Android is the only platform.

```sh
flutter pub get
flutter run                 # debug build on a connected device
flutter build apk --release --split-per-abi # one small APK per CPU type; signed with the debug key, add your own signing config to publish
```

## Tests

```sh
flutter analyze
flutter test
```

The tests of the JavaScript engine (`test/direct_runner_test.dart`) need its
native library, which the `jsf` package ships for Windows. Point
`JSF_LIBRARY_PATH` at it, or those tests are skipped:

```sh
JSF_LIBRARY_PATH=<pub cache>/hosted/pub.dev/jsf-<version>/windows/jsf.dll flutter test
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
| `docs/` | The sources guide, and the design specs and plans the app was built from. |
| `design/` | The design guide and screen mockups the UI follows. |
| `android/` | The Android project. |

## Adding a language

English is the text written in the code: every UI string goes through
`t('English text')` from `lib/l10n.dart`. A language is a map from the English
text to its translation, like the files in `lib/l10n/`, registered in
`lib/l10n.dart` and listed in `lib/language_page.dart`.
