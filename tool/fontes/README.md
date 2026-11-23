# Fontes

Scripts de fonte escritos para o Shoko. **Nada daqui vai dentro do app**: cada
`.js` é instalado por quem quiser, em Fontes → Adicionar fonte → "Ou escolher
um arquivo do aparelho". O guia para escrever uma está em
[`docs/fontes.md`](../../docs/fontes.md).

| Fonte | Arquivo | Site | Idioma |
|---|---|---|---|
| Ranobes | `ranobes/ranobes.js` | ranobes.top | inglês |

## Ranobes

- Busca, Populares (ranking), Recentes, página da obra, capítulos com data e
  leitura.
- O site tem um domínio por idioma com a mesma estrutura. Para o russo, troque
  no cabeçalho `@origin` para `https://ranobes.com`, `@lang` para `ru` e o
  `@id` (por exemplo `shoko/ranobes-ru`).
- O site limita rajadas de pedidos: responde 429/503 e, se insistirem, passa
  a mostrar uma tela "verificando o navegador". O script espera e tenta de
  novo; diante da tela de verificação, avisa o app, que oferece "Verificar".
- Conferido de ponta a ponta contra `ranobes.com` com `testar.mjs`. O domínio
  em inglês fica atrás do Cloudflare e só dá para testá-lo no aparelho.

## Testar uma fonte no computador

`testar.mjs` roda o script num Chrome sem tela, na página do próprio site — o
mesmo ambiente do app — e mostra o resultado de cada operação:

```sh
google-chrome --headless=new --remote-debugging-port=9333 \
  --user-data-dir=/tmp/shoko-chrome about:blank &
node tool/fontes/testar.mjs tool/fontes/ranobes/ranobes.js https://ranobes.com doomsday
```

Vá com calma: rodar o teste várias vezes seguidas dispara o limite do site.
