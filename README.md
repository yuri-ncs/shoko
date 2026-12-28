<p align="center">
  <img src="assets/icon/shoko-editorial-1024.png" width="88" alt="">
</p>

<h1 align="center">Shoko · 書庫</h1>

<p align="center">
  <strong>A web novel and manga reader for Android</strong><br>
  Follow new chapters, read offline, and pick up where you left off.<br>
  No Shoko account required.
</p>

<p align="center">
  <a href="#get-started">Get started</a> ·
  <a href="docs/reading.md">Reader guide</a> ·
  <a href="tool/sources/README.md">Sources</a> ·
  <a href="CHANGELOG.md">Changelog</a> ·
  <a href="CONTRIBUTING.md">Contribute</a>
</p>

<p align="center">
  <img src="docs/images/preview-reader.png" width="30%" alt="A chapter of The Glass Lighthouse in the dark reader">
  <img src="docs/images/preview-book.png" width="30%" alt="Book details in light mode with reading progress, downloads and new chapters">
  <img src="docs/images/preview-stats.png" width="30%" alt="Weekly reading activity and most-read books">
</p>

## Get started

Shoko runs on Android and is available in English and Brazilian Portuguese.
[Run it from source](#run-from-source) and choose how to fill your library.

### Open a file

Go to **Profile → Import a book** and choose a **TXT**, **text-based EPUB**,
or **CBZ** file. Shoko extracts the text from EPUBs and displays comic pages
in natural filename order. You can start reading offline right away.

### Follow a series online

Shoko ships without a catalog. You choose which sites to connect by
installing JavaScript sources.

1. Choose a script from the [source directory](tool/sources/README.md)
   and save the `.js` file to your phone.
2. Open **Profile → Sources → Add source** and pick the file. You can also
   enter a trusted source repository URL.
3. Open **Explore** to browse a catalog or search across enabled sources.
   Select a title and add it to your library.

Only install scripts you trust. To update a standalone script, install
the newer file with the same source ID.

## Reading with Shoko

| | What you can do |
| --- | --- |
| **Novels** | Set typography and tap zones per book. Search a chapter, turn on auto-scroll, or listen with background narration and a sleep timer. |
| **Manga** | Scroll a continuous strip or turn pages. Zoom in, trim margins, or view two-page spreads. |
| **Library** | Create shelves, sort by recent releases, spot gaps in chapter numbers, and review your week or month in reading statistics. |
| **New chapters** | Choose which titles send alerts, set quiet hours, or get a daily or weekly digest. |
| **Offline reading** | Queue chapters ahead of time, pause downloads, or limit them to Wi-Fi. |
| **Translation** | Compare the original and translated text paragraph by paragraph. Keep names consistent with a glossary for each book. |

See the [reader guide](docs/reading.md) for gestures, file limits,
experimental manga text recognition and troubleshooting.

## App updates

Open **Profile → About Shoko → Check for app updates** to look for a
newer stable build on [GitHub Releases](https://github.com/yuri-ncs/shoko/releases).
Shoko checks daily over Wi-Fi, including in the background, and downloads
the matching APK. Turn automatic updates off in About if you prefer manual
checks. Review the release notes and tap **Install** to open the Android
installer. A verified download can be installed offline.

The first build with this feature must be installed manually. A Git tag
alone does not provide an installable update. If you have a debug-signed
build, verify your backup and save your original files outside the app
before uninstalling it to switch to the production signature.

## Your data

Your library, reading history and downloads live on your device. Lock Shoko
with a PIN or fingerprint, hide private shelves, or use anonymous mode to
keep a session out of your history.

- **Translation** runs on the device with ML Kit or through a server you
  configure. Choosing a server sends it the text you translate.
- **Backups** save your library and reading progress. Open a `.shoko` file
  in your file manager and select Shoko, or use **Backup and data** in the
  app. Review the works, settings and script sources before tapping
  **Restore**. Only import trusted backups. Keep your original EPUB, TXT
  and CBZ files in case you need to import them again.
- **Sync** is optional. Connect your own [WebDAV folder](docs/webdav.md)
  to upload encrypted backups or sync reading progress between devices.

## Run from source

Use Flutter 3.50+, Dart 3.12.1+, JDK 17 and the Android SDK. Connect an
Android device or start an emulator, then run the following commands.

```sh
git clone https://github.com/yuri-ncs/shoko.git
cd shoko
flutter pub get
flutter devices
flutter run
```

For APK builds, signing and Android tests, see the
[build instructions](CONTRIBUTING.md#building).

## Contribute

[Report a bug](https://github.com/yuri-ncs/shoko/issues/new),
[add a language](CONTRIBUTING.md#adding-a-language), or
[write a source](docs/sources.md) using the [working example](tool/sources-example/).
The [contributor guide](CONTRIBUTING.md) covers project structure, testing
and pull requests.

---

*書庫 (shoko) is Japanese for “library stacks”.*
