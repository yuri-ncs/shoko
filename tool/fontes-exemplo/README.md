# Fonte de exemplo do Shoko

Este diretório **não vai no app**. Ele mostra como é uma fonte de script e
serve para testar a instalação por repositório no aparelho.

- `freewebnovel.js` — a fonte: registra `search`, `novel`, `chapters` e
  `chapter` com `registerSource({...})`.
- `shoko.json` — o repositório: lista as fontes, os sites que cada uma usa
  (`origins`), o endereço do script e o `sha256` dele.

## Como testar no aparelho

**Por arquivo (o jeito mais simples):** copie `freewebnovel.js` para o
telefone. No app: **Perfil → Configurações → Fontes → Adicionar fonte → Ou
escolher um arquivo do aparelho**, e selecione o `.js`. Ele se descreve no
cabeçalho `==ShokoSource==`, então não precisa do `.json`. Fonte instalada
assim não tem atualização automática (instale o arquivo novo para trocar a
versão).

**Por endereço:** o app só aceita repositório e script por **HTTPS**. Duas
formas simples:

1. **Hospedar os dois arquivos juntos** em qualquer lugar que sirva arquivos
   estáticos por HTTPS (um servidor seu, uma página estática). O `script` do
   `shoko.json` é relativo, então basta os dois ficarem na mesma pasta.
2. **Do próprio computador, por um túnel HTTPS:**

   ```sh
   cd tool/fontes-exemplo
   python3 -m http.server 8000
   # em outro terminal, um túnel HTTPS para a porta 8000, por exemplo:
   cloudflared tunnel --url http://localhost:8000
   ```

   O túnel mostra um endereço `https://….trycloudflare.com`.

No app: **Perfil → Configurações → Fontes → Adicionar fonte**, cole
`https://<seu endereço>/shoko.json`, confira o resumo ("1 fonte · EN",
`freewebnovel.com`) e toque em **Adicionar 1 fonte**.

Depois, em **Explorar**, a busca mostra um grupo "freewebnovel (script de
exemplo)" ao lado do freewebnovel embutido. Uma obra adicionada por ele é
lida, baixada e checada em segundo plano pelo script.

## Escrevendo a sua

O guia completo, com as regras e as boas práticas, está em
[`docs/fontes.md`](../../docs/fontes.md). Em resumo:

```js
registerSource({
  async search(query)           { return [{ key, title, coverUrl }] },
  async novel(key)              { return { title, coverUrl, latestChapterUrl,
                                           author, status, synopsis, url } },
  async chapters(key, afterUrl) { return [{ title, url }] },  // ordem crescente
  async chapter(url)            { return { title, text } },   // parágrafos por \n\n
})
```

- O script roda numa página da **primeira** origem de `origins`
  (`<origem>/robots.txt`), com o `fetch` e o `DOMParser` do navegador.
- `key` é o identificador da obra dentro da fonte; as URLs de capítulo têm de
  ser absolutas, estáveis, HTTPS e de uma das `origins`.
- Com `afterUrl`, devolva só os capítulos posteriores; se ele não existir
  mais, devolva a lista inteira.
- `url` em `novel()` é opcional (habilita "Copiar link").
- Cada chamada tem 60 s. Lançar um erro (`throw new Error('…')`) aparece em
  Avançado → Registros com o nome da fonte.
- `id` não pode ser `freewebnovel` (reservado ao app), e o mesmo `id` vindo de
  outro repositório é recusado.

## Mudou o script?

O app confere o `sha256` na instalação. Depois de editar o `.js`:

```sh
sha256sum freewebnovel.js   # cole o resultado em "sha256" no shoko.json
```

e aumente `version`: o app mostra "versão N disponível" na tela Fontes e só
atualiza quando o dono toca em atualizar. (`flutter test` acusa se o
`sha256` deste exemplo ficar desatualizado.)
