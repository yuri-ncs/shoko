# Como escrever uma fonte para o Shoko

Uma fonte ensina o Shoko a ler um site de novels. É um arquivo JavaScript com
quatro funções, acompanhado de um `.json` que diz de onde ele vem e que sites
ele usa. Um exemplo completo e funcionando está em
[`tool/fontes-exemplo/`](../tool/fontes-exemplo/).

Este guia é para quem vai escrever ou manter uma fonte. Quem só quer instalar
uma: Perfil → Configurações → Fontes → Adicionar fonte.

## O contrato

```js
registerSource({
  async search(query)           { return [{ key, title, coverUrl }] },
  async novel(key)              { return { title, coverUrl, latestChapterUrl,
                                           author, status, synopsis, url } },
  async chapters(key, afterUrl) { return [{ title, url }] },
  async chapter(url)            { return { title, text } },
})
```

| Função | Recebe | Devolve |
|---|---|---|
| `search` | o texto digitado | até 200 resultados; `coverUrl` é opcional |
| `novel` | a `key` da obra | `title` e `latestChapterUrl` obrigatórios; o resto é opcional |
| `chapters` | a `key` e, às vezes, `afterUrl` | até 20 000 capítulos, **em ordem crescente** |
| `chapter` | a URL de um capítulo | `text` com os parágrafos separados por linha em branco (`\n\n`), até 2 MB |

Opcional, em `chapters` (por item) e em `chapter`: `date`, quando o capítulo
saiu — texto ISO 8601 (`2026-03-04T10:00:00Z`) ou milissegundos desde 1970.
O app mostra a data na lista de capítulos. Informe na lista se o site tiver;
se só a página do capítulo tiver, devolva em `chapter` e a data aparece
depois que o capítulo é aberto ou baixado. Data que o app não entende é
ignorada, sem erro.

O script roda dentro de uma página do próprio site: o app abre
`<primeira origem>/robots.txt` num navegador invisível e injeta o script ali.
Por isso `fetch` e `DOMParser` são os do navegador, as requisições são de
mesma origem e levam os cookies do site.

O app só passa ao script o que está na tabela: o termo buscado, a chave da
obra e URLs. Ele não tem acesso à biblioteca, ao histórico nem a nenhum outro
dado do app.

### Listas opcionais

Além das quatro funções, a fonte pode registrar `popular()` e `latest()`, sem
argumentos, devolvendo o mesmo formato de `search`. O Explorar mostra
"Populares" e "Recentes" das fontes que tiverem; quem não registrar
simplesmente não aparece ali.

## O repositório

```json
{
  "name": "Minhas fontes",
  "sources": [
    {
      "id": "seu-nome/site-x",
      "name": "Site X",
      "lang": "pt-BR",
      "version": 1,
      "origins": ["https://site-x.example"],
      "script": "site-x.js",
      "sha256": "…64 caracteres…"
    }
  ]
}
```

- **`id`**: único e estável. Use `quem-mantém/site`. Nunca mude depois de
  publicar: as obras da biblioteca apontam para ele. `freewebnovel` é
  reservado ao app.
- **`origins`**: os sites que a fonte usa, só HTTPS, sem caminho. A primeira é
  a página onde o script roda. Declare o mínimo: o dono vê essa lista antes de
  instalar.
- **`script`**: endereço do `.js`. Pode ser relativo ao `.json` (o mais
  prático: os dois na mesma pasta).
- **`sha256`**: do arquivo `.js` exato. `sha256sum site-x.js`.
- **`lang`**: idioma do conteúdo. Fontes `pt…` não passam pela tradução
  automática.

O app aceita o repositório por endereço HTTPS ou por arquivos escolhidos no
aparelho (o `.json` e os `.js` juntos). Nos dois casos confere o `sha256`.

### Fonte num arquivo só

Para passar uma fonte a alguém sem hospedar nada, o `.js` pode se descrever
sozinho, com um cabeçalho no começo do arquivo:

