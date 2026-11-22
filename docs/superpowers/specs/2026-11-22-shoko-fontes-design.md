# Shoko — fontes modulares por script

Data: 2026-11-22 · Estado: aguardando aprovação

## Intenção

Hoje o Shoko só lê do freewebnovel, e o site está espalhado pelo código. O dono
quer distribuir **só o app** e deixar que cada pessoa adicione as fontes de
novel que quiser, sem depender de uma versão nova do app. Quem instala uma
fonte responde por ela; o app mitiga o que der.

## Objetivos

- Uma obra pode vir de qualquer fonte instalada; busca, página da obra,
  capítulos, leitura, checagem em segundo plano, download e tradução funcionam
  igual para todas.
- Adicionar fontes colando o endereço de um repositório (tela 18 do design).
- O freewebnovel continua funcionando para quem já usa, sem perder biblioteca
  nem progresso.

## Fora do escopo

Mangá e webtoon, catálogo próprio, arquivos locais (tela 19), migrar obra entre
fontes (tela 32), fontes com login, sugerir ou listar repositórios.

## O que seria um fracasso

- Quem atualiza o app perde a biblioteca ou o progresso.
- Uma fonte instalada consegue ler dados do app (biblioteca, chave de IA, PIN).
- Uma fonte quebrada trava a checagem das outras ou o app.
- O app passa a trazer ou indicar repositórios de terceiros.

## Restrições

- Flutter não carrega código compilado em tempo de execução: a fonte tem de ser
  dado ou script interpretado.
- O site de referência fica atrás do Cloudflare e só responde a um navegador de
  verdade; por isso o app já faz as requisições dentro de um WebView invisível
  (`lib/browser_client.dart`). Esse WebView também roda na tarefa de segundo
  plano (verificado no aparelho).
- Regra do dono para o banco: toda consulta com recorte e índice que a atenda.

## Caminhos considerados

- **A. Arquivo de descrição (JSON com endereços e seletores).** Não roda código
  de terceiros, mas só serve para sites simples; o índice de capítulos do
  próprio freewebnovel (chamada paginada) não cabe.
- **B. Script JavaScript no WebView invisível.** Cobre qualquer site e
  reaproveita o que já existe; em troca, executa código de terceiros.
- **C. Adaptadores embutidos.** Simples e robusto, mas cada fonte exige versão
  nova do app.

**Escolhido pelo dono: B**, com travas. O freewebnovel fica embutido em Dart
como fonte de fábrica (decisão minha: o app continua útil sem nenhum
repositório, e serve de referência para o contrato).

## Desenho

### Contrato interno (`lib/source.dart`)

```dart
abstract class Source {
  String get id;      // estável, único: "freewebnovel", "repo.exemplo/minha"
  String get name;
  String get lang;    // "en", "pt-BR"…
  Future<List<SearchResult>> search(String query);
  Future<NovelInfo> novel(String key);
  /// Todos os capítulos, ou só os posteriores a [afterUrl].
  Future<List<ChapterRef>> chapters(String key, {String? afterUrl});
  Future<ChapterContent> chapter(String url);
}
```

`key` é o que hoje se chama `slug`: o identificador da obra dentro da fonte.
`FreewebnovelSource` embrulha as funções atuais de `lib/freewebnovel.dart`.
`ScriptSource` executa um script instalado. Um registro (`sources.dart`) devolve
a fonte de uma obra pelo `id`; `checker.dart`, `explore_page.dart`,
`novel_page.dart` e `reader_page.dart` passam a pedir a fonte ao registro em vez
de chamar `fetchNovel`/`fetchChapter` direto.

### Script de fonte

Um arquivo `.js` que registra as quatro operações:

```js
registerSource({
  async search(query)            { return [{ key, title, coverUrl }] },
  async novel(key)               { return { title, coverUrl, latestChapterUrl,
                                            author, status, synopsis } },
  async chapters(key, afterUrl)  { return [{ title, url }] },   // ordem crescente
  async chapter(url)             { return { title, text } },    // parágrafos por \n\n
})
```

O script roda numa página do **próprio site da fonte** (o app abre
`origin + /robots.txt`, como já faz), então `fetch` e `DOMParser` do navegador
valem e as requisições são de mesma origem. O app injeta o script, chama a
operação e recebe o resultado em JSON por um canal. Cada chamada tem prazo
(60 s) e o resultado é validado: tipos, campos obrigatórios, tamanho máximo, e
URLs de capítulo dentro das origens declaradas.

### Repositório

Um `.json` em HTTPS:

```json
{ "name": "Fontes do Fulano",
  "sources": [ { "id": "fulano/site-x", "name": "Site X", "lang": "en",
                 "version": 3, "origins": ["https://site-x.example"],
                 "script": "https://…/site-x.js", "sha256": "…" } ] }
```

Ao colar o endereço, o app baixa o `.json`, valida o formato, mostra o que vai
instalar (nome, idioma, domínios) e só então baixa cada script e confere o
`sha256`. O script fica guardado no banco: a fonte funciona mesmo se o
repositório sair do ar.

### Banco (versão 10)

- `sources(id TEXT PRIMARY KEY, name, lang, origins, version, script, sha256,
  repo_url, enabled, position)`.
- `novels` ganha `source TEXT NOT NULL DEFAULT 'freewebnovel'`, e a unicidade
  passa de `slug` para `(source, slug)`. No SQLite isso exige recriar a tabela:
  cria `novels_new`, copia, troca, tudo numa transação. Capítulos apontam para
  `novels.id`, que não muda.
