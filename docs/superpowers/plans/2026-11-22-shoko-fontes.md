# Fontes modulares por script — plano de implementação

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Qualquer obra pode vir de uma fonte instalada por script; o freewebnovel vira a fonte de fábrica.

**Architecture:** Um contrato `Source` em Dart, com `FreewebnovelSource` (código atual) e `ScriptSource` (JavaScript rodando no WebView invisível, na origem do site). Um registro carregado do banco devolve a fonte de cada obra; nada fora dele chama o site direto.

**Tech Stack:** Flutter, sqflite (banco v10), webview_flutter, crypto (sha256), http.

**Spec:** `docs/superpowers/specs/2026-11-22-shoko-fontes-design.md`

## Global Constraints

- Quem atualiza não perde biblioteca nem progresso (migração v9 → v10 testada).
- O script só recebe: termo buscado, chave da obra, URLs. Nunca dados do app.
- Só HTTPS para repositório e script; `sha256` conferido ao instalar.
- Sem atualização silenciosa; a tarefa de segundo plano não fala com repositórios.
- Resultado de script é texto, nunca HTML executado.
- Toda consulta com `WHERE` (ou `LIMIT` em listagem) e índice; operação na tabela inteira só comentada.
- O app não traz nem sugere repositório. O script de exemplo fica em `tool/`.
- Id `freewebnovel` reservado; id repetido vindo de outro repositório é recusado.
- Memória: nunca emulador junto com build; `./gradlew --stop` depois de cada build.

## Review Focus

1. Banco v9 com obras, capítulos baixados, progresso e categoria → abre em v10 com tudo igual e `source = 'freewebnovel'`.
2. Script devolve lixo (campo faltando, tipo errado, lista enorme, URL fora das origens) → erro claro, nada gravado.
3. Uma fonte falha ou trava na busca e na checagem → as outras seguem.
4. Fonte removida com obras na biblioteca → obras ficam, sem checar nem baixar, e o app não quebra ao abri-las.
5. Repositório malformado, em HTTP, com id reservado ou repetido, ou com `sha256` que não bate → recusado com o motivo.

---

### Task 1: Contrato, fonte de fábrica e registro

**Files:** Create `lib/source.dart`, `lib/sources.dart`; Modify `lib/models.dart`; Test `test/source_test.dart`

**Interfaces — Produces:**
- `abstract class Source { String get id; String get name; String get lang; Future<List<SearchResult>> search(String query); Future<NovelInfo> novel(String key); Future<List<ChapterRef>> chapters(String key, {String? afterUrl}); Future<ChapterContent> chapter(String url); Future<Uint8List?> cover(String url); }`
- `class FreewebnovelSource implements Source` (id `freewebnovel`, name `freewebnovel.com`, lang `en`), embrulhando `search`, `fetchNovel`, `fetchAllChapters`, `fetchNewChapters`, `fetchChapter` de `lib/freewebnovel.dart`.
- `NovelInfo` ganha `String url` (opcional, `''`); `SearchResult` ganha `String sourceId` (padrão `'freewebnovel'`).
- `final sourceRegistry = SourceRegistry()` com `Source? byId(String id)`, `List<Source> get enabled` (ordem de prioridade), `void set(List<Source> all, Set<String> enabledIds)`.
- `class SourceMissing implements Exception` (obra de fonte removida).

- [ ] Teste: registro devolve por id, respeita ordem e ligadas; `byId` desconhecido → null.
- [ ] Teste: `FreewebnovelSource` com `MockClient` e as fixtures atuais devolve o mesmo que as funções diretas.
- [ ] Implementar; `flutter test`; commit.

### Task 2: Banco v10

**Files:** Modify `lib/db.dart`; Test `test/db_test.dart`, `test/migration_test.dart`

