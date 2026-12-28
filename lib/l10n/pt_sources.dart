const ptSources = <String, String>{
  'YOUR SOURCES': 'SUAS FONTES',
  'Search in {source}': 'Buscar em {source}',
  'Manga': 'Mangá',
  'Novel': 'Novel',
  'Local backup': 'Backup local',
  'Create or restore a backup file on this device.':
      'Crie ou restaure um arquivo de backup neste aparelho.',
  'SYNC AND EXTERNAL BACKUP': 'SINCRONIZAÇÃO E BACKUP EXTERNO',
  'WebDAV backup and sync': 'Backup e sincronização WebDAV',
  'Use your own server': 'Use seu próprio servidor',
  'Could not read the WebDAV connection':
      'Não foi possível ler a conexão WebDAV',
  'Enter an encryption passphrase': 'Informe uma senha de criptografia',
  'Enter an HTTPS WebDAV folder URL':
      'Informe o endereço HTTPS da pasta WebDAV',
  'WebDAV connection saved': 'Conexão WebDAV salva',
  'Could not save the WebDAV connection':
      'Não foi possível salvar a conexão WebDAV',
  'WebDAV denied access. Check your login and folder permissions.':
      'O WebDAV negou o acesso. Verifique suas credenciais e as permissões da pasta.',
  'The WebDAV file changed. Check the folder and try again.':
      'O arquivo WebDAV mudou. Verifique a pasta e tente novamente.',
  'This server did not provide a strong ETag for a safe overwrite.':
      'O servidor não forneceu um ETag forte para substituir o arquivo com segurança.',
  'Could not open the encrypted file. Check your passphrase.':
      'Não foi possível abrir o arquivo criptografado. Verifique sua senha.',
  'The encrypted file is too large.':
      'O arquivo criptografado é grande demais.',
  'The WebDAV server returned HTTP {status}.':
      'O servidor WebDAV retornou HTTP {status}.',
  'Could not complete the WebDAV operation. Check the connection and try again.':
      'Não foi possível concluir a operação WebDAV. Verifique a conexão e tente novamente.',
  'Upload encrypted backup?': 'Enviar backup criptografado?',
  'This backup includes imported books and comics and replaces the existing backup in this folder.':
      'Este backup inclui livros e quadrinhos importados e substitui o backup existente nesta pasta.',
  'Upload': 'Enviar',
  'Encrypted backup uploaded': 'Backup criptografado enviado',
  'Restore encrypted backup?': 'Restaurar backup criptografado?',
  'Merge the backup into this library. The backup may include script sources.':
      'Mescla o backup com esta biblioteca. O backup pode incluir fontes com script.',
  'There is no encrypted backup in this folder.':
      'Esta pasta não tem backup criptografado.',
  'Reading progress synced': 'Progresso de leitura sincronizado',
  'Use the same WebDAV folder and a strong, separate encryption passphrase on each device.':
      'Use a mesma pasta WebDAV e uma senha de criptografia forte, diferente da senha do servidor, em todos os aparelhos.',
  'HTTPS WebDAV folder URL': 'Endereço HTTPS da pasta WebDAV',
  'WebDAV username': 'Usuário WebDAV',
  'WebDAV password': 'Senha WebDAV',
  'Encryption passphrase': 'Senha de criptografia',
  'Save connection': 'Salvar conexão',
  'Forget connection on this device': 'Esquecer conexão neste aparelho',
  'Sync reading progress': 'Sincronizar progresso de leitura',
  'Keeps the furthest progress for chapters in both libraries.':
      'Mantém o maior progresso nos capítulos presentes nas duas bibliotecas.',
  'Upload encrypted backup': 'Enviar backup criptografado',
  'Includes the library, reading progress, bookmarks and script sources.':
      'Inclui a biblioteca, o progresso de leitura, os marcadores e as fontes com script.',
  'Restore encrypted backup': 'Restaurar backup criptografado',
  'No source updates': 'Nenhuma atualização de fonte',
  '1 source has a new version: tap it to update':
      '1 fonte tem versão nova: toque nela para atualizar',
  '{n} sources have a new version: tap one to update':
      '{n} fontes têm versão nova: toque nela para atualizar',
  'Did not update: {error}': 'Não atualizou: {error}',
  'Remove {name}?': 'Remover {name}?',
  'No novel in your library comes from this source.':
      'Nenhuma obra da sua biblioteca vem desta fonte.',
  '1 novel stays in the library without a source: the downloaded chapters still open, but it does not update or download until the source is added again.':
      '1 obra fica na biblioteca sem fonte: os capítulos baixados continuam abrindo, mas ela não atualiza nem baixa até a fonte ser adicionada de novo.',
  '{n} novels stay in the library without a source: the downloaded chapters still open, but they do not update or download until the source is added again.':
      '{n} obras ficam na biblioteca sem fonte: os capítulos baixados continuam abrindo, mas elas não atualizam nem baixam até a fonte ser adicionada de novo.',
  'Cancel': 'Cancelar',
  'Remove': 'Remover',
  'SITES IT USES': 'SITES QUE ELA USA',
  'REPOSITORY': 'REPOSITÓRIO',
  'Installed from device files (no automatic updates)':
      'Instalada de arquivos do aparelho (sem atualização automática)',
  'VERSION': 'VERSÃO',
  'VERSION {version} USES': 'A VERSÃO {version} USA',
  'Update to version {version}': 'Atualizar para a versão {version}',
  'Remove source': 'Remover fonte',
  'Froze the app and was turned off': 'Travou o app e foi desligada',
  'Version {version} available': 'Versão {version} disponível',
  'Active · version {version}': 'Ativa · versão {version}',
  'Not in search': 'Fora da busca',
  'Drag {name}': 'Arrastar {name}',
  'Sources': 'Fontes',
  'More': 'Mais',
  'Check for updates': 'Procurar atualizações',
  'Shoko does not ship with third-party sources. You add your own by the repository address — and their content is the responsibility of whoever maintains them.':
      'O Shoko não vem com fontes de terceiros. Você adiciona as suas pelo endereço do repositório — e o conteúdo delas é responsabilidade de quem as mantém.',
  'No source installed yet. Shoko reads novels through sources you add: each one teaches it a site.':
      'Nenhuma fonte instalada ainda. O Shoko lê as novels por fontes que você adiciona: cada uma ensina um site a ele.',
  'ADDED BY YOU': 'ADICIONADAS POR VOCÊ',
  'drag to prioritize': 'arraste para priorizar',
  'Add source': 'Adicionar fonte',
  'Turning a source off only takes it out of search: its novels still open and update. Tap a source to see the sites it uses, update or remove it.':
      'Desligar uma fonte só a tira da busca: as obras dela continuam abrindo e atualizando. Toque numa fonte para ver os sites que ela usa, atualizar ou remover.',
  'invalid address': 'endereço inválido',
  'pick only one .json file at a time': 'escolha só um arquivo .json por vez',
  'pick the .js file of the source (or the .json of a repository with its .js files)':
      'escolha o arquivo .js da fonte (ou o .json de um repositório com os .js dele)',
  'the file {file} is missing (the script of {source})':
      'falta o arquivo {file} (o script de {source})',
  'the file {file} does not match the sha256 in the repository':
      'o arquivo {file} não confere com o sha256 do repositório',
  '1 source': '1 fonte',
  '{n} sources': '{n} fontes',
  'Paste the repository address. Shoko checks the format before installing.':
      'Cole o endereço do repositório. O Shoko confere o formato antes de instalar.',
  'Or pick a file from the device': 'Ou escolher um arquivo do aparelho',
  'Valid repository': 'Repositório válido',
  'Files checked': 'Arquivos conferidos',
  'Could not use this address': 'Não deu para usar este endereço',
  'Checking the repository…': 'Conferindo o repositório…',
  'Downloading and validating the format.': 'Baixando e validando o formato.',
  'Add': 'Adicionar',
  'Installing…': 'Instalando…',
  'Add 1 source': 'Adicionar 1 fonte',
  'Add {n} sources': 'Adicionar {n} fontes',
  'A source is third-party code that runs apart inside the app and only reaches its own sites. It receives what you search for and the works you open in it — nothing else from the app. The code and the content belong to whoever maintains the repository: only add what you trust.':
      'Uma fonte é código de terceiros que roda isolado dentro do app e só alcança os sites dela. Ela recebe o que você busca e as obras que abre nela — nada mais do app. O código e o conteúdo são de quem mantém o repositório: só adicione o que você confia.',
  'Could not load.': 'Não deu para carregar.',
  'Try again': 'Tentar de novo',
  'search: {error}': 'busca: {error}',
  '{source} asked for browser verification':
      '{source} pediu verificação de navegador',
  '{source} did not respond': '{source} não respondeu',
  'Verification required': 'Verificação necessária',
  'Verify': 'Verificar',
  'Add to library': 'Adicionar à biblioteca',
  'Explore': 'Explorar',
  'Title or link…': 'Título ou link da obra…',
  'Clear search': 'Limpar busca',
  'RECENT SEARCHES': 'BUSCAS RECENTES',
  'Search by title, or paste the link to a novel or manga page to add it directly.':
      'Busque uma obra pelo título, ou cole o link da página dela para adicionar direto.',
  'No enabled source offers this list.':
      'Nenhuma fonte ligada oferece esta lista.',
  '1 result': '1 resultado',
  '{total} results': '{total} resultados',
  '1 result in {n} sources': '1 resultado em {n} fontes',
  '{total} results in {n} sources': '{total} resultados em {n} fontes',
  'No enabled source to search.': 'Nenhuma fonte ligada para buscar.',
  'Open Sources': 'Abrir Fontes',
  'No results for “{query}”.': 'Nenhum resultado para “{query}”.',
  'Other novels': 'Outras',
  'Downloads': 'Downloads',
  'More options': 'Mais opções',
  'No read chapters to delete': 'Nenhum capítulo lido para apagar',
  '1 read chapter deleted': '1 capítulo lido apagado',
  '{n} read chapters deleted': '{n} capítulos lidos apagados',
  'Delete read chapters': 'Apagar capítulos lidos',
  '{size} free on the device': '{size} livres no aparelho',
  '1 chapter stored': '1 capítulo guardado',
  '{n} chapters stored': '{n} capítulos guardados',
  'In queue': 'Na fila',
  'Resume': 'Retomar',
  'Pause all': 'Pausar tudo',
  'Pause': 'Pausar',
  'Paused {done} of {total}': 'Pausado {done} de {total}',
  'Downloading {done} of {total}': 'Baixando {done} de {total}',
  'Downloaded': 'Baixados',
  'Manage': 'Gerenciar',
  'Nothing downloaded yet. Use the download button on a novel page.':
      'Nada baixado ainda. Use o botão de download na página de uma obra.',
  'Novel · 1 chapter': 'Novel · 1 capítulo',
  'Novel · {n} chapters': 'Novel · {n} capítulos',
  'Manga · 1 chapter': 'Mangá · 1 capítulo',
  'Manga · {n} chapters': 'Mangá · {n} capítulos',
  'Download only on Wi-Fi': 'Baixar só no Wi-Fi',
  'Frees up space automatically': 'Libera espaço automaticamente',
  'Light': 'Claro',
  'Sepia': 'Sépia',
  'Dark': 'Escuro',
  'All your reading,\n': 'Toda leitura,\n',
  'in one place.': 'num só lugar.',
  'Your novels with new chapter alerts, translation and offline reading.':
      'Suas novels com aviso de capítulo novo, tradução e leitura sem internet.',
  'Back': 'Voltar',
  'Skip': 'Pular',
  'How do you\nlike to read?': 'Como você\nprefere ler?',
  'Starting defaults — everything can change later in the reader and in Profile.':
      'Padrões iniciais — tudo muda depois no leitor e em Perfil.',
  'READING THEME': 'TEMA DE LEITURA',
  '{name} theme': 'Tema {name}',
  'NOVELS': 'NOVELS',
  'Translate automatically': 'Traduzir automaticamente',
  'To Portuguese (Brazil)': 'Para português (Brasil)',
  'Uses the device translator, which downloads the language (about 30 MB) on the first translation. You can switch to an AI in Profile.':
      'Usa o tradutor do aparelho, que baixa o idioma (cerca de 30 MB) na primeira tradução. Dá para trocar por uma IA em Perfil.',
  'Get started': 'Começar',
  'Enter Shoko': 'Entrar no Shoko',
  'Restore a backup': 'Restaurar um backup',
  'Now comes from {source}: {n} chapters':
      'Agora vem de {source}: {n} capítulos',
  'Migrate novel': 'Migrar obra',
  'No source · the current one was removed': 'Sem fonte · a atual foi removida',
  'Currently comes from {source}': 'Hoje vem de {source}',
  'WHERE TO': 'PARA ONDE',
  'searched on every source': 'buscado em todas as fontes',
  'No other source has this novel under this title.':
      'Nenhuma outra fonte tem esta obra com este título.',
  '{source} asked for browser verification.':
      '{source} pediu verificação de navegador.',
  '{source} did not respond.': '{source} não respondeu.',
  'These come along: category, alerts, history and the reading position (by chapter position). The downloaded chapters were from the old source and are deleted; download them again from the new one.':
      'Vão junto: categoria, avisos, histórico e o ponto de leitura (pela posição do capítulo). Os capítulos baixados eram da fonte antiga e são apagados; baixe de novo pela nova.',
  'Could not migrate: {error}': 'Não deu para migrar: {error}',
  'Migrating and checking chapters…': 'Migrando e conferindo capítulos…',
  'Migrate': 'Migrar',
  'Site verification': 'Verificação do site',
  'Done': 'Concluir',
  'The site asked for a browser verification. Wait for the page to load, solve the challenge if one shows up, and tap Done.':
      'O site pediu uma verificação de navegador. Aguarde a página carregar, resolva o desafio se aparecer, e toque em Concluir.',
  'Browser': 'Navegador',
  'Reload': 'Recarregar',
  'the source was updated or removed': 'a fonte foi atualizada ou removida',
  'the answer is larger than {mb} MB': 'a resposta passa de {mb} MB',
};
