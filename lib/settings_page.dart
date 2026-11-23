import 'package:flutter/foundation.dart';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'about_page.dart';
import 'appearance_page.dart';
import 'backup_page.dart';
import 'browser_client.dart';
import 'freewebnovel.dart' show httpClient;
import 'session.dart';
import 'sources.dart' show loadSources;
import 'checker.dart' show runBackgroundCheckNow, scheduleDaily;
import 'content_page.dart';
import 'db.dart';
import 'downloads_page.dart' show formatBytes;
import 'gaps.dart';
import 'history_page.dart';
import 'language_page.dart';
import 'lock.dart';
import 'main.dart' show db;
import 'notifications_page.dart';
import 'onboarding_page.dart';
import 'privacy_page.dart';
import 'settings_pages.dart';
import 'settings_widgets.dart';
import 'sources_page.dart';
import 'shell.dart' show libraryChanged, shellTab;
import 'shelves.dart';
import 'storage_page.dart';
import 'theme.dart';
import 'translation_settings.dart';
import 'translator.dart' show translatorKey, writeAiKey;

/// Uma linha do índice: sem [page], a linha aparece como "EM BREVE".
typedef _Entry = (
  String group,
  IconData icon,
  String label,
  String sub,
  Widget Function()? page,
);

/// Tela 42: índice de todas as configurações; cada linha leva à sua tela.
class SettingsPage extends StatefulWidget {
  /// Com [header], a tela é a aba Perfil: o cabeçalho no lugar do título, sem
  /// botão de voltar, e espaço embaixo para a ilha de navegação.
  final Widget? header;
  const SettingsPage({super.key, this.header});

  @override
  State<SettingsPage> createState() => _SettingsState();
}