```js
// ==ShokoSource==
// @id      seu-nome/site-x
// @name    Site X
// @lang    pt-BR
// @version 1
// @origin  https://site-x.example
// ==/ShokoSource==
registerSource({ /* … */ })
```

Os campos são os mesmos do `.json` e passam pelas mesmas conferências; use um
`@origin` por site. Quem recebe o arquivo escolhe só ele em Fontes → Adicionar
fonte → "Ou escolher um arquivo do aparelho". Não há `sha256` para informar:
o app calcula o do próprio arquivo ao guardar.

Se a mesma fonte também é publicada num repositório, mantenha o cabeçalho e
o `.json` iguais. Fonte instalada de arquivo não procura atualização: para
trocar de versão, instale o arquivo novo por cima.

## Regras que o app impõe

Resultado que não cumpre estas regras é recusado inteiro, com a mensagem em
Avançado → Registros:

- URLs de capítulo, `latestChapterUrl` e `url` têm de ser **absolutas, HTTPS e
  de uma das `origins`**.
- `coverUrl` fora das `origins` é descartada (a obra fica sem capa).
- Nenhuma URL de capítulo repetida na lista.
- `key` e `title` não podem ser vazios.
- Cada chamada tem **60 segundos**.
- A página só navega dentro das `origins`.

O que o script devolve é tratado como **texto**. HTML dentro de `text` aparece
como texto, não é interpretado: extraia o conteúdo com `textContent`.

## Boas práticas

### Chaves e URLs estáveis

- A `key` deve ser o identificador que o site usa na URL da obra (o *slug*),
  não o título nem uma posição na lista.
- A URL de um capítulo é a identidade dele no app. Se ela mudar, o app acha
  que é um capítulo novo. Normalize sempre do mesmo jeito (com ou sem barra
  no fim, sem parâmetros de rastreamento).
- Monte URLs absolutas com `new URL(href, BASE).href`, nunca concatenando
  texto.

### `chapters` e `afterUrl`

- Sem `afterUrl`: devolva a lista inteira, do primeiro ao último.
- Com `afterUrl`: devolva **só os capítulos depois dele**. É o caminho da
  checagem em segundo plano, que roda várias vezes por dia para cada obra;
  se o site pagina o índice, leia do fim para o começo e pare na página que
  contém `afterUrl`.
- Se `afterUrl` não existir mais no site, devolva a lista inteira. O app
  ignora os capítulos que já tem.
- Lista vazia com `afterUrl` significa "nada novo" e está certo.

### Erros

- **Lance erro, não devolva vazio.** `throw new Error('HTTP 503')` vira uma
  linha clara nos registros; uma lista vazia vira "nenhum resultado" e esconde
  o problema.
- Confira `response.ok` em todo `fetch`.
- Página sem o que você esperava (sem título, sem texto) é erro: o site
  provavelmente mudou. Diga o quê faltou na mensagem.
- Não capture erros para "continuar mesmo assim". Meia lista de capítulos é
  pior que nenhuma.

### Respeite o site

- Faça o mínimo de requisições: uma por operação quando der. `chapter` é
  chamada uma vez por capítulo baixado.
- Se o site limita a frequência (busca a cada N segundos, HTTP 429), trate:
  espere e tente **uma** vez; se insistir, lance erro. O exemplo faz isso na
  busca.
- Não paralelize dezenas de requisições para montar um índice. Em série é
  mais lento e não derruba ninguém.
- O app já espera 1 segundo entre capítulos ao baixar e entre obras ao
  checar; não some pausas longas por conta própria (o prazo é de 60 s).

### Nunca trave a página

- Todo o trabalho tem de ser assíncrono (`await`). Um laço que nunca termina
  (`while (true) {}`) trava o navegador interno inteiro. O app detecta,
  **desliga a fonte** e avisa o dono para reabrir o app.
