/// Portuguese texts of the core: database, checker, sources, translation,
/// theme, shell and the shared widgets.
const ptCore = <String, String>{
  'Read': 'Lido',
  'Storage': 'Armazenamento',
  'move to files: {e}': 'mudança para arquivos: {e}',
  'this novel, from this source, is already in the library':
      'essa obra, nessa fonte, já está na biblioteca',
  'not a Shoko backup': 'não é um backup do Shoko',
  'backup has an unexpected format': 'backup com formato inesperado',
  'Translation': 'Tradução',
  '{title}, ch. {n}: {e}': '{title}, cap. {n}: {e}',
  '1 chapter downloaded': '1 capítulo baixado',
  '{n} chapters downloaded': '{n} capítulos baixados',
  '1 new chapter': '1 capítulo novo',
  '{n} new chapters': '{n} capítulos novos',
  'Update': 'Atualização',
  '{title} · Ch. {n}': '{title} · Cap. {n}',
  '“{title}” is out. You stopped at ch. {n} — there is 1 waiting for you.':
      '“{title}” saiu. Você parou no cap. {n} — tem 1 te esperando.',
  '“{title}” is out. You stopped at ch. {n} — there are {w} waiting for you.':
      '“{title}” saiu. Você parou no cap. {n} — tem {w} te esperando.',
  '“{title}” is out. There is 1 waiting for you.':
      '“{title}” saiu. tem 1 te esperando.',
  '“{title}” is out. There are {w} waiting for you.':
      '“{title}” saiu. tem {w} te esperando.',
  'Notification': 'Notificação',
  'New chapter alerts (silent)': 'Capítulos novos (silencioso)',
  'New chapter alerts (priority)': 'Capítulos novos (prioridade)',
  'New chapter alerts': 'Capítulos novos',
  'Read now': 'Ler agora',
  'Download': 'Baixar',
  'Mute': 'Silenciar',
  'Weekly digest': 'Resumo da semana',
  'Daily digest': 'Resumo do dia',
  'Download finished': 'Download concluído',
  '{title} · 1 chapter ready to read offline.':
      '{title} · 1 capítulo pronto para ler offline.',
  '{title} · {n} chapters ready to read offline.':
      '{title} · {n} capítulos prontos para ler offline.',
  'Check on open': 'Checagem ao abrir',
  '{n} failure(s) — the site asked for a browser check':
      '{n} falha(s) — o site pediu verificação de navegador',
  '{n} failure(s)': '{n} falha(s)',
  '{a} novel(s) with a new chapter, {f} failure(s) — the site asked for a browser check':
      '{a} obra(s) com capítulo novo, {f} falha(s) — o site pediu verificação de navegador',
  '{a} novel(s) with a new chapter, {f} failure(s)':
      '{a} obra(s) com capítulo novo, {f} falha(s)',
  'Automatic check': 'Checagem automática',
  '1 novel could not be checked': '1 obra não pôde ser checada',
  '{n} novels could not be checked': '{n} obras não puderam ser checadas',
  'did not run: {e}': 'não rodou: {e}',
  'invalid AI address: {url}': 'endereço da IA inválido: {url}',
  'AI server answered HTTP {code}': 'servidor de IA respondeu HTTP {code}',
  'AI server answered HTTP {code}: {why}':
      'servidor de IA respondeu HTTP {code}: {why}',
  'could not list the models: {e}': 'não deu para listar os modelos: {e}',
  'AI address or model not set': 'endereço ou modelo da IA não configurado',
  'AI server did not answer: {e}': 'servidor de IA não respondeu: {e}',
  'AI answer not in the expected format':
      'resposta da IA fora do formato esperado',
  'could not download the translation model':
      'não deu para baixar o modelo de tradução',
  'device translator failed: {e}': 'tradutor do aparelho falhou: {e}',
  'internal browser did not open: {e}': 'navegador interno não abriu: {e}',
  'internal browser did not answer: {e}':
      'navegador interno não respondeu: {e}',
  'the site asks for a few seconds between searches':
      'o site pede alguns segundos entre uma busca e outra',
  'novel page has no title or latest chapter':
      'página da novel sem título ou último capítulo',
  'chapter index is not JSON': 'índice de capítulos não é JSON',
  'chapter index has an unexpected format':
      'índice de capítulos com formato inesperado',
  'chapter index is empty': 'índice de capítulos vazio',
  'chapter has no text': 'capítulo sem texto',
  'site asked for verification (Cloudflare)':
      'site pediu verificação (Cloudflare)',
  'timed out': 'tempo esgotado',
  'last known chapter is no longer in the index':
      'último capítulo conhecido não está mais no índice',
  'Popular': 'Populares',
  'Latest': 'Recentes',
  '{name} hung the internal browser and was turned off. Close and reopen the app.':
      '{name} travou o navegador interno e foi desligada. Feche e abra o app.',
  '{name}: the source did not answer in time':
      '{name}: a fonte não respondeu a tempo',
  '{name}: chapter outside the sites of the source':
      '{name}: capítulo fora dos sites da fonte',
  'cover: {e}': 'capa: {e}',
  'cover is too large': 'capa grande demais',
  'picture is too large': 'imagem grande demais',
  '{what} must come over HTTPS': '{what} precisa vir por HTTPS',
  '{what} answered HTTP {code}': '{what} respondeu HTTP {code}',
  '{what} is too large': '{what} é grande demais',
  'could not download {what}': 'não deu para baixar {what}',
  'the repository': 'o repositório',
  'source {id} is already installed, from {from}':
      'a fonte {id} já está instalada, vinda de {from}',
  'the app itself': 'o próprio app',
  'the script of {name}': 'o script de {name}',
  'missing file {file} (the script of {name})':
      'falta o arquivo {file} (o script de {name})',
  'the script of {name} does not match the sha256 in the repository':
      'o script de {name} não confere com o sha256 do repositório',
  '{file} has no ==ShokoSource== header (id, name, language, version and sites)':
      '{file} não tem o cabeçalho ==ShokoSource== (id, nome, idioma, versão e sites)',
  '{file}: @{name} is missing from the header':
      '{file}: falta @{name} no cabeçalho',
  '{file}: @version must be a whole number':
      '{file}: @version precisa ser um número inteiro',
  'the repository address must be HTTPS':
      'o endereço do repositório precisa ser HTTPS',
  'the address did not return a repository JSON':
      'o endereço não devolveu um JSON de repositório',
  'the repository has no sources': 'o repositório não tem nenhuma fonte',
  'source without an id': 'fonte sem id',
  'repeated id in the repository: {id}': 'id repetido no repositório: {id}',
  'source {id} has no origins (the sites it uses)':
      'fonte {id} sem origins (os sites que ela usa)',
  'source {id}: the origin {origin} must be HTTPS':
      'fonte {id}: a origem {origin} precisa ser HTTPS',
  'source {id}: invalid script address':
      'fonte {id}: endereço do script inválido',
  'source {id}: the script must come over HTTPS':
      'fonte {id}: o script precisa vir por HTTPS',
  'source {id}: malformed sha256': 'fonte {id}: sha256 fora do formato',
  'repository has an unexpected format': 'repositório com formato inesperado',
  'field "{field}" is missing or is not text':
      'campo "{field}" ausente ou não é texto',
  'field "{field}" is missing or is not a number':
      'campo "{field}" ausente ou não é número',
  'source without a language': 'fonte sem idioma',
  'expected an object': 'esperava um objeto',
  'expected a list': 'esperava uma lista',
  'list with more than {max} items': 'lista com mais de {max} itens',
  'latestChapterUrl outside the origins of the source':
      'latestChapterUrl fora das origens da fonte',
  'chapter url outside the origins: {url}':
      'url de capítulo fora das origens: {url}',
  'repeated chapter url: {url}': 'url de capítulo repetida: {url}',
  'chapter came empty': 'capítulo veio vazio',
  'chapter is too large (over 2 MB)': 'capítulo grande demais (mais de 2 MB)',
  'the source could not be loaded: {e}': 'a fonte não pôde ser carregada: {e}',
  'the script hung the internal browser; the source was turned off. Close and reopen the app so the others answer again.':
      'o script travou o navegador interno; a fonte foi desligada. Feche e abra o app para as outras voltarem a responder.',
  '1 chapter will be translated again with the current translator':
      '1 capítulo será traduzido de novo com o tradutor atual',
  '{n} chapters will be translated again with the current translator':
      '{n} capítulos serão traduzidos de novo com o tradutor atual',
  'Server models': 'Modelos do servidor',
  'Translation off — the chapter shows only in the original.':
      'Tradução desligada — o capítulo aparece só no original.',
  'Download the {language} model to see the preview.':
      'Baixe o modelo de {language} para ver a prévia.',
  'The preview shows up when the model finishes downloading.':
      'A prévia aparece quando o modelo terminar de baixar.',
  'No preview — the model download failed.':
      'Sem prévia — o download do modelo falhou.',
  'Translating the sample…': 'Traduzindo o exemplo…',
  'Set up the server below to see the preview.':
      'Configure o servidor abaixo para ver a prévia.',
  'Testing connection…': 'Testando conexão…',
  'No preview — the connection to the server failed.':
      'Sem prévia — a conexão com o servidor falhou.',
  'Tap “Test connection” to see the preview.':
      'Toque em “Testar conexão” para ver a prévia.',
  'Hide key': 'Ocultar chave',
  'Show key': 'Mostrar chave',
  'Not downloaded · about 30 MB': 'Não baixado · cerca de 30 MB',
  'Downloading… about 30 MB': 'Baixando… cerca de 30 MB',
  'Ready · on the device': 'Pronto · no aparelho',
  'Failed: {e}': 'Falhou: {e}',
  'Try again': 'Tentar de novo',
  'ON DEVICE': 'NO APARELHO',
  '{language} model': 'Modelo de {language}',
  'Translate to': 'Traduzir para',
  'LANGUAGE': 'IDIOMA',
  'Delete model': 'Apagar modelo',
  'Frees about 30 MB · can be downloaded again':
      'Libera cerca de 30 MB · dá para baixar de novo',
  'Downloads once (about 30 MB). After that it works without internet.':
      'Baixa uma vez (cerca de 30 MB). Depois funciona sem internet.',
  'BY AI': 'POR IA',
  'API address': 'Endereço da API',
  'E.g. an Ollama on your local network': 'Ex.: um Ollama na sua rede local',
  'Model': 'Modelo',
  'e.g. qwen2.5:7b': 'ex.: qwen2.5:7b',
  'See the server models': 'Ver modelos do servidor',
  'API key': 'Chave da API',
  'Optional': 'Opcional',
  '(optional)': '(opcional)',
  'Kept in the system vault': 'Guardada no cofre do sistema',
  'Test connection': 'Testar conexão',
  'Fill in address and model to test.':
      'Preencha endereço e modelo para testar.',
  'Worked · answered in {s} s': 'Funcionou · respondeu em {s} s',
  '.': ',',
  'Failed': 'Falhou',
  'Check that the server is on and on the same network.':
      'Confira se o servidor está ligado e na mesma rede.',
  'On device': 'No aparelho',
  'By AI': 'Por IA',
  'Off': 'Desligado',
  'Back': 'Voltar',
  'English → {language} · novels': 'Inglês → {language} · novels',
  'PREVIEW': 'PRÉVIA',
  'ORIGINAL · ENGLISH': 'ORIGINAL · INGLÊS',
  'TRANSLATION · {language}': 'TRADUÇÃO · {language}',
  'MODE': 'MODO',
  'Offline translation, done on the phone itself.':
      'Tradução offline, feita no próprio telefone.',
  'Uses a server compatible with the OpenAI API that you set up.':
      'Usa um servidor compatível com a API da OpenAI configurado por você.',
  'Chapters show only in the English original.':
      'Os capítulos aparecem só no original em inglês.',
  'AUTOMATIC': 'AUTOMÁTICO',
  'Translate automatically': 'Traduzir automaticamente',
  'Pick a mode first': 'Escolha um modo primeiro',
  'When opening and downloading chapters': 'Ao abrir e ao baixar capítulos',
  'By AI, the chapter text is sent to the server you set up. On device, nothing leaves the phone.':
      'Por IA, o texto do capítulo é enviado ao servidor que você configurou. No aparelho, nada sai do telefone.',
  'Right away': 'Na hora',
  '1 min': '1 min',
  '5 min': '5 min',
  'Unlock Shoko': 'Desbloquear o Shoko',
  'Unlocked': 'Desbloqueado',
  'The PINs do not match': 'Os PINs não batem',
  'Create a PIN': 'Crie um PIN',
  'Repeat the PIN': 'Repita o PIN',
  'Wrong PIN': 'PIN incorreto',
  'Enter your PIN': 'Digite seu PIN',
  '{n} of 4 digits': '{n} de 4 dígitos',
  'Use fingerprint or face': 'Usar digital ou rosto',
  'Delete': 'Apagar',
  'Cancel': 'Cancelar',
  'Asks for the PIN when opening the app and when showing hidden categories. Profile → Privacy.':
      'Pede o PIN ao abrir o app e ao mostrar categorias ocultas. Perfil → Privacidade.',
  'Home': 'Início',
  'Library': 'Biblioteca',
  'Explore': 'Explorar',
  'Downloads': 'Downloads',
  'Profile': 'Perfil',
  'Downloading {n} of {total}': 'Baixando {n} de {total}',
  'System': 'Sistema',
  'Automatic': 'Automático',
  'Follows the device': 'Segue o aparelho',
  'Light': 'Claro',
  'Paper': 'Papel',
  'Best by day and under strong light': 'Melhor de dia e sob luz forte',
  'Dark': 'Escuro',
  'Default': 'Padrão',
  'The Shoko default': 'O padrão do Shoko',
  'AMOLED': 'AMOLED',
  'Pure black': 'Preto puro',
  'Saves battery on OLED screens': 'Economiza bateria em telas OLED',
  'Sepia': 'Sépia',
  'Loading': 'Carregando',
  'Terms of use': 'Termos de uso',
  'NEW CHAPTER': 'NOVO CAPÍTULO',
  'NEW CHAPTERS': 'NOVOS CAPÍTULOS',
  '{n} new chapters · {title}': '{n} capítulos novos · {title}',
  'Read novel': 'Ler',
  'Dismiss': 'Dispensar',
  'checked {n} days ago': 'checado há {n} dias',
  'Chapter alerts may not arrive': 'Aviso de capítulos pode não chegar',
  '{maker} devices tend to close background tasks. For Shoko to tell you about new chapters every day, exempt it from battery optimization.':
      'Aparelhos {maker} costumam encerrar tarefas em segundo plano. Para o Shoko avisar de capítulos novos todo dia, libere-o da otimização de bateria.',
  'Do not show again': 'Não mostrar de novo',
  'Not now': 'Agora não',
  'Back to top': 'Voltar ao topo',
  'Allow': 'Liberar',
  'Notify when a new chapter comes out?': 'Avisar quando sair capítulo novo?',
  'Only for the novels you choose': 'Só das obras que você escolher',
  'One check a day, in the background':
      'Uma checagem por dia, em segundo plano',
  'You can change it anytime in Profile':
      'Dá pra mudar quando quiser em Perfil',
  'Turn on notifications': 'Ativar notificações',
  'Notifications on · adjust anytime in Profile':
      'Notificações ativadas · ajuste quando quiser em Perfil',
  'All right — you can turn them on later in Profile':
      'Tudo bem — dá pra ativar depois em Perfil',
  'All done': 'Concluído',
  'Save': 'Salvar',
  'the script did not register the source': 'o script não registrou a fonte',
  'the script did not start: {e}': 'o script não iniciou: {e}',
  'cover: no image': 'capa: sem imagem',
  'the source does not have the operation {op}':
      'a fonte não tem a operação {op}',
};