class _SettingsState extends State<SettingsPage> {
  String _query = '', _backup = 'Nunca feito', _storage = '', _version = '';
  int _shelves = defaultShelves.length;
  String _translator = 'Desligado';
  String _sources = 'Só a do app';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final shelves = await loadShelves(db);
    final size = await db.fileSize();
    final last = int.tryParse(await db.getSetting(lastBackupKey) ?? '');
    final info = await PackageInfo.fromPlatform();
    final translator = await db.getSetting(translatorKey);
    final added = (await db.sources()).where((s) => !s.builtin).length;
    if (!mounted) return;
    setState(() {
      _translator =
          const {'device': 'No aparelho', 'ai': 'Por IA'}[translator] ??
          'Desligado';
      _shelves = shelves.length;
      _sources = added == 0
          ? 'Só a do app'
          : '$added ${added == 1 ? 'adicionada' : 'adicionadas'}';
      _storage = formatBytes(size);
      _version = 'v${info.version}';
      if (last != null) {
        final days = DateTime.now()
            .difference(DateTime.fromMillisecondsSinceEpoch(last))
            .inDays;
        _backup = days == 0
            ? 'Último: hoje'
            : 'Último: há $days ${days == 1 ? 'dia' : 'dias'}';
      }
    });
  }

  List<_Entry> get _entries => [
    (
      'GERAL',
      Symbols.palette_rounded,
      'Aparência',
      'Tema, cor de destaque, ícone',
      () => const AppearancePage(),
    ),
    (
      'GERAL',
      Symbols.language_rounded,
      'Idioma do app',
      'Português (Brasil)',
      () => const LanguagePage(),
    ),
    (
      'GERAL',
      Symbols.notifications_rounded,
      'Notificações',
      'O quê, quando e de quais obras',
      () => const NotificationsPage(),
    ),
    (
      'LEITURA',
      Symbols.auto_stories_rounded,
      'Leitor de mangá',
      'Direção, toques, imagem',
      null,
    ),
    (
      'LEITURA',
      Symbols.menu_book_rounded,
      'Leitor de novel',
      'Tema, texto, tradução',
      () => const NovelReaderSettingsPage(),
    ),
    (
      'LEITURA',
      Symbols.translate_rounded,
      'Tradução',
      _translator,
      () => const TranslationPage(),
    ),
    (
      'BIBLIOTECA',
      Symbols.book_5_rounded,
      'Biblioteca',
      'Atualização e exibição',
      () => const LibrarySettingsPage(),
    ),
    (
      'BIBLIOTECA',
      Symbols.label_rounded,
      'Categorias',
      '$_shelves categorias',
      () => const CategoriesPage(),
    ),
    (
      'BIBLIOTECA',
      Symbols.download_rounded,
      'Downloads',
      'Wi-Fi e automático',
      () => const DownloadSettingsPage(),
    ),
    (
      'BIBLIOTECA',
      Symbols.extension_rounded,
      'Fontes',
      _sources,
      () => const SourcesPage(),
    ),
    (
      'CONTEÚDO E PRIVACIDADE',
      Symbols.tune_rounded,
      'Conteúdo e filtros',
      'Idiomas das obras',
      () => const ContentPage(),
    ),
    (
      'CONTEÚDO E PRIVACIDADE',
      Symbols.lock_rounded,
      'Privacidade e bloqueio',
      'PIN, categorias ocultas',
      () => const PrivacyPage(),
    ),
    (
      'DADOS',
      Symbols.backup_rounded,
      'Backup e restauração',
      _backup,
      () => const BackupPage(),
    ),
    (
      'DADOS',
      Symbols.storage_rounded,
      'Armazenamento',
      _storage,
      () => const StoragePage(),
    ),
    (
      'DADOS',
      Symbols.build_rounded,
      'Avançado',
      'Registros, navegador, redefinir',
      () => const AdvancedPage(),
    ),
    (
      'OUTROS',
      Symbols.sync_alt_rounded,
      'Rastreamento',
      'MyAnimeList, AniList',
      null,
    ),
    (
      'OUTROS',
      Symbols.info_rounded,
      'Sobre o Shoko',
      _version,
      () => const AboutPage(),
    ),
  ];

  /// A ordem e os grupos em que as linhas aparecem. O que ainda não existe
  /// ("em breve") fica de fora: linha que não abre nada só ocupa espaço.
  static const _layout = {
    'LEITURA': ['Leitor de novel', 'Tradução'],
    'BIBLIOTECA': [
      'Biblioteca',
      'Categorias',
      'Downloads',
      'Fontes',
      'Conteúdo e filtros',
    ],
    'APLICATIVO': [
      'Aparência',
      'Idioma do app',
      'Notificações',
      'Privacidade e bloqueio',
    ],
    'SEUS DADOS': [
      'Histórico',
      'Backup e restauração',
      'Armazenamento',
      'Avançado',
    ],
    '': ['Sobre o Shoko'],
  };

  List<_Entry> get _arranged {
    final all = {
      for (final e in [
        ..._entries,
        (
          '',
          Symbols.history_rounded,
          'Histórico',
          'O que você leu, por dia',
          () => const HistoryPage(),
        ),
      ])
        e.$3: e,
    };
    return [
      for (final group in _layout.entries)
        for (final label in group.value)
          if (all[label] case final e? when e.$5 != null)
            (group.key, e.$2, e.$3, e.$4, e.$5),
    ];
  }

  Widget _row(_Entry e) {
    final (_, icon, label, sub, page) = e;
    if (page != null) {
      return SettingRow(
        icon,
        label,
        subtitle: sub.isEmpty ? null : sub,
        onTap: () async {
          await Navigator.push(
            context,
            MaterialPageRoute<void>(builder: (_) => page()),
          );
          await _load();
        },
      );
    }
    return Semantics(
      label: '$label, em breve',
      child: ExcludeSemantics(
        child: Opacity(
          opacity: .55,
          child: Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.fromLTRB(16, 8, 14, 8),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: palette.ink(.05))),
            ),
            child: Row(
              children: [
                Icon(icon, color: shokoSoft),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(label, style: const TextStyle(fontSize: 15)),
                      Text(
                        sub,
                        style: TextStyle(fontSize: 12.5, color: palette.muted),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: .14),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    'EM BREVE',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      letterSpacing: .8,
                      color: accentText,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final entries = _arranged;
    final found = entries
        .where((e) => '${e.$3} ${e.$4}'.toLowerCase().contains(q))
        .toList();
    final groups = <String>[];
    for (final e in entries) {
      if (!groups.contains(e.$1)) groups.add(e.$1);
    }
    final embedded = widget.header != null;
    final body = SafeArea(
      bottom: !embedded,
      child: ListView(
        padding: EdgeInsets.only(bottom: embedded ? 130 : 44),
        children: [
          widget.header ?? const PageHeader('Configurações', size: 32),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: TextField(
              onChanged: (v) => setState(() => _query = v),
              textInputAction: TextInputAction.search,
              style: const TextStyle(fontSize: 14.5),
              decoration: InputDecoration(
                hintText: 'Buscar configuração',
                hintStyle: TextStyle(fontSize: 14.5, color: shokoDim),
                prefixIcon: Padding(
                  padding: const EdgeInsets.only(left: 16, right: 10),
                  child: Icon(
                    Symbols.search_rounded,
                    size: 20,
                    color: shokoDim,
                  ),
                ),
                prefixIconConstraints: const BoxConstraints(),
                filled: true,
                fillColor: palette.surface,
                isDense: true,
                // 46 de altura, como no design: a linha do texto mais 14 em cima e embaixo.
                constraints: const BoxConstraints.tightFor(height: 46),
                contentPadding: const EdgeInsets.symmetric(vertical: 14),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(23),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          if (q.isNotEmpty) ...[
            const SizedBox(height: 16),
            if (found.isEmpty)
              Padding(
                padding: const EdgeInsets.all(22),
                child: Text(
                  'Nenhuma configuração com esse nome.',
                  style: TextStyle(fontSize: 13.5, color: palette.muted),
                ),
              )
            else
              GroupCard(children: found.map(_row).toList()),
          ] else
            for (final g in groups) ...[
              // Grupo sem nome (o "Sobre", no fim): só o respiro.
              if (g.isEmpty) const SizedBox(height: 24) else GroupTitle(g),
              GroupCard(
                children: entries.where((e) => e.$1 == g).map(_row).toList(),
              ),
            ],
        ],
      ),
    );
    return embedded ? body : Scaffold(body: body);
  }
}

/// Tela 49: ferramentas e zona de perigo.
class AdvancedPage extends StatefulWidget {
  const AdvancedPage({super.key});

  @override
  State<AdvancedPage> createState() => _AdvancedState();
}

class _AdvancedState extends State<AdvancedPage> {
  int _novels = 0, _errorsToday = 0;
  bool _scanning = false;

  /// User-Agent escolhido (vazio = o do aparelho) e o padrão do aparelho.
  String _userAgent = '', _defaultUa = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final novels = await db.novels();
    final now = DateTime.now();
    final errors = await db.errorsSince(DateTime(now.year, now.month, now.day));
    final ua = await customUserAgent(db);
    if (_defaultUa.isEmpty) _defaultUa = await deviceUserAgent();
    if (!mounted) return;
    setState(() {
      _novels = novels.length;
      _errorsToday = errors;
      _userAgent = ua;
    });
  }

  /// Navegador que o app anuncia aos sites (User-Agent do WebView interno).
  Future<void> _editUserAgent() async {
    // Sem escolha própria, mostra o padrão em uso para ver e editar.
    final text = TextEditingController(
      text: _userAgent.isEmpty ? _defaultUa : _userAgent,
    );
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Navegador anunciado'),
        content: TextField(
          controller: text,
          autofocus: true,
          maxLines: 4,
          decoration: const InputDecoration(
            labelText: 'User-Agent',
            helperText: 'Vazio = volta ao padrão do aparelho',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Salvar'),
          ),
        ],
      ),
    );
    var ua = text.text.trim();
    text.dispose();
    if (ok != true) return;
    // Igual ao padrão não é personalizar: continua acompanhando o aparelho.
    if (ua == _defaultUa) ua = '';
    if (ua == _userAgent) return;
    await setCustomUserAgent(db, ua);
    httpClient = BrowserClient(ua);
    await loadSources(db); // as fontes de script usam o mesmo navegador
    await _load();
  }

  void _say(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  /// Procura saltos de numeração em todas as obras e anota nos registros.
  Future<void> _scanGaps() async {
    if (_scanning) return;
    setState(() => _scanning = true);
    var gaps = 0, works = 0;
    for (final n in await db.novels()) {
      final found = findGaps(
        (await db.chapters(n.id)).map((c) => (c.ord, c.title)),
      );
      if (found.isEmpty) continue;
      works++;
      gaps += found.length;
      for (final g in found) {
        await db.addLog(
          'AVISO',
          'Lacunas',
          '${n.title}: faltam os capítulos ${g.from}–${g.to}',
        );
      }
    }
    if (!mounted) return;
    setState(() => _scanning = false);
    _say(
      gaps == 0
          ? 'Nenhuma lacuna encontrada'
          : '$gaps ${gaps == 1 ? 'lacuna' : 'lacunas'} em $works ${works == 1 ? 'obra' : 'obras'} — veja nos registros',
    );
  }

  Future<void> _exportDiagnostic() async {
    final info = await PackageInfo.fromPlatform();
    final logs = await db.logs();
    final text = [
      'Shoko ${info.version}+${info.buildNumber}',
      'Obras: $_novels · banco: ${formatBytes(await db.fileSize())}',
      'Tema: $appThemeId · destaque: $accentName',
      '',
      for (final l in logs)
        '${l.at.toIso8601String()} ${l.level} ${l.source}: ${l.message}',
    ].join('\n');
    // Folha de compartilhar do sistema, com o .txt (cópia em Downloads/Shoko).
    final ok = await saveToDownloads(
      'shoko-diagnostico.txt',
      utf8.encode(text),
      mime: 'text/plain',
      share: true,
    );
    if (!ok) _say('Não deu para preparar o arquivo');
  }

  Future<void> _resetSettings() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Redefinir configurações?'),
        content: const Text(
          'Tema, leitor, downloads e notificações voltam ao padrão. Biblioteca, progresso, categorias e PIN ficam como estão.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Redefinir'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final platform = MediaQuery.platformBrightnessOf(context);
    await db.resetSettings();
    applyAppearance(theme: 'dark', accentLabel: 'Coral', platform: platform);
    await scheduleDaily(db, changed: true);
    libraryChanged.value++;
    _say('Configurações redefinidas');
  }

  Future<void> _wipe() async {
    final platform = MediaQuery.platformBrightnessOf(context);
    await db.wipe();
    await clearPin();
    await writeAiKey('');
    anonymous.value = false;
    hiddenUnlocked.value = false;
    applyAppearance(theme: 'dark', accentLabel: 'Coral', platform: platform);
    await scheduleDaily(db, changed: true);
    libraryChanged.value++;
    shellTab.value = 0;
    if (!mounted) return;
    // De volta ao começo: a apresentação por cima da tela inicial vazia.
    final nav = Navigator.of(context)..popUntil((r) => r.isFirst);
    await nav.push(
      MaterialPageRoute<void>(builder: (_) => const OnboardingPage()),
    );
  }

  /// Folha de confirmação do "Apagar todos os dados".
  Future<void> _askWipe() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      sheetAnimationStyle: shokoSheetMotion,
      backgroundColor: palette.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Icon(
                  Symbols.warning_rounded,
                  size: 30,
                  color: shokoDanger,
                ),
              ),
              Text(
                'Apagar tudo deste aparelho?',
                style: GoogleFonts.instrumentSerif(fontSize: 28, height: 1.05),
              ),
              Text(
                'Não dá para desfazer. Se quiser guardar algo, faça um backup antes.',
                style: TextStyle(
                  fontSize: 14,
                  height: 1.5,
                  color: palette.muted,
                ),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                  backgroundColor: shokoDanger,
                  foregroundColor: palette.light ? Colors.white : shokoOnAccent,
                  textStyle: uiText(fontSize: 15, fontWeight: FontWeight.w600),
                ),
                onPressed: () => Navigator.pop(ctx, 'wipe'),
                child: const Text('Apagar tudo'),
              ),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                  foregroundColor: palette.fg,
                  side: BorderSide(color: palette.ink(.22)),
                  textStyle: uiText(fontSize: 15, fontWeight: FontWeight.w600),
                ),
                onPressed: () => Navigator.pop(ctx, 'backup'),
                child: const Text('Fazer backup antes'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (choice == 'wipe') {
      await _wipe();
    } else if (choice == 'backup') {
      await Navigator.push(
        context,
        MaterialPageRoute<void>(builder: (_) => const BackupPage()),
      );
    }
  }

  Widget _row(
    IconData icon,
    String label,
    String sub, {
    VoidCallback? onTap,
    Widget? trailing,
    bool danger = false,
    bool strong = false,
  }) => InkWell(
    onTap: onTap,
    child: Container(
      constraints: const BoxConstraints(minHeight: 56),
      padding: const EdgeInsets.fromLTRB(16, 8, 14, 8),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: palette.ink(.05))),
      ),
      child: Row(
        children: [
          Icon(icon, color: danger ? shokoDanger : shokoSoft),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 15,
                    color: strong ? shokoDanger : null,
                    fontWeight: strong ? FontWeight.w600 : null,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  sub,
                  style: TextStyle(fontSize: 12.5, color: palette.muted),
                ),
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.only(bottom: 44),
        children: [
          const PageHeader('Avançado', size: 32),
          const GroupTitle('FERRAMENTAS'),
          GroupCard(
            children: [
              _row(
                Symbols.manage_search_rounded,
                'Procurar lacunas em tudo',
                '$_novels ${_novels == 1 ? 'obra' : 'obras'}',
                onTap: _scanGaps,
                trailing: Container(
                  height: 34,
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(17),
                    border: Border.all(color: palette.ink(.2)),
                  ),
                  child: Text(
                    _scanning ? 'Rodando…' : 'Rodar',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: accentText,
                    ),
                  ),
                ),
              ),
              _row(
                Symbols.cloud_sync_rounded,
                'Testar checagem em segundo plano',
                'Roda agora, como a diária; o resultado vai para os registros',
                onTap: () async {
                  await runBackgroundCheckNow();
                  _say('Checagem pedida — veja os registros em um minuto');
                },
              ),
              SettingRow(
                Symbols.public_rounded,
                'Navegador anunciado',
                subtitle: _userAgent.isEmpty
                    ? (_defaultUa.isEmpty ? null : _defaultUa)
                    : _userAgent,
                value: _userAgent.isEmpty ? 'Padrão' : 'Personalizado',
                onTap: _editUserAgent,
              ),
              SettingRow(
                Symbols.receipt_long_rounded,
                'Registros de erro',
                value: '$_errorsToday hoje',
                onTap: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute<void>(builder: (_) => const LogsPage()),
                  );
                  await _load();
                },
              ),
              _row(
                Symbols.waving_hand_rounded,
                'Rever a apresentação',
                'As telas de boas-vindas; não muda nenhum ajuste',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const OnboardingPage(preview: true),
                  ),
                ),
              ),
              _row(
                Symbols.ios_share_rounded,
                'Exportar diagnóstico',
                'Abre o compartilhar do sistema',
                onTap: _exportDiagnostic,
              ),
            ],
          ),
          const GroupTitle('ZONA DE PERIGO'),
          GroupCard(
            children: [
              _row(
                Symbols.settings_backup_restore_rounded,
                'Redefinir configurações',
                'Mantém biblioteca e progresso',
                danger: true,
                onTap: _resetSettings,
              ),
              _row(
                Symbols.delete_forever_rounded,
                'Apagar todos os dados',
                'Biblioteca, progresso, downloads e ajustes',
                danger: true,
                strong: true,
                onTap: _askWipe,
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

/// Tela 50: registros de erro, com filtro por nível.
class LogsPage extends StatefulWidget {
  const LogsPage({super.key});

  @override
  State<LogsPage> createState() => _LogsState();
}

class _LogsState extends State<LogsPage> {
  List<LogRow> _logs = [];
  int _filter = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final logs = await db.logs(level: const [null, 'ERRO', 'AVISO'][_filter]);
    if (mounted) setState(() => _logs = logs);
  }

  String _time(DateTime at) {
    String two(int n) => n.toString().padLeft(2, '0');
    final clock = '${two(at.hour)}:${two(at.minute)}';
    final now = DateTime.now();
    final days = DateTime(
      now.year,
      now.month,
      now.day,
    ).difference(DateTime(at.year, at.month, at.day)).inDays;
    return days == 0
        ? clock
        : days == 1
        ? 'ontem $clock'
        : '${two(at.day)}/${two(at.month)} $clock';
  }

  String get _text => _logs
      .map((l) => '${_time(l.at)} ${l.level} ${l.source}: ${l.message}')
      .join('\n');

  void _say(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  (Color, Color) _colors(String level) => switch (level) {
    'ERRO' => (shokoDanger.withValues(alpha: .14), shokoDanger),
    'AVISO' => (
      const Color(0xFFE8AA4E).withValues(alpha: .14),
      palette.light ? const Color(0xFF8A5A00) : const Color(0xFFE8AA4E),
    ),
    _ => (palette.ink(.08), palette.muted),
  };

  @override
  Widget build(BuildContext context) {
    const mono = TextStyle(fontFamily: 'monospace');
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            PageHeader(
              'Registros de erro',
              size: 32,
              actions: [
                IconButton(
                  icon: const Icon(Symbols.delete_sweep_rounded),
                  tooltip: 'Limpar registros',
                  onPressed: () async {
                    await db.clearLogs();
                    await _load();
                  },
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: SegBar(const ['Tudo', 'Erros', 'Avisos'], _filter, (i) {
                _filter = i;
                _load();
              }, track: palette.surface),
            ),
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(
                    child: _logs.isEmpty
                        ? Center(
                            child: Text(
                              'Nenhum registro por aqui.',
                              style: TextStyle(
                                fontSize: 13.5,
                                color: palette.muted,
                              ),
                            ),
                          )
                        : ListView.builder(
                            padding: const EdgeInsets.only(top: 8, bottom: 130),
                            itemCount: _logs.length,
                            itemBuilder: (_, i) {
                              final l = _logs[i];
                              final (bg, fg) = _colors(l.level);
                              return Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 22,
                                  vertical: 12,
                                ),
                                decoration: BoxDecoration(
                                  border: Border(
                                    bottom: BorderSide(color: palette.ink(.06)),
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  spacing: 5,
                                  children: [
                                    Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 3,
                                          ),
                                          decoration: BoxDecoration(
                                            color: bg,
                                            borderRadius: BorderRadius.circular(
                                              5,
                                            ),
                                          ),
                                          child: Text(
                                            l.level,
                                            style: mono.copyWith(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w700,
                                              letterSpacing: .6,
                                              color: fg,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            l.source,
                                            style: const TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                        Text(
                                          _time(l.at),
                                          style: mono.copyWith(
                                            fontSize: 11.5,
                                            color: shokoDim,
                                          ),
                                        ),
                                      ],
                                    ),
                                    Text(
                                      l.message,
                                      style: mono.copyWith(
                                        fontSize: 12.5,
                                        height: 1.5,
                                        color: shokoSoft,
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(18, 24, 18, 14),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          colors: [
                            palette.bg,
                            palette.bg,
                            palette.bg.withValues(alpha: 0),
                          ],
                          stops: const [0, .72, 1],
                        ),
                      ),
                      child: Row(
                        spacing: 10,
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size.fromHeight(52),
                                foregroundColor: palette.fg,
                                side: BorderSide(color: palette.ink(.22)),
                                textStyle: uiText(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              icon: const Icon(
                                Symbols.content_copy_rounded,
                                size: 19,
                              ),
                              label: const Text('Copiar'),
                              onPressed: _logs.isEmpty
                                  ? null
                                  : () async {
                                      await Clipboard.setData(
                                        ClipboardData(text: _text),
                                      );
                                      _say('Registros copiados');
                                    },
                            ),
                          ),
                          Expanded(
                            child: FilledButton.icon(
                              style: FilledButton.styleFrom(
                                minimumSize: const Size.fromHeight(52),
                                backgroundColor: accent,
                                foregroundColor: shokoOnAccent,
                                textStyle: uiText(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              icon: const Icon(
                                Symbols.ios_share_rounded,
                                size: 19,
                              ),
                              label: const Text('Compartilhar'),
                              onPressed: _logs.isEmpty
                                  ? null
                                  : () async {
                                      final ok = await saveToDownloads(
                                        'shoko-registros.txt',
                                        utf8.encode(_text),
                                        mime: 'text/plain',
                                        share: true,
                                      );
                                      if (!ok) {
                                        _say('Não deu para preparar o arquivo');
                                      }
                                    },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Tela 51: alterar o PIN em três passos (atual, novo, confirmação).
class ChangePinPage extends StatefulWidget {
  const ChangePinPage({super.key});

  @override
  State<ChangePinPage> createState() => _ChangePinState();
}

class _ChangePinState extends State<ChangePinPage> {
  static const _titles = [
    'Digite o PIN atual',
    'Escolha o novo PIN',
    'Confirme o novo PIN',
    'PIN alterado',
  ];
  static const _subs = [
    'Para confirmar que é você',
    '4 números',
    'Digite de novo',
    'Vale a partir de agora',
  ];
  int _step = 0;
  String _input = '', _new = '';
  String? _error;

  Future<void> _press(String digit) async {
    if (_step > 2 || _input.length >= 4) return;
    setState(() {
      _input += digit;
      _error = null;
    });
    if (_input.length < 4) return;
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (!mounted) return;
    final typed = _input;
    String? error;
    var step = _step;
    if (step == 0) {
      typed == await readPin() ? step = 1 : error = 'PIN incorreto';
    } else if (step == 1) {
      _new = typed;
      step = 2;
    } else if (typed == _new) {
      await writePin(typed);
      step = 3;
    } else {
      step = 1;
      error = 'Os PINs não batem — escolha de novo';
    }
    if (error != null) HapticFeedback.vibrate();
    if (!mounted) return;
    setState(() {
      _step = step;
      _input = '';
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final done = _step == 3;
    final tone = done ? shokoSuccess : accent;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            const PageHeader('Alterar PIN', size: 32),
            const SizedBox(height: 34),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: 6,
              children: [
                for (var i = 0; i < 3; i++)
                  Container(
                    width: 34,
                    height: 4,
                    decoration: BoxDecoration(
                      color: i <= (_step > 2 ? 2 : _step)
                          ? accent
                          : palette.ink(.15),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 26),
            Semantics(
              liveRegion: true,
              child: Text(
                _titles[_step],
                style: GoogleFonts.instrumentSerif(
                  fontSize: 30,
                  height: 1.1,
                  color: done ? shokoSuccess : null,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _error ?? _subs[_step],
              style: TextStyle(
                fontSize: 13.5,
                color: _error != null ? shokoDanger : palette.muted,
              ),
            ),
            const SizedBox(height: 22),
            Semantics(
              label: '${_input.length} de 4 dígitos',
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                spacing: 18,
                children: [
                  for (var i = 0; i < 4; i++)
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      width: 14,
                      height: 14,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: done || i < _input.length
                            ? tone
                            : Colors.transparent,
                        border: Border.all(
                          width: 1.5,
                          color: done || i < _input.length
                              ? tone
                              : palette.ink(.35),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (!done) ...[
              const SizedBox(height: 40),
              SizedBox(
                width: 76 * 3 + 26 * 2,
                child: Wrap(
                  spacing: 26,
                  runSpacing: 16,
                  children: [
                    for (final k in const [
                      '1',
                      '2',
                      '3',
                      '4',
                      '5',
                      '6',
                      '7',
                      '8',
                      '9',
                      '',
                      '0',
                      'del',
                    ])
                      SizedBox(
                        width: 76,
                        height: 76,
                        child: k.isEmpty
                            ? null
                            : Material(
                                color: k == 'del'
                                    ? Colors.transparent
                                    : palette.surface,
                                shape: const CircleBorder(),
                                clipBehavior: Clip.antiAlias,
                                child: InkWell(
                                  onTap: k == 'del'
                                      ? () => setState(
                                          () => _input = _input.isEmpty
                                              ? ''
                                              : _input.substring(
                                                  0,
                                                  _input.length - 1,
                                                ),
                                        )
                                      : () => _press(k),
                                  child: Center(
                                    child: k == 'del'
                                        ? Icon(
                                            Symbols.backspace_rounded,
                                            size: 26,
                                            color: shokoSoft,
                                            semanticLabel: 'Apagar',
                                          )
                                        : Text(
                                            k,
                                            style: const TextStyle(
                                              fontSize: 30,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                  ),
                                ),
                              ),
                      ),
                  ],
                ),
              ),
            ] else ...[
              const SizedBox(height: 50),
              Icon(
                Symbols.check_circle_rounded,
                size: 56,
                fill: 1,
                color: shokoSuccess,
              ),
              const SizedBox(height: 18),
              FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 26),
                  backgroundColor: accent,
                  foregroundColor: shokoOnAccent,
                  textStyle: uiText(fontSize: 15, fontWeight: FontWeight.w600),
                ),
                onPressed: () => Navigator.pop(context),
                child: const Text('Concluir'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Tela 52: um documento legal; o mesmo modelo serve para Termos e Privacidade.
class LegalPage extends StatelessWidget {
  final String title;
  final List<(String, String)> sections;
  const LegalPage(this.title, this.sections, {super.key});

  static const terms = [
    (
      '1. O que é o Shoko',
      'Um leitor de novels (e, no futuro, mangás e webtoons). Mostra obras de fontes que você mesmo adicionar.',
    ),
    (
      '2. Conteúdo de terceiros',
      'O Shoko não hospeda nem distribui obras de fontes externas. Quem adiciona uma fonte é responsável por ela e pelo uso que faz do conteúdo.',
    ),
    (
      '3. Seus dados',
      'Por enquanto tudo fica neste aparelho. Não coletamos sua biblioteca nem seu histórico.',
    ),
    ('4. Mudanças', 'Avisaremos dentro do app quando estes termos mudarem.'),
  ];

  static const privacy = [
    (
      '1. O que fica no aparelho',
      'Biblioteca, progresso, histórico, capítulos baixados e ajustes ficam num banco local. O PIN e a chave da IA ficam no cofre do sistema.',
    ),
    (
      '2. O que sai do aparelho',
      'Pedidos às fontes que você adicionou, para buscar obras e capítulos. Com a tradução por IA ligada, o texto do capítulo vai para o servidor que você configurou.',
    ),
    (
      '3. O que não existe',
      'Conta, anúncios, análise de uso e envio automático de relatórios de erro.',
    ),
    (
      '4. Apagar tudo',
      'Configurações → Avançado → Apagar todos os dados remove tudo deste aparelho.',
    ),
  ];

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Column(
        children: [
          PageHeader(title, size: 32),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(22, 6, 22, 40),
              children: [
                Text(
                  'Versão 1.0 · atualizado em 22 nov 2026',
                  style: TextStyle(fontSize: 12.5, color: palette.muted),
                ),
                Container(
                  margin: const EdgeInsets.only(top: 12),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: .12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    'Rascunho de exemplo — o texto final precisa ser revisado por um advogado.',
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.45,
                      color: accentText,
                    ),
                  ),
                ),
                for (final (heading, body) in sections) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 22, bottom: 6),
                    child: Semantics(
                      header: true,
                      child: Text(
                        heading,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  Text(
                    body,
                    style: TextStyle(
                      fontSize: 14.5,
                      height: 1.6,
                      color: shokoSoft,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

/// Ajuste com a última versão cujas novidades o dono já viu.
const seenVersionKey = 'seen_version';

/// Tela 53: novidades da versão; aberta em Sobre e mostrada uma vez após atualizar.
class WhatsNewPage extends StatelessWidget {
  const WhatsNewPage({super.key});

  /// (versão, data, itens), da mais nova para a mais antiga.
  static const releases = [
    (
      '1.0.0',
      '22 nov 2026',
      [
        'Todas as configurações reunidas numa tela, com busca',
        'Padrões do leitor de novel com prévia ao vivo',
        'Categorias: criar, reordenar, renomear e apagar',
        'Ícones alternativos em Aparência',
        'Fila de downloads pausável e “Baixar só no Wi-Fi”',
        'Registros de erro e ferramentas em Avançado',
      ],
    ),
  ];

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Column(
        children: [
          const PageHeader('Novidades', size: 32),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 40),
              children: [
                for (final (i, (version, date, items)) in releases.indexed)
                  Opacity(
                    opacity: i == 0 ? 1 : .75,
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: palette.surface,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Column(
                        spacing: 10,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.baseline,
                            textBaseline: TextBaseline.alphabetic,
                            children: [
                              Text(
                                version,
                                style: GoogleFonts.instrumentSerif(
                                  fontSize: 28,
                                  height: 1,
                                ),
                              ),
                              const SizedBox(width: 10),
                              if (i == 0)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: accent,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: const Text(
                                    'ATUAL',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: .8,
                                      color: shokoOnAccent,
                                    ),
                                  ),
                                ),
                              const Spacer(),
                              Text(
                                date,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: palette.muted,
                                ),
                              ),
                            ],
                          ),
                          for (final item in items)
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(
                                  Symbols.add_rounded,
                                  size: 18,
                                  color: i == 0 ? accentText : palette.muted,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    item,
                                    style: TextStyle(
                                      fontSize: 14,
                                      height: 1.45,
                                      color: palette.light
                                          ? palette.fg
                                          : const Color(0xFFE6DFD3),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

/// Licenças de código aberto no modelo da tela 52: a lista do LicenseRegistry,
/// um pacote por linha; tocar abre o texto.
class LicensesPage extends StatefulWidget {
  const LicensesPage({super.key});

  @override
  State<LicensesPage> createState() => _LicensesState();
}

class _LicensesState extends State<LicensesPage> {
  Map<String, List<String>>? _byPackage; // pacote -> textos das licenças

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final map = <String, List<String>>{};
    await for (final entry in LicenseRegistry.licenses) {
      final text = entry.paragraphs.map((p) => p.text).join('\n\n');
      for (final package in entry.packages) {
        map.putIfAbsent(package, () => []).add(text);
      }
    }
    if (mounted) {
      setState(
        () => _byPackage = Map.fromEntries(
          map.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final packages = _byPackage;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            const PageHeader('Licenças', size: 32),
            Expanded(
              child: packages == null
                  ? const Padding(
                      padding: EdgeInsets.fromLTRB(22, 18, 22, 0),
                      child: Column(children: [SkeletonRow(), SkeletonRow()]),
                    )
                  : ListView(
                      padding: const EdgeInsets.only(top: 6, bottom: 40),
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(22, 0, 22, 12),
                          child: Text(
                            '${packages.length} pacotes de código aberto fazem parte do Shoko.',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: palette.muted,
                            ),
                          ),
                        ),
                        GroupCard(
                          children: [
                            for (final e in packages.entries)
                              SettingRow(
                                Symbols.code_rounded,
                                e.key,
                                subtitle: e.value.length == 1
                                    ? '1 licença'
                                    : '${e.value.length} licenças',
                                onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute<void>(
                                    builder: (_) =>
                                        _LicenseText(e.key, e.value),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LicenseText extends StatelessWidget {
  final String package;
  final List<String> texts;
  const _LicenseText(this.package, this.texts);

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Column(
        children: [
          PageHeader(package, size: 32),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(22, 6, 22, 40),
              itemCount: texts.length,
              separatorBuilder: (_, _) =>
                  Divider(height: 36, color: palette.ink(.08)),
              itemBuilder: (_, i) => Text(
                texts[i],
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.5,
                  fontFamily: 'monospace',
                  color: shokoSoft,
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
