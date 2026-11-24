# Shoko — first version design

Date: 2026-11-21

## Intent

A personal Android app to read novels from freewebnovel.com and be notified
when a new chapter comes out. Today the owner reads on the site and gets no
notification at all; he checks manually, usually at night before going to
sleep. It is a personal project, for a single user, and the stated priority is
to have something functional quickly.

## Goals

- Keep a library of followed novels.
- Read the chapters inside the app, resuming where he left off.
- Receive a notification when there is a new chapter, with a daily check.

## Out of the first version

Manga, other sites, downloading the whole novel beforehand, account or sync
between devices, iOS, store publication.

## What would make this fail even while working

- A notification that doesn't arrive, or that repeats chapters already
  announced.
- Losing the reading position.
- Requiring a server, an account or maintenance outside the phone.

## Constraints

- Project folder: `/home/yurineves/Documents/pessoal/shoko`. Flutter package
  `shoko`, display name "Shoko".
- Environment already installed: Flutter in `~/flutter`, Android SDK in
  `~/Android/Sdk`, JDK 17.
- The site has neither RSS nor an API. It sits behind Cloudflare; on 2026-11-21
  a plain HTTP request with a mobile browser User-Agent returned 200 with no
  challenge. That can change and is the main risk.
- Android only guarantees periodic background work approximately (it can be
  delayed for battery saving). The owner accepted: he checks once a day.

## Approaches considered

1. **Kotlin + Jetpack Compose, everything on the phone.** The shortest path on
   Android, with no plugin layer. Android only.
2. **Flutter, everything on the phone (chosen by the owner).** Same
   architecture, with the door open to iOS. The background task goes through a
   plugin and runs in a separate isolate, which takes more configuration work;
   for a daily check, it is acceptable.
3. **A server that checks + a thin app with push.** Immediate,
   platform-independent notification, but it requires maintaining a server.
   Discarded.
4. **Rust (Rust core + Kotlin shell, or Tauri 2).** Possible, but with more
   configuration and no gain for this use. Discarded by the owner.

## How the site works (surveyed on 2026-11-21)