**Interfaces — Produces:**
- Tabela `sources(id TEXT PRIMARY KEY, name TEXT NOT NULL, lang TEXT NOT NULL, origins TEXT NOT NULL, version INTEGER NOT NULL, script TEXT, sha256 TEXT, repo_url TEXT, enabled INTEGER NOT NULL DEFAULT 1, position INTEGER NOT NULL DEFAULT 0)`, com a linha de fábrica `freewebnovel` (script NULL).
- `novels.source TEXT NOT NULL DEFAULT 'freewebnovel'`; unicidade `(source, slug)` via recriação da tabela numa transação (comentada como operação na tabela inteira).
- `NovelRow.source`; `addNovel(info, chapters, now, {String source = 'freewebnovel'})` procura por `(source, slug)`.
- `class SourceRow {id, name, lang, origins(List<String>), version, sha256, repoUrl, enabled, position, builtin}`; `Future<List<SourceRow>> sources()` (sem script, `ORDER BY position LIMIT 200`); `Future<String?> sourceScript(String id)`; `saveSource(SourceRow, String? script)`; `setSourceEnabled(id, bool)`; `reorderSources(List<String> ids)`; `deleteSource(id)` (recusa a de fábrica).
- `exportData` versão 3 leva `source` por obra e a lista `sources` com script; `importData` aceita v2 (tudo `freewebnovel`) e v3.

- [ ] Teste de migração: cria um banco v9 de verdade (SQL do esquema v9 no teste), popula obra + capítulos com texto + ponteiro + categoria, abre com `Db.open` e confere tudo igual, `source == 'freewebnovel'`, e que duas obras de fontes diferentes com o mesmo slug coexistem.
- [ ] Testes de `sources`: fábrica presente, salvar/listar/ordenar/desligar/remover, recusa remover a de fábrica.
- [ ] Teste: backup v3 ida e volta com fonte e obra de script; backup v2 entra como `freewebnovel`.
- [ ] Implementar; `flutter test`; commit.

### Task 3: Tudo passa pelo registro

**Files:** Modify `lib/checker.dart`, `lib/explore_page.dart`, `lib/novel_page.dart`, `lib/reader_page.dart`, `lib/library_page.dart`, `lib/main.dart`, `lib/profile_page.dart`, `lib/verify_page.dart`; Test `test/checker_test.dart`

**Interfaces — Consumes:** Task 1 e 2. **Produces:**
- `Future<void> loadSources(Db db)` em `sources.dart`: monta o registro a partir do banco (na UI e no isolate de segundo plano).
- `checkNovel`, `checkAll`, `downloadChapters` usam `sourceRegistry.byId(novel.source)`; obra sem fonte é pulada (conta em `CheckResult.missing`, não em `failed`).
- `CheckResult.blocked` vira `Set<String> blockedSources`; depois de 2 falhas seguidas de uma fonte na rodada, o resto das obras dela é pulado.
- Tradução automática não roda para fonte cujo `lang` começa com `pt`.
- `verifySite(context, {String? origin})` abre a verificação na origem da fonte.
- Capa: `loadCover(url, {String source})` via `Source.cover`.

- [ ] Testes com fonte falsa: checagem acha capítulo novo por fonte; fonte ausente é pulada sem falha; curto-circuito após 2 falhas; fonte `pt-BR` não traduz.
- [ ] Trocar as chamadas diretas (`checker.dart`, `explore_page.dart`, `reader_page.dart`) e os quatro pontos do `httpClient` global.
- [ ] `flutter test` (os testes atuais de checagem continuam passando); build; commit; instalar.

### Task 4: Repositório e validação (Dart puro)

**Files:** Create `lib/source_repo.dart`; Modify `pubspec.yaml` (crypto); Test `test/source_repo_test.dart`

**Interfaces — Produces:**
- `class RepoSource {id, name, lang, version, origins, scriptUrl, sha256}`; `class Repo {name, sources}`.
- `Repo parseRepo(String json, Uri from)` → `RepoException(message)` se: não é HTTPS, JSON inválido, sem fontes, id vazio/`freewebnovel`, `origins` vazio ou não HTTPS, `script` não HTTPS, `sha256` fora do formato.
- `bool scriptMatches(String script, String sha256)`.
- `List<SearchResult> checkSearch(Object? raw, String sourceId)`, `NovelInfo checkNovelInfo(Object? raw, String key, List<String> origins)`, `List<ChapterRef> checkChapters(Object? raw, List<String> origins)`, `ChapterContent checkChapter(Object? raw)` → `SourceResultException` com o campo que falhou. Limites: 200 resultados de busca, 20 000 capítulos, 2 MB de texto.

