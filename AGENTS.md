# Repository Guidelines

## Project Structure

Shoko is an Android-only Flutter reader for web novels and manga. The app runs on-device. Start at `lib/main.dart`. Screens live in `lib/*_page.dart`, SQLite storage in `lib/db.dart`, and native Android code in `android/`. Look in `assets/` and `google_fonts/` for bundled resources and `design/screens/` for mockups.

Users install JavaScript sources separately. Route site access through `Source` in `lib/source.dart`. If you change the script contract, update `docs/sources.md` and `tool/sources-example/` together.

## Development and Build Commands

Use Flutter 3.50 or newer, Dart 3.12 or newer, the Android SDK, and JDK 17.

- `flutter pub get` installs dependencies.
- `flutter run` launches a debug build on a connected device or emulator.
- `flutter analyze` checks the code against `flutter_lints` in `analysis_options.yaml`.
- `flutter build apk --release --split-per-abi` builds one APK per CPU architecture. Configure release signing before publishing because the default uses the debug key.

## Coding Style and Naming

Use two-space indentation and run `dart format` on changed Dart files. Use `snake_case` for files, `UpperCamelCase` for classes, and `lowerCamelCase` for members. Write code, comments, and documentation in English.

Import widgets from `package:material_ui/material_ui.dart`. Wrap English UI strings in `t('...')` and add matching Portuguese translations in `lib/l10n/pt_*.dart`.

## Testing Guidelines

Name unit and widget tests `test/*_test.dart`. Run the Flutter test suite with `flutter test` or target one file with `flutter test test/db_test.dart`. For each bug fix, reproduce the failure in a regression test before fixing it.

- Set `JSF_LIBRARY_PATH` to the native QuickJS library from `jsf` to prevent silent skips in `test/direct_runner_test.dart`.
- Before every APK build, run `flutter test integration_test -d <device>` on Android. Desktop SQLite misses Android-specific row and parameter limits.

## Commits and Pull Requests

Write a plain sentence describing the outcome as the commit subject. Omit prefixes such as `feat:`. Group the body under short headings explaining what changed for users.

In pull requests, summarize the behavior change, link related issues, and list tests run. Include screenshots for visible UI changes.