- Novel page: `https://freewebnovel.com/novel/<slug>`.
  - Title in `h1.tit`; cover in `div.pic img` (relative `src`).
  - Metadata: `og:novel:lastest_chapter_url`, `og:novel:lastest_chapter_name`
    (the "lastest" spelling is the site's), `og:novel:update_time`,
    `og:novel:status`.
  - Chapter list in `ul#idData li a` (href and title), **paginated at 40 per
    page**; the pages are in the options of `select#indexselect`.
- Chapter: `https://freewebnovel.com/novel/<slug>/chapter-<n>`.
  - Title in `span.chapter`; text in `div#article`, in `<p>` paragraphs.
  - Navigation in `a#prev_url` and `a#next_url` (on the last chapter,
    `next_url` points to the novel page).
- Search: `POST https://freewebnovel.com/search` with the form field
  `keyword`; the result brings `/novel/<slug>` links.

## Behavior

### Library (home screen)

List of the followed novels, with cover, title and unread chapter counter.
Pulling down runs the new-chapter check right away. A `+` button opens the add
screen. Pressing and holding a novel allows removing it.

### Add novel

A single field: if the text is a `freewebnovel.com/novel/<slug>` link, it adds
directly; otherwise, it searches by name and lists the results to tap. On
adding, the app downloads the metadata and the complete chapter list.

### Novel screen

A "Continuar" (Continue) button on the chapter where he left off and the
chapter list, from newest to oldest. Tapping a chapter opens the reader on it.

### Reader

Text in vertical scrolling, dark theme, font size adjustment (saved), previous
and next chapter buttons. The content is downloaded on opening and stays
stored on the device; a chapter already opened can be reread without internet.

### Progress and unread *(decision by the design's author, not the owner)*

Each novel's progress is a single pointer: a chapter and the scroll position
in it. The pointer **only advances on its own**: opening a chapter after the
pointer moves the pointer to it; opening an earlier chapter (rereading or an
accidental tap) changes nothing. To move the pointer back on purpose, pressing
and holding a chapter in the list offers "Marcar como ponto de leitura" ("Mark
as reading point"). The unread counter is the number of chapters after the
pointer. This serves someone who is already on chapter 73 on the site: just
open 73 in the app and the counter starts showing only what comes after. There
is no chapter-by-chapter read marking.

### Check and notification

- A daily periodic task, only with network available, goes through the novels
  in the library.
- For each novel it makes **one** request to the novel page and compares
  `og:novel:lastest_chapter_url` with the last known chapter. If it changed,
  it updates the chapter list by fetching only the necessary index pages.
- When there are new chapters, it shows one notification per novel, for
  example "Bollywoods King: 2 capítulos novos" ("2 new chapters"). Tapping
  opens that novel's screen.
- Each chapter is announced only once: the last known chapter is written
  together with the list update.
- The app asks for the notification permission (Android 13+) the first time a
  novel is added.
- The manual check (pull down) uses the same code as the daily task.

### Warning for manufacturers with aggressive battery saving *(requested by the owner)*

On startup, the app checks the device's manufacturer. If it is one of those
that tend to kill background tasks (Samsung, Xiaomi/Redmi/Poco, Huawei/Honor,
Oppo, Realme, Vivo, OnePlus) and the app is not yet exempt from battery
optimization, it shows a popup explaining that the daily notification may not
arrive, with a button that opens the system's exemption request and another
"Agora não" ("Not now").
*(Decisions by the design's author:)* the popup stops appearing when the
exemption is granted or when the owner checks "Não mostrar de novo" ("Don't
show again"); the list of manufacturers lives in a single constant.

The initial device in use is a Samsung Galaxy S25 Ultra, so the popup appears
on it and the final verification must be done on that device.

### Failures

- No network, HTTP error or Cloudflare challenge page: in the background
  check, the novel is skipped silently and tried the next day; in actions
  taken by the owner (add, open chapter, pull down), a short error message
  appears with an option to try again.
- So that a permanent block doesn't look like "no new chapters": the app
  records the date of each novel's last successful check, and the library
  shows "checado há N dias" ("checked N days ago") highlighted when it goes
  past 2 days. No extra notification. *(decision by the design's author)*
- A page with an unexpected structure (the extractor doesn't find what it is
  looking for) is treated as an error, never as "zero chapters". The stored
  list is not erased by a check that failed.
- There is, in this version, no workaround for the Cloudflare challenge
  (WebView). If the site starts requiring it, that becomes new work.

## Technical decisions *(all by the design's author; the owner only chose Flutter)*

- Dependencies, the minimum: `http`, `html` (parser), `sqflite`,
  `workmanager`, `flutter_local_notifications`, `path`, plus whatever is
  needed to read the manufacturer and request the battery exemption (for
  example `device_info_plus` and `permission_handler`, or a short native
  channel). No state management library; `setState`/`ChangeNotifier` are
  enough for three screens.
- The freewebnovel extractor is isolated in a single file, with pure functions
  that receive HTML and return data (search, novel, index, chapter), with no
  abstract "source" interface for now. A second source, when it exists,
  justifies the abstraction.
- Local database with two tables: novels (slug, title, cover, last known
  chapter, pointer chapter and position) and chapters (novel, order number,
  title, url, optional content). Every query is scoped by novel or by id, with
  an index on (novel, order).
- Requests with a mobile browser User-Agent and a short interval between
  novels in the check, so as not to hammer the site.
- One extractor test with HTML pages saved as fixtures (novel, index, chapter,
  search). It is the part that breaks when the site changes.

## Left to whoever implements

- File organization and names.
- Exact appearance of the screens beyond what is described (default
  Material 3, dark theme).
- How to walk the index pages and how to order chapters (the number in the URL
  looks sequential, but confirm before depending on it).
- Details of the scheduling in `workmanager` (24 h interval, network
  constraint, policy on device restart).
- Final verification on an Android device or emulator: add a novel, read,
  close and reopen at the same position, and force the check task to see the
  notification.

## Addendum of 2026-11-21: what changed in the implementation

- **Network through the WebView.** The site's Cloudflare responds 403 to
  Dart's HTTP client (blocked by the TLS connection, not by cookie). By the
  owner's decision, requests go through an invisible WebView on the device
  (`lib/browser_client.dart`), including in the daily task. This replaces the
  item "no workaround for the Cloudflare challenge".
- **Verification screen.** When the site responds with a block (403/503 or a
  challenge page) in an action by the owner, the app opens the site in a
  visible WebView for him to solve the challenge and tap "Concluir" (Done).
  The cookies stay in the device's WebView, the same one that makes the
  requests.
- **Advertised browser.** Gear icon in the library: the WebView's User-Agent,
  empty = the device's default.
- **Chapter index.** Comes from
  `GET /novel/<slug>?ajax=chapters&page=N&pageSize=200` (JSON with `html`,
  `totalPage`), not from the options of `select#indexselect`.
- **Covers.** Still downloaded by Dart's client; if the site blocks them, the
  generic icon appears.
- **Versions.** Flutter 3.50.1, AGP 9.3.1, Gradle 9.5.0, Kotlin 2.4.20,
  packages at the newest versions, at the owner's request.
