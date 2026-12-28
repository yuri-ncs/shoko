# Repository Guidelines

## Project Structure

Shoko is an Android-only Flutter reader for web novels and manga. Start at
`lib/main.dart`. Screens live in `lib/*_page.dart`, SQLite storage and backup
serialization in `lib/db.dart`, and chapter checks and downloads in
`lib/checker.dart`. Native Android code lives in `android/`. See `assets/` and
`google_fonts/` for bundled resources and `design/screens/` for mockups.

Users install JavaScript sources separately. Route site access through
`Source` in `lib/source.dart`. Update `docs/sources.md` and
`tool/sources-example/` together when changing the script contract.

## Development and Builds

Use Flutter 3.50+, Dart 3.12.1+, the Android SDK and JDK 17.

- `flutter pub get` installs dependencies.
- `flutter devices` lists devices. Use `flutter run -d <device>` to launch Shoko.
- `flutter analyze` checks the rules in `analysis_options.yaml`.
- Before every APK build, run `flutter test integration_test -d <device>` on
  a dedicated Android test device. Desktop SQLite misses Android row and
  parameter limits. Integration tests can erase installed app data.
- `flutter build apk --release --split-per-abi` builds per-architecture APKs.
  Configure release signing before distribution. The default uses the debug key.

## Code and Localization

Write code, comments and documentation in English. Use two-space indentation,
`snake_case` filenames, `UpperCamelCase` classes and `lowerCamelCase` members.
Run `dart format` on changed Dart files.

Import widgets from `package:material_ui/material_ui.dart`. Wrap English UI
strings in `t('...')` and add Brazilian Portuguese translations in
`lib/l10n/pt_*.dart`. Preserve placeholders such as `{n}`. For new settings,
decide whether reset should preserve them and check `test/settings_keys_test.dart`.

## Tests

Reproduce bugs with a failing regression test before fixing them. Name unit
and widget tests `test/*_test.dart`. Run a focused test with
`flutter test test/db_test.dart` or the full suite with `flutter test`.
Set `JSF_LIBRARY_PATH` to the native QuickJS library so the JavaScript runner
and manga source tests run. See [test setup](CONTRIBUTING.md#tests).

## Commits and Pull Requests

Use a plain sentence describing the outcome as the commit subject. Omit
prefixes such as `feat:`. Group longer descriptions under short headings.
Target `master` for pull requests. Summarize the behavior change, link related
issues, list tests run and include screenshots for visible UI changes.