- [ ] Testes para cada recusa do Review Focus 2 e 5 e para o caminho feliz.
- [ ] Implementar; `flutter test`; commit.

### Task 5: `ScriptSource`

**Files:** Create `lib/script_source.dart`; Modify `lib/browser_client.dart` (extrair o WebView reaproveitável), `lib/sources.dart`

**Interfaces — Consumes:** Task 4. **Produces:**
- `class ScriptSource implements Source` criado de `SourceRow` + script. Abre `origins.first + '/robots.txt'`, restringe navegação às origens, injeta `registerSource` e o script, chama a operação por `runJavaScript` e recebe `{id, ok, data|error, blocked}` pelo canal `Shoko`. Prazo de 60 s por chamada. `blocked` (HTTP 403/503 na página) vira `FetchException(blocked: true)`.
- `cover(url)`: `fetch` dentro do mesmo WebView; fora das origens → null.
- `loadSources` cria um `ScriptSource` por linha com script.

- [ ] Teste do protocolo com um executor falso (interface `ScriptRunner { Future<Object?> call(String op, List<Object?> args) }`): resultado válido, erro do script, prazo, resposta malformada.
- [ ] Implementar o executor real em WebView.
- [ ] `flutter test`; build; commit; instalar.

### Task 6: Tela Fontes (18) e instalação

**Files:** Create `lib/sources_page.dart`; Modify `lib/settings_page.dart`, `test/screens_test.dart`

**Interfaces — Produces:** `SourcesPage`; `Future<Repo> fetchRepo(Uri url)`; `Future<int> installRepo(Db db, Repo repo, Uri url)` (baixa scripts, confere sha256, recusa id de outro repositório); `Future<List<RepoSource>> sourceUpdates(Db db)`.

- [ ] Ler `design/telas/s18.html` e seguir medidas, textos e ícones.
- [ ] Teste de `installRepo` com `MockClient`: instala, recusa sha errado, recusa id de outro repositório, não atualiza sem confirmação.
- [ ] Tela: aviso do topo; INCLUÍDAS (freewebnovel, com chave liga/desliga); ADICIONADAS POR VOCÊ (arrastar, ligar/desligar, remover com confirmação que diz quantas obras ficam sem fonte); folha "Adicionar fonte" (campo, validação ao colar, resumo "N fontes · idiomas", botão "Adicionar N fontes", aviso de responsabilidade); "Procurar atualizações".
- [ ] Configurações → Fontes deixa de ser "EM BREVE".
- [ ] Desenhar `18-fontes` (vazia e com fontes) e olhar; build; commit; instalar.

### Task 7: Busca, obra e backup com várias fontes

**Files:** Modify `lib/explore_page.dart`, `lib/novel_page.dart`, `lib/library_page.dart`, `lib/updates_page.dart`, `lib/reader_page.dart`, `lib/backup_page.dart`, `test/screens_test.dart`

- [ ] Explorar: busca em todas as ligadas, em ordem; resultados agrupados com o nome da fonte; fonte que falha mostra uma linha de erro; colar link continua valendo para o freewebnovel.
- [ ] Obra: cartão "Fonte" com o nome real; estado "sem fonte" (aviso, sem checar/baixar); "Copiar link" só com `url`.
- [ ] Textos fixos "freewebnovel" em Atualizações, leitor e Configurações passam a usar o nome da fonte.
- [ ] Backup leva as fontes (já no banco pela Task 2): conferir o resumo da tela.
- [ ] Desenhar Explorar com duas fontes e a obra "sem fonte"; olhar; build; commit; instalar.

### Task 8: Script de exemplo e fechamento

**Files:** Create `tool/fontes-exemplo/freewebnovel.js`, `tool/fontes-exemplo/shoko.json`, `tool/fontes-exemplo/README.md`

- [ ] Script do freewebnovel pelo contrato (id `exemplo/freewebnovel`), com o `sha256` no `.json`.
- [ ] README: como servir por HTTPS e colar o endereço.
- [ ] `flutter analyze`, `flutter test`, build, `shoko.apk`, instalar; relatório final.
