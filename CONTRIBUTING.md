# Contributing to Shoko

## Report a problem

[Open an issue](https://github.com/yuri-ncs/shoko/issues/new) with the Shoko
version, Android version, device model and steps to reproduce the problem.
Include what you expected and what happened. For a site-specific problem,
include the source name and script version. Remove private reading data,
credentials and server addresses from screenshots and logs.

## Send a change

1. Create a branch from `master`. For a bug fix, start with a regression
   test that fails on the current code.
2. Format changed Dart files with `dart format`. Use two-space indentation
   and import widgets from `package:material_ui/material_ui.dart`.
3. Run the [checks](#tests) that cover your change. Write a plain sentence
   describing the outcome as the commit subject.
4. Open a pull request against `master`. Describe what changes for readers,
   link related issues, list the tests you ran and add screenshots for UI changes.

Route site access through [Source](lib/source.dart). If the script contract
changes, update the [source guide](docs/sources.md) and
[example](tool/sources-example/) together.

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
| `test/` | Unit and widget tests. Source tests use fake runners and HTML fixtures. |
| `tool/` | Source scripts, the example source and the device probe. |
| `integration_test/` | Android checks for storage, playback, the reader and Explore. |
| `docs/` | Reader, source and WebDAV guides, design specs and original plans. |
| `design/` | The design guide and screen mockups the UI follows. |
| `android/` | The Android project. |

## Adding a language

Wrap English UI strings in `t('English text')` from `lib/l10n.dart` and add
matching Portuguese translations in `lib/l10n/pt_*.dart`. A language is a map from the English
text to its translation, like the files in `lib/l10n/`, registered in
`lib/l10n.dart` and listed in `lib/language_page.dart`.
