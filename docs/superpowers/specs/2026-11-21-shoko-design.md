# Shoko — desenho da primeira versão

Data: 2026-11-21

## Intenção

App Android pessoal para ler novels do freewebnovel.com e ser avisado quando sai
capítulo novo. Hoje o dono lê no site e não recebe aviso nenhum; ele confere
manualmente, em geral à noite antes de dormir. É um projeto pessoal, de um
usuário só, e a prioridade declarada é ter algo funcional rápido.

## Objetivos

- Manter uma biblioteca de novels acompanhadas.
- Ler os capítulos dentro do app, retomando de onde parou.
- Receber uma notificação quando houver capítulo novo, com checagem diária.

## Fora da primeira versão

Mangás, outros sites, baixar a novel inteira de antemão, conta ou sincronização
entre aparelhos, iOS, publicação em loja.

## O que faria isto falhar mesmo funcionando

- Notificação que não chega, ou que repete capítulos já avisados.
- Perder a posição de leitura.
- Exigir servidor, conta ou manutenção fora do celular.

## Restrições

- Pasta do projeto: `/home/yurineves/Documents/pessoal/shoko`. Pacote Flutter
  `shoko`, nome exibido "Shoko".
- Ambiente já instalado: Flutter em `~/flutter`, Android SDK em `~/Android/Sdk`,
  JDK 17.
- O site não tem RSS nem API. Fica atrás do Cloudflare; em 2026-11-21 uma
  requisição HTTP simples com User-Agent de navegador móvel retornou 200 sem
  desafio. Isso pode mudar e é o principal risco.
- Android só garante trabalho periódico em segundo plano de forma aproximada
  (pode atrasar por economia de bateria). O dono aceitou: ele checa uma vez por
  dia.

## Abordagens consideradas

1. **Kotlin + Jetpack Compose, tudo no celular.** Caminho mais curto no Android,
   sem camada de plugin. Só Android.
2. **Flutter, tudo no celular (escolhida pelo dono).** Mesma arquitetura, com a
   porta aberta para iOS. A tarefa em segundo plano passa por plugin e roda num
   isolate separado, o que dá mais trabalho de configuração; para uma checagem
   diária, é aceitável.
3. **Servidor que checa + app fino com push.** Aviso imediato e independente de
   plataforma, mas exige manter um servidor. Descartada.
4. **Rust (núcleo Rust + casca Kotlin, ou Tauri 2).** Possível, porém com mais
   configuração e sem ganho para o uso. Descartada pelo dono.

## Como o site funciona (levantado em 2026-11-21)

- Página da novel: `https://freewebnovel.com/novel/<slug>`.
  - Título em `h1.tit`; capa em `div.pic img` (`src` relativo).
  - Metadados: `og:novel:lastest_chapter_url`, `og:novel:lastest_chapter_name`
    (grafia "lastest" é do site), `og:novel:update_time`, `og:novel:status`.
  - Lista de capítulos em `ul#idData li a` (href e título), **paginada em 40 por
    página**; as páginas estão nas opções de `select#indexselect`.
- Capítulo: `https://freewebnovel.com/novel/<slug>/chapter-<n>`.
  - Título em `span.chapter`; texto em `div#article`, em parágrafos `<p>`.
  - Navegação em `a#prev_url` e `a#next_url` (no último capítulo, `next_url`
    aponta para a página da novel).
- Busca: `POST https://freewebnovel.com/search` com o campo de formulário
  `keyword`; o resultado traz links `/novel/<slug>`.

## Comportamento

### Biblioteca (tela inicial)

Lista das novels acompanhadas, com capa, título e contador de capítulos não
lidos. Puxar para baixo faz a checagem de capítulos novos na hora. Um botão `+`
abre a tela de adicionar. Pressionar e segurar uma novel permite removê-la.

### Adicionar novel

Campo único: se o texto for um link `freewebnovel.com/novel/<slug>`, adiciona
direto; caso contrário, busca por nome e lista os resultados para tocar. Ao
adicionar, o app baixa os metadados e a lista completa de capítulos.

### Tela da novel

Botão "Continuar" no capítulo onde parou e a lista de capítulos, do mais novo
para o mais antigo. Tocar num capítulo abre o leitor nele.

### Leitor

Texto em rolagem vertical, tema escuro, ajuste de tamanho da fonte (guardado),
botões de capítulo anterior e próximo. O conteúdo é baixado ao abrir e fica
guardado no aparelho; capítulo já aberto pode ser relido sem internet.

### Progresso e não lidos *(decisão do construtor do desenho, não do dono)*

O progresso de cada novel é um ponteiro único: um capítulo e a posição de
rolagem nele. O ponteiro **só avança sozinho**: abrir um capítulo posterior ao
ponteiro move o ponteiro para ele; abrir um capítulo anterior (releitura ou
toque por engano) não mexe em nada. Para voltar o ponteiro de propósito,
pressionar e segurar um capítulo na lista oferece "Marcar como ponto de
leitura". O contador de não lidos é o número de capítulos depois do ponteiro.
Isso serve a quem já está no capítulo 73 no site: basta abrir o 73 no app e o
contador passa a mostrar só o que vem depois. Não há marcação de lido capítulo
a capítulo.

### Checagem e notificação

- Uma tarefa periódica diária, só com rede disponível, percorre as novels da
  biblioteca.
- Para cada novel faz **uma** requisição à página da novel e compara
  `og:novel:lastest_chapter_url` com o último capítulo conhecido. Se mudou,
  atualiza a lista de capítulos buscando apenas as páginas de índice
  necessárias.
