# Contributing to Shoko

Shoko is an Android reader built with Flutter. You can help by reproducing a
reader bug, translating the interface, improving a source script or changing
the app itself.

## Report a problem

[Open an issue](https://github.com/yuri-ncs/shoko/issues/new) with the Shoko
version, Android version, device model and steps to reproduce the problem.
Describe what you expected and what happened.

For an online title, include the source name and script version. For a local
book, include the file type and approximate size. Remove credentials, private
server addresses and reading history from logs and screenshots.

## Building

Install Flutter 3.50 or newer, Dart 3.12.1 or newer, the Android SDK and JDK 17.
From the repository root, use a connected Android device or emulator.

```sh
flutter pub get
flutter devices
flutter run -d emulator-5554
```

Replace `emulator-5554` throughout this guide with the ID from `flutter devices`.
Use a dedicated test emulator for integration tests. Flutter can uninstall
the existing app and erase its data.

### Build an APK

Run the Android suite before every APK build. Continue only if the tests pass.

```sh
flutter test integration_test -d emulator-5554
flutter build apk --release --split-per-abi
```

Find the ARM64, 32-bit ARM and x86-64 APKs in `build/app/outputs/flutter-apk/`.
For example, an ARM64 phone uses `app-arm64-v8a-release.apk`.

**Release signing** currently uses the debug key in
[the Android build configuration](android/app/build.gradle.kts). Configure
a release key before distribution. Keep signing keys and passwords outside Git.

## Find the code

| Area | Start here |
| --- | --- |
| Startup and screens | [main.dart](lib/main.dart) and `lib/*_page.dart` |
| Library and storage | [Library](lib/library_page.dart), [SQLite and backups](lib/db.dart), [WebDAV](lib/webdav_backup.dart) |
| Reading | [Novel reader](lib/reader_page.dart), [manga reader](lib/manga_reader_page.dart), [translation](lib/translator.dart) |
| New chapters and downloads | [Background checks](lib/checker.dart) |
| Site integrations | [Source interface](lib/source.dart), [script runner](lib/script_source.dart), [source directory](tool/sources/README.md) |
| Android integration | [Native code and manifest](android/app/src/main/) |

Users install JavaScript sources separately. Route site access through
`Source`. When changing the script contract, update the
[source guide](docs/sources.md) and the [working example](tool/sources-example/)
together. The [device probe](tool/probe/README.md) exercises a script in a
separate Android app.

## Tests

For a bug fix, first reproduce the failure in a regression test. Put unit and
widget tests in `test/*_test.dart`. Start with the affected file, then run the
full suite with QuickJS available.

```sh
flutter test test/db_test.dart
flutter analyze
flutter test
```

### QuickJS

The [direct runner](test/direct_runner_test.dart) and
[manga source](test/manga_sources_test.dart) tests can skip when the native
JavaScript engine is missing. Set `JSF_LIBRARY_PATH` before running the suite.
On Windows with the default Pub cache, use PowerShell.

```powershell
$env:JSF_LIBRARY_PATH = "$env:LOCALAPPDATA/Pub/Cache/hosted/pub.dev/jsf-1.2.1/windows/jsf.dll"
flutter test --reporter expanded
```

If your cache is elsewhere, adjust the path using the `jsf` version in
[pubspec.lock](pubspec.lock). Check the output for skipped tests.

### Android and screenshots

The [Android suite](integration_test/) covers SQLite limits, media controls,
local text import, chapter search, browser verification, manga scrolling,
auto-scroll and Latin-script OCR.

For an optional live narration check, install an English text-to-speech voice
and run the following command.

```sh
flutter test integration_test/android_audio_test.dart -d emulator-5554 --dart-define=SHOKO_LIVE_TTS=true
```

Press Home during the first paragraph. Return just after the second chapter
finishes. The test checks background playback and the chapter shown on return.

To render screens with fictional data for a UI review, run the screenshot
tool separately. A normal test run skips it.

```sh
flutter test test/screens_test.dart --update-goldens
```

Review the PNGs in `test/screens/` and attach relevant images to the pull request.

## Adding a language

Wrap English UI text in `t('...')` from [l10n.dart](lib/l10n.dart). Add the
Brazilian Portuguese translation in the matching `lib/l10n/pt_*.dart` file.
Keep placeholder names identical across languages.

For a new language, follow the [Portuguese table](lib/l10n/pt.dart), register
the language code in `_tables` in `lib/l10n.dart` and enable the entry in
[the language picker](lib/language_page.dart). Check the translated screens
for clipped text and missing substitutions.

## Send a change

1. Create a branch from the latest `master`. Use a fork if you lack write access.
2. Follow the [repository conventions](AGENTS.md#code-and-localization).
   Run `dart format` on changed Dart files and the [tests](#tests) above.
3. Write a plain sentence describing the outcome as the commit subject.
   For example, `Restore imported comics in page order`. Use short headings
   in the body to explain changes for readers.
4. Open a pull request against `master`. Link the related issue, describe the
   behavior change, list the tests you ran and attach screenshots for UI changes.
   Request a review from a maintainer.

### Branch protection for maintainers

The [ruleset files](.github/rulesets/) describe the intended policy for
`master`. Committing these files alone leaves GitHub settings unchanged.

Once applied, the rules block deletion and force pushes for everyone.
Administrators may push directly. Other contributors need a pull request
with one approving review.

Run `./tool/apply-rulesets.ps1` in PowerShell to preview the rules locally.
On a plan that supports rulesets for this repository, an administrator can
use `./tool/apply-rulesets.ps1 -Apply` with the GitHub CLI authenticated.
The script targets `yuri-ncs/shoko` and skips existing rulesets by name.
Verify the active rules in **Settings → Rules → Rulesets**.