- O backup (`exportData`/`importData`) passa a levar `source`; backups antigos
  entram como `freewebnovel`.

### Telas

- **Fontes (18)**, aberta por Configurações → Fontes (hoje "EM BREVE"): aviso
  do topo, "INCLUÍDAS" com o freewebnovel, "ADICIONADAS POR VOCÊ" com arrastar
  para priorizar, ligar/desligar e remover; folha "Adicionar fonte" com o campo
  do endereço, validação e "Adicionar N fontes". "Catálogo Shoko" e "Arquivos
  locais" do design ficam de fora.
- **Explorar**: a busca roda em todas as fontes ligadas, na ordem de prioridade,
  e os resultados aparecem agrupados por fonte. Uma fonte que falha mostra uma
  linha de erro e não derruba as outras. Colar link continua valendo para o
  freewebnovel.
- **Página da obra**: o cartão "Fonte" mostra o nome da fonte de verdade.
- Remover uma fonte com obras na biblioteca: as obras ficam, marcadas como "sem
  fonte" (não atualizam nem baixam) até a fonte voltar.

### Travas (o que o app mitiga)

1. O script **nunca recebe dados do app**: só a busca digitada, a chave da obra
   e URLs. Não há como ele ler biblioteca, histórico, PIN ou chave de IA.
2. Só HTTPS para repositório e script; `sha256` conferido na instalação.
3. **Sem atualização silenciosa**: versão nova de uma fonte aparece como
   "atualização disponível" e só entra quando o dono confirma.
4. O que o script devolve é tratado como **texto**, nunca como HTML executado.
5. Navegação do WebView da fonte restrita às origens declaradas. Isso segura a
   página, não as requisições: o WebView não permite impedir que um script
   chame outro domínio. Ou seja, **uma fonte mal-intencionada pode mandar para
   fora o que ela recebe** — o termo buscado e os endereços das obras que você
   abre nela. Nada além disso chega ao script.
6. Prazo por chamada e validação do resultado; falha vira registro em Avançado →
   Registros com o nome da fonte.
7. Aviso claro ao adicionar: o conteúdo e o código da fonte são de quem a
   mantém.

O que **não** dá para garantir: para onde o script manda o pouco que recebe
(trava 5), nem que o conteúdo seja o que promete. Isso fica com quem instala,
como o dono decidiu.

## Decisões fechadas na conferência do desenho

Tomadas por mim; o dono confere ao ler.

- **Verificação do Cloudflare vale para fontes de script.** O app detecta
  403/503 com desafio na resposta da requisição da fonte e abre a tela de
  verificação na origem daquela fonte. `CheckResult.blocked` passa a dizer
  quais fontes pediram verificação.
- **Fonte desligada** não aparece na busca, mas as obras dela na biblioteca
  continuam abrindo, checando e baixando. **Fonte removida** deixa as obras
  "sem fonte". O freewebnovel pode ser desligado e reordenado, não removido.
- **Atualização de fonte** só é procurada quando o dono abre a tela Fontes ou
  toca em "Procurar atualizações". A tarefa de segundo plano nunca fala com
  repositórios.
- **O backup leva as fontes instaladas** (com o script), para a restauração em
  outro aparelho não deixar as obras "sem fonte". Vale o `sha256` guardado.
- **`lang` da fonte**: obras de fonte em português não passam pela tradução
  automática.
- **Ids**: `freewebnovel` é reservado. Instalar um id que já existe vindo de
  outro repositório é recusado, com a mensagem dizendo de qual veio o atual.
- **Origens**: a primeira de `origins` é a página em que o script roda. As
  requisições da fonte — inclusive a capa — passam por um cliente próprio dela
  (um WebView por fonte, criado quando preciso). Capa fora das origens
  declaradas fica sem imagem guardada.
- **URLs**: o contrato exige URLs absolutas e estáveis para obra e capítulo.
  Se `afterUrl` não existir mais na fonte, o script devolve a lista inteira e
  o app ignora os capítulos que já tem (a unicidade por URL já garante).
- **Endereço da obra**: `novel()` pode devolver `url`; sem ele, o botão
  "Copiar link" some para aquela obra.
- **O freewebnovel tem linha em `sources`** (sem script, marcada como de
  fábrica), para ligar/desligar e ordenar do mesmo jeito que as outras.
- **Fonte travada não atrasa a checagem inteira**: depois de duas falhas
  seguidas de uma fonte na mesma rodada, as demais obras dela são puladas.
- **Banco**: a cópia para `novels_new` é uma operação na tabela inteira, de
  propósito e comentada; `(source, slug)` com `source` primeiro atende o
  `WHERE source = ?`; a listagem de fontes tem `LIMIT` e não traz o script.
- Dependência nova: `crypto`, para o `sha256` (hoje só vem indiretamente).

## Fica com quem constrói

- Nomes internos, organização dos arquivos, textos de erro.
- Como reaproveitar um WebView por fonte e quando descartá-lo.
- Formato exato da validação e dos limites de tamanho.

## Como saber que deu certo

- Testes: contrato das fontes com uma fonte falsa; migração do banco v9 → v10
  preservando obras, capítulos e progresso; validação de repositório e de
  resultados de script; busca com uma fonte falhando.
- Um script de exemplo para o próprio freewebnovel, em `tool/`, usado só para
  provar o contrato no aparelho (não vai embutido como fonte de terceiros).
- No aparelho: biblioteca intacta depois de atualizar; adicionar o repositório
  de exemplo por um endereço local; buscar, adicionar, ler e checar em segundo
  plano uma obra vinda do script.