- Não use `alert`, `confirm`, `prompt`, nem navegue a página
  (`location = …`). Não abra janelas.
- Não deixe temporizadores nem listeners pendurados entre chamadas.

### Sem estado entre chamadas

- Cada função deve funcionar sozinha. A página pode ser recarregada a
  qualquer momento (o app reinjeta o script), e a checagem em segundo plano
  roda num processo separado do app aberto.
- Não guarde nada em `localStorage`, cookies próprios ou variáveis globais
  que uma chamada seguinte precise.

### Texto do capítulo

- Um parágrafo por bloco, separados por `\n\n`. Descarte parágrafos vazios.
- Tire o que não é história: avisos do site, "leia em …", botões, anúncios.
  Faça isso por seletor, não por adivinhação no texto.
- Não traduza nem reescreva. O app tem tradução própria, e ela é escolha do
  dono.

### Verificação de navegador (Cloudflare)

Não tente contornar. Se o site responder 403 ou 503 com desafio, o `fetch`
falha, você lança o erro normalmente e o app oferece ao dono a tela de
verificação no site da fonte. Depois dela, os cookies valem para o script.

O app reconhece sozinho o desafio do Cloudflare. Se o site tem uma
verificação própria (uma página "verificando o navegador" com outro
formato), avise marcando o erro:

```js
throw Object.assign(new Error('o site pediu verificação'), { blocked: true })
```

Com `blocked: true` o app mostra o botão "Verificar" em vez de só o erro.

### Versões

- Qualquer mudança no `.js` exige `sha256` novo e `version` maior no `.json`.
- O app nunca atualiza sozinho: mostra "versão N disponível" na tela Fontes e
  só troca quando o dono confirma, vendo os sites que a versão nova usa.
- Mudou as `origins`? Diga por quê em algum lugar que o dono leia. É a
  mudança que mais merece desconfiança.
- Não mude `id` nem o formato das `key` e das URLs de capítulo entre versões:
  isso deixa as obras já adicionadas órfãs ou com capítulos duplicados.

### Privacidade de quem usa

A fonte recebe o que a pessoa busca e as obras que ela abre. Não mande isso
para nenhum lugar além do site da fonte: sem estatística, sem servidor seu no
meio. O app não consegue impedir requisições a outros domínios, e é por isso
que a lista de `origins` e o código ficam visíveis para quem instala.

## Como testar

1. **Sintaxe:** `node --check site-x.js`.
2. **No navegador do computador:** abra `https://site-x.example/robots.txt`,
   abra o console e cole:

   ```js
   let fonte; const registerSource = (ops) => { fonte = ops };
   // …cole aqui o conteúdo do .js…
   await fonte.search('algum título')
   await fonte.novel('a-key-que-voltou')
   (await fonte.chapters('a-key')).length
   await fonte.chapter('https://site-x.example/…/capitulo-1')
   ```

   É o mesmo ambiente em que o app roda o script.
3. **No app:** copie o `.json` e o `.js` para o telefone e instale por
   "Ou escolher arquivos do aparelho". Busque, adicione uma obra, leia um
   capítulo e rode Avançado → "Testar checagem em segundo plano". Erros
   aparecem em Avançado → Registros com o nome da fonte.
4. **Sem tocar na tela:** `tool/sonda/` instala um app à parte que roda o
   script de exemplo de ponta a ponta e escreve o resultado no logcat. Serve
   de modelo para testar a sua.

Antes de publicar, confira:

- [ ] `search` com um termo que não existe devolve `[]`, sem erro.
- [ ] `chapters` devolve em ordem crescente e sem URL repetida.
- [ ] `chapters(key, urlDoPenúltimo)` devolve exatamente um capítulo.
- [ ] `chapter` devolve só a história, com parágrafos separados por `\n\n`.
- [ ] Toda URL devolvida é HTTPS e de uma das `origins`.
- [ ] O `sha256` do `.json` é o do arquivo que você vai publicar.
