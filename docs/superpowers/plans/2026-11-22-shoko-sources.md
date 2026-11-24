# Modular script-based sources — implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Any novel can come from a source installed by script; freewebnovel becomes the factory source.

**Architecture:** A `Source` contract in Dart, with `FreewebnovelSource` (current code) and `ScriptSource` (JavaScript running in the invisible WebView, on the site's origin). A registry loaded from the database returns each novel's source; nothing outside it calls the site directly.

**Tech Stack:** Flutter, sqflite (database v10), webview_flutter, crypto (sha256), http.

**Spec:** `docs/superpowers/specs/2026-11-22-shoko-sources-design.md`

## Global Constraints

- Whoever updates doesn't lose library or progress (v9 → v10 migration tested).
- The script only receives: search term, novel key, URLs. Never app data.
- HTTPS only for repository and script; `sha256` checked on install.
- No silent update; the background task doesn't talk to repositories.
- A script result is text, never executed HTML.
- Every query with `WHERE` (or `LIMIT` in a listing) and an index; whole-table operation only when commented.
- The app neither ships nor suggests a repository. The example script lives in `tool/`.
- Id `freewebnovel` reserved; a repeated id coming from another repository is refused.
- Memory: never the emulator together with a build; `./gradlew --stop` after each build.

## Review Focus

1. Database v9 with novels, downloaded chapters, progress and category → opens in v10 with everything the same and `source = 'freewebnovel'`.
2. Script returns garbage (missing field, wrong type, huge list, URL outside the origins) → clear error, nothing written.
3. A source fails or freezes in search and in the check → the others carry on.
4. Source removed with novels in the library → the novels stay, without checking or downloading, and the app doesn't break when opening them.
5. Repository malformed, over HTTP, with a reserved or repeated id, or with a `sha256` that doesn't match → refused with the reason.

---

### Task 1: Contract, factory source and registry

**Files:** Create `lib/source.dart`, `lib/sources.dart`; Modify `lib/models.dart`; Test `test/source_test.dart`

**Interfaces — Produces:**
- `abstract class Source { String get id; String get name; String get lang; Future<List<SearchResult>> search(String query); Future<NovelInfo> novel(String key); Future<List<ChapterRef>> chapters(String key, {String? afterUrl}); Future<ChapterContent> chapter(String url); Future<Uint8List?> cover(String url); }`
- `class FreewebnovelSource implements Source` (id `freewebnovel`, name `freewebnovel.com`, lang `en`), wrapping `search`, `fetchNovel`, `fetchAllChapters`, `fetchNewChapters`, `fetchChapter` from `lib/freewebnovel.dart`.
- `NovelInfo` gains `String url` (optional, `''`); `SearchResult` gains `String sourceId` (default `'freewebnovel'`).
- `final sourceRegistry = SourceRegistry()` with `Source? byId(String id)`, `List<Source> get enabled` (priority order), `void set(List<Source> all, Set<String> enabledIds)`.
- `class SourceMissing implements Exception` (novel from a removed source).

- [ ] Test: registry returns by id, respects order and enabled ones; unknown `byId` → null.
- [ ] Test: `FreewebnovelSource` with `MockClient` and the current fixtures returns the same as the direct functions.
- [ ] Implement; `flutter test`; commit.

### Task 2: Database v10

**Files:** Modify `lib/db.dart`; Test `test/db_test.dart`, `test/migration_test.dart`

**Interfaces — Produces:**
- Table `sources(id TEXT PRIMARY KEY, name TEXT NOT NULL, lang TEXT NOT NULL, origins TEXT NOT NULL, version INTEGER NOT NULL, script TEXT, sha256 TEXT, repo_url TEXT, enabled INTEGER NOT NULL DEFAULT 1, position INTEGER NOT NULL DEFAULT 0)`, with the factory row `freewebnovel` (script NULL).
- `novels.source TEXT NOT NULL DEFAULT 'freewebnovel'`; uniqueness `(source, slug)` via recreating the table in one transaction (commented as a whole-table operation).
- `NovelRow.source`; `addNovel(info, chapters, now, {String source = 'freewebnovel'})` looks up by `(source, slug)`.
- `class SourceRow {id, name, lang, origins(List<String>), version, sha256, repoUrl, enabled, position, builtin}`; `Future<List<SourceRow>> sources()` (without script, `ORDER BY position LIMIT 200`); `Future<String?> sourceScript(String id)`; `saveSource(SourceRow, String? script)`; `setSourceEnabled(id, bool)`; `reorderSources(List<String> ids)`; `deleteSource(id)` (refuses the factory one).
- `exportData` version 3 carries `source` per novel and the `sources` list with script; `importData` accepts v2 (everything `freewebnovel`) and v3.

- [ ] Migration test: creates a real v9 database (SQL of the v9 schema in the test), populates novel + chapters with text + pointer + category, opens with `Db.open` and checks everything is the same, `source == 'freewebnovel'`, and that two novels from different sources with the same slug coexist.
- [ ] `sources` tests: factory present, save/list/order/disable/remove, refuses to remove the factory one.
- [ ] Test: backup v3 round trip with a script source and novel; backup v2 comes in as `freewebnovel`.
- [ ] Implement; `flutter test`; commit.

### Task 3: Everything goes through the registry

**Files:** Modify `lib/checker.dart`, `lib/explore_page.dart`, `lib/novel_page.dart`, `lib/reader_page.dart`, `lib/library_page.dart`, `lib/main.dart`, `lib/profile_page.dart`, `lib/verify_page.dart`; Test `test/checker_test.dart`

**Interfaces — Consumes:** Task 1 and 2. **Produces:**
- `Future<void> loadSources(Db db)` in `sources.dart`: builds the registry from the database (in the UI and in the background isolate).
- `checkNovel`, `checkAll`, `downloadChapters` use `sourceRegistry.byId(novel.source)`; a novel without a source is skipped (counted in `CheckResult.missing`, not in `failed`).
- `CheckResult.blocked` becomes `Set<String> blockedSources`; after 2 consecutive failures of a source in the round, the rest of its novels is skipped.
- Automatic translation doesn't run for a source whose `lang` starts with `pt`.
- `verifySite(context, {String? origin})` opens the verification on the source's origin.
- Cover: `loadCover(url, {String source})` via `Source.cover`.

- [ ] Tests with a fake source: check finds a new chapter per source; missing source is skipped without failure; short-circuit after 2 failures; `pt-BR` source doesn't translate.
- [ ] Replace the direct calls (`checker.dart`, `explore_page.dart`, `reader_page.dart`) and the four spots of the global `httpClient`.
- [ ] `flutter test` (the current check tests keep passing); build; commit; install.

### Task 4: Repository and validation (pure Dart)

**Files:** Create `lib/source_repo.dart`; Modify `pubspec.yaml` (crypto); Test `test/source_repo_test.dart`

**Interfaces — Produces:**
- `class RepoSource {id, name, lang, version, origins, scriptUrl, sha256}`; `class Repo {name, sources}`.
- `Repo parseRepo(String json, Uri from)` → `RepoException(message)` if: it isn't HTTPS, invalid JSON, no sources, id empty/`freewebnovel`, `origins` empty or not HTTPS, `script` not HTTPS, `sha256` out of format.
- `bool scriptMatches(String script, String sha256)`.
- `List<SearchResult> checkSearch(Object? raw, String sourceId)`, `NovelInfo checkNovelInfo(Object? raw, String key, List<String> origins)`, `List<ChapterRef> checkChapters(Object? raw, List<String> origins)`, `ChapterContent checkChapter(Object? raw)` → `SourceResultException` with the field that failed. Limits: 200 search results, 20,000 chapters, 2 MB of text.

- [ ] Tests for each refusal of Review Focus 2 and 5 and for the happy path.
- [ ] Implement; `flutter test`; commit.

### Task 5: `ScriptSource`

**Files:** Create `lib/script_source.dart`; Modify `lib/browser_client.dart` (extract the reusable WebView), `lib/sources.dart`

**Interfaces — Consumes:** Task 4. **Produces:**
- `class ScriptSource implements Source` created from `SourceRow` + script. Opens `origins.first + '/robots.txt'`, restricts navigation to the origins, injects `registerSource` and the script, calls the operation via `runJavaScript` and receives `{id, ok, data|error, blocked}` through the `Shoko` channel. Deadline of 60 s per call. `blocked` (HTTP 403/503 on the page) becomes `FetchException(blocked: true)`.
- `cover(url)`: `fetch` inside the same WebView; outside the origins → null.
- `loadSources` creates one `ScriptSource` per row with a script.

- [ ] Protocol test with a fake runner (interface `ScriptRunner { Future<Object?> call(String op, List<Object?> args) }`): valid result, script error, deadline, malformed response.
- [ ] Implement the real runner in WebView.
- [ ] `flutter test`; build; commit; install.

### Task 6: Fontes (Sources) screen (18) and installation

**Files:** Create `lib/sources_page.dart`; Modify `lib/settings_page.dart`, `test/screens_test.dart`

**Interfaces — Produces:** `SourcesPage`; `Future<Repo> fetchRepo(Uri url)`; `Future<int> installRepo(Db db, Repo repo, Uri url)` (downloads scripts, checks sha256, refuses an id from another repository); `Future<List<RepoSource>> sourceUpdates(Db db)`.

- [ ] Read `design/screens/s18.html` and follow measurements, texts and icons.
- [ ] `installRepo` test with `MockClient`: installs, refuses wrong sha, refuses an id from another repository, doesn't update without confirmation.
- [ ] Screen: notice at the top; INCLUÍDAS (INCLUDED) (freewebnovel, with on/off switch); ADICIONADAS POR VOCÊ (ADDED BY YOU) (drag, enable/disable, remove with a confirmation that says how many novels are left without a source); "Adicionar fonte" ("Add source") sheet (field, validation on paste, summary "N fontes · idiomas" ("N sources · languages"), button "Adicionar N fontes" ("Add N sources"), responsibility notice); "Procurar atualizações" ("Check for updates").
- [ ] Configurações → Fontes (Settings → Sources) stops being "EM BREVE" ("COMING SOON").
- [ ] Render `18-fontes` (empty and with sources) and look at it; build; commit; install.

### Task 7: Search, novel and backup with several sources

**Files:** Modify `lib/explore_page.dart`, `lib/novel_page.dart`, `lib/library_page.dart`, `lib/updates_page.dart`, `lib/reader_page.dart`, `lib/backup_page.dart`, `test/screens_test.dart`

- [ ] Explorar (Explore): search in all enabled ones, in order; results grouped with the source's name; a source that fails shows an error line; pasting a link still works for freewebnovel.
- [ ] Novel: "Fonte" ("Source") card with the real name; "sem fonte" ("no source") state (notice, no checking/downloading); "Copiar link" ("Copy link") only with `url`.
- [ ] Fixed "freewebnovel" texts in Atualizações (Updates), the reader and Configurações start using the source's name.
- [ ] Backup carries the sources (already in the database from Task 2): check the screen's summary.
- [ ] Render Explorar with two sources and the "sem fonte" novel; look at it; build; commit; install.

### Task 8: Example script and wrap-up

**Files:** Create `tool/sources-example/freewebnovel.js`, `tool/sources-example/shoko.json`, `tool/sources-example/README.md`

- [ ] freewebnovel script following the contract (id `exemplo/freewebnovel`), with the `sha256` in the `.json`.
- [ ] README: how to serve over HTTPS and paste the address.
- [ ] `flutter analyze`, `flutter test`, build, `shoko.apk`, install; final report.