- Havendo capítulos novos, mostra uma notificação por novel, por exemplo
  "Bollywoods King: 2 capítulos novos". Tocar abre a tela daquela novel.
- Cada capítulo é avisado uma única vez: o último capítulo conhecido é gravado
  junto com a atualização da lista.
- O app pede a permissão de notificação (Android 13+) na primeira vez que uma
  novel é adicionada.
- A checagem manual (puxar para baixo) usa o mesmo código da tarefa diária.

### Aviso de fabricante com economia de bateria agressiva *(pedido do dono)*

Ao iniciar, o app verifica o fabricante do aparelho. Se for um dos que costumam
matar tarefas em segundo plano (Samsung, Xiaomi/Redmi/Poco, Huawei/Honor, Oppo,
Realme, Vivo, OnePlus) e o app ainda não estiver isento da otimização de
bateria, mostra um popup explicando que o aviso diário pode não chegar, com um
botão que abre o pedido de isenção do sistema e outro "Agora não".
*(Decisões do construtor do desenho:)* o popup deixa de aparecer quando a
isenção é concedida ou quando o dono marca "Não mostrar de novo"; a lista de
fabricantes fica numa constante única.

O aparelho de uso inicial é um Samsung Galaxy S25 Ultra, portanto o popup
aparece nele e a verificação final deve ser feita nesse aparelho.

### Falhas

- Sem rede, erro HTTP ou página de desafio do Cloudflare: na checagem em segundo
  plano, a novel é pulada em silêncio e tentada no dia seguinte; em ações feitas
  pelo dono (adicionar, abrir capítulo, puxar para baixo), aparece uma mensagem
  curta de erro com opção de tentar de novo.
- Para que um bloqueio permanente não pareça "sem capítulos novos": o app grava
  a data da última checagem bem-sucedida de cada novel, e a biblioteca mostra
  "checado há N dias" em destaque quando passar de 2 dias. Sem notificação
  extra. *(decisão do construtor do desenho)*
- Página com estrutura inesperada (extrator não acha o que procura) é tratada
  como erro, nunca como "zero capítulos". A lista guardada não é apagada por uma
  checagem que falhou.
- Não há, nesta versão, contorno para desafio do Cloudflare (WebView). Se o site
  passar a exigir, isso vira trabalho novo.

## Decisões técnicas *(todas do construtor do desenho; o dono escolheu só Flutter)*

- Dependências, o mínimo: `http`, `html` (parser), `sqflite`, `workmanager`,
  `flutter_local_notifications`, `path`, mais o necessário para ler o
  fabricante e pedir a isenção de bateria (por exemplo `device_info_plus` e
  `permission_handler`, ou um canal nativo curto). Sem biblioteca de gerência de estado;
  `setState`/`ChangeNotifier` bastam para três telas.
- O extrator do freewebnovel fica isolado num único arquivo, com funções puras
  que recebem HTML e devolvem dados (busca, novel, índice, capítulo), sem
  interface abstrata de "fonte" por enquanto. Uma segunda fonte, quando existir,
  justifica a abstração.
- Banco local com duas tabelas: novels (slug, título, capa, último capítulo
  conhecido, capítulo e posição do ponteiro) e capítulos (novel, número de
  ordem, título, url, conteúdo opcional). Toda consulta leva recorte por novel
  ou por id, com índice em (novel, ordem).
- Requisições com User-Agent de navegador móvel e intervalo curto entre novels
  na checagem, para não martelar o site.
- Um teste do extrator com páginas HTML salvas como fixture (novel, índice,
  capítulo, busca). É a parte que quebra quando o site muda.

## Deixado para quem implementar

- Organização dos arquivos e nomes.
- Aparência exata das telas além do descrito (Material 3 padrão, tema escuro).
- Como percorrer as páginas do índice e como ordenar capítulos (o número na URL
  parece sequencial, mas confirmar antes de depender disso).
- Detalhes do agendamento no `workmanager` (intervalo de 24 h, restrição de
  rede, política ao reiniciar o aparelho).
- Verificação final num aparelho ou emulador Android: adicionar uma novel, ler,
  fechar e reabrir na mesma posição, e forçar a tarefa de checagem para ver a
  notificação.

## Adendo de 2026-11-21: o que mudou na implementação

- **Rede pelo WebView.** O Cloudflare do site responde 403 ao cliente HTTP do
  Dart (bloqueio pela conexão TLS, não por cookie). Por decisão do dono, as
  requisições passam por um WebView invisível do aparelho
  (`lib/browser_client.dart`), inclusive na tarefa diária. Isso substitui o item
  "não há contorno para desafio do Cloudflare".
- **Tela de verificação.** Quando o site responde com bloqueio (403/503 ou
  página de desafio) numa ação do dono, o app abre o site num WebView visível
  para ele resolver o desafio e tocar em "Concluir". Os cookies ficam no WebView
  do aparelho, o mesmo que faz as requisições.
- **Navegador anunciado.** Engrenagem na biblioteca: User-Agent do WebView,
  vazio = padrão do aparelho.
- **Índice de capítulos.** Vem de `GET /novel/<slug>?ajax=chapters&page=N&pageSize=200`
  (JSON com `html`, `totalPage`), não das opções de `select#indexselect`.
- **Capas.** Ainda baixadas pelo cliente do Dart; se o site as bloquear, aparece
  o ícone genérico.
- **Versões.** Flutter 3.50.1, AGP 9.3.1, Gradle 9.5.0, Kotlin 2.4.20, pacotes
  nas versões mais novas, a pedido do dono.
