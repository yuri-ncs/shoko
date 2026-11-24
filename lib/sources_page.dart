import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';

import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'db.dart';
import 'main.dart' show db;
import 'settings_widgets.dart';
import 'source_install.dart';
import 'source_repo.dart';
import 'sources.dart';
import 'theme.dart';

/// Screen 18: the sources the novels come from. The app only ships the
/// built-in one; the user adds others by a repository's address. The design's
/// "Catálogo Shoko" and "Arquivos locais" don't exist in the app.
class SourcesPage extends StatefulWidget {
  const SourcesPage({super.key});

  @override
  State<SourcesPage> createState() => _SourcesState();
}

class _SourcesState extends State<SourcesPage> {
  List<SourceRow> _rows = [];
  Map<String, RepoSource> _updates = {};
  Set<String> _stuck = {};

  @override
  void initState() {
    super.initState();
    _load().then((_) => _findUpdates());
  }

  Future<void> _load() async {
    final rows = await db.sources();
    final stuck = await stuckSources(db);
    await loadSources(db); // the registry follows what the screen changed
    if (mounted) {
      setState(() {
        _rows = rows;
        _stuck = stuck;
      });
    }
  }

  /// Only here does the app talk to repositories; never in the background.
  Future<void> _findUpdates({bool tell = false}) async {
    final found = await sourceUpdates(db);
    if (!mounted) return;
    setState(() => _updates = {for (final u in found) u.id: u});
    if (!tell) return;
    final n = found.length;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          n == 0
              ? 'Nenhuma atualização de fonte'
              : '$n ${n == 1 ? 'fonte tem' : 'fontes têm'} versão nova: toque nela para atualizar',
        ),
      ),
    );
  }

  Future<void> _toggle(SourceRow row, bool on) async {
    // Re-enabling a source that got stuck is giving it another chance.
    if (on) await markStuck(db, row, stuck: false);
    await db.setSourceEnabled(row.id, on);
    await _load();
  }

  Future<void> _add() async {
    final added = await showModalBottomSheet<bool>(
      context: context,
      sheetAnimationStyle: shokoSheetMotion,
      isScrollControlled: true,
      backgroundColor: palette.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) => const AddSourceSheet(),
    );
    if (added == true) await _load();
  }

  Future<void> _update(SourceRow row, RepoSource to) async {
    try {
      await installRepo(db, Repo('', [to]), Uri.parse(row.repoUrl!));
      _updates.remove(row.id);
      await _load();
    } on RepoException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Não atualizou: ${e.message}')));
    }
  }

  /// The source's novels stay in the library, "sem fonte", until it comes back.
  Future<void> _remove(SourceRow row) async {
    final n = await db.novelsOfSource(row.id);
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remover ${row.name}?'),
        content: Text(
          n == 0
              ? 'Nenhuma obra da sua biblioteca vem desta fonte.'
              : '$n ${n == 1 ? 'obra fica' : 'obras ficam'} na biblioteca sem fonte: '
                    'os capítulos baixados continuam abrindo, mas ${n == 1 ? 'ela não atualiza nem baixa' : 'elas não atualizam nem baixam'} '
                    'até a fonte ser adicionada de novo.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remover'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await db.deleteSource(row.id);
    await _load();
  }

  Future<void> _details(SourceRow row) {
    final update = _updates[row.id];
    Widget line(String label, String value) => Padding(
      padding: const EdgeInsets.fromLTRB(22, 6, 22, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Kicker(label),
          const SizedBox(height: 3),
          Text(value, style: const TextStyle(fontSize: 14, height: 1.4)),
        ],
      ),
    );
    return showModalBottomSheet<void>(
      context: context,
      sheetAnimationStyle: shokoSheetMotion,
      isScrollControlled: true,
      backgroundColor: palette.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _Grabber(),
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 12, 22, 8),
                child: Text(
                  row.name,
                  style: GoogleFonts.instrumentSerif(fontSize: 27, height: 1.1),
                ),
              ),
              line(
                'SITES QUE ELA USA',
                [for (final o in row.origins) Uri.parse(o).host].join('\n'),
              ),
              line(
                'REPOSITÓRIO',
                row.repoUrl == '$fileRepo'
                    ? 'Instalada de arquivos do aparelho (sem atualização automática)'
                    : row.repoUrl ?? '—',
              ),
              line(
                'VERSÃO',
                '${row.version} · ${row.lang.toUpperCase()} · ${row.id}',
              ),
              // The new version may change sites: shown to the user before accepting.
              if (update != null)
                line(
                  'A VERSÃO ${update.version} USA',
                  [
                    for (final o in update.origins) Uri.parse(o).host,
                  ].join('\n'),
                ),
              const SizedBox(height: 10),
              if (update != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 0, 22, 4),
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                    ),
                    onPressed: () {
                      Navigator.pop(ctx);
                      _update(row, update);
                    },
                    child: Text('Atualizar para a versão ${update.version}'),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 22),
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: shokoDanger,
                    minimumSize: const Size.fromHeight(48),
                  ),
                  icon: const Icon(Symbols.delete_rounded, size: 20),
                  label: const Text('Remover fonte'),
                  onPressed: () {
                    Navigator.pop(ctx);
                    _remove(row);
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _builtin(SourceRow row) => Container(
    constraints: const BoxConstraints(minHeight: 58),
    padding: const EdgeInsets.fromLTRB(16, 8, 14, 8),
    child: Row(
      children: [
        Icon(Symbols.verified_rounded, fill: 1, color: accent),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(row.name, style: const TextStyle(fontSize: 15)),
              const SizedBox(height: 2),
              Text(
                'Novels · ${row.lang.toUpperCase()} · já vem no app',
                style: TextStyle(fontSize: 12.5, color: palette.muted),
              ),
            ],
          ),
        ),
        ShokoSwitch(value: row.enabled, onChanged: (v) => _toggle(row, v)),
      ],
    ),
  );

  Widget _added(SourceRow row, int index) {
    final update = _updates[row.id];
    final (dot, status) = _stuck.contains(row.id)
        ? (shokoDanger, 'Travou o app e foi desligada')
        : update != null
        ? (accent, 'Versão ${update.version} disponível')
        : row.enabled
        ? (shokoSuccess, 'Ativa · versão ${row.version}')
        : (shokoFaint, 'Fora da busca');
    return Material(
      key: ValueKey(row.id),
      color: palette.surface,
      child: InkWell(
        onTap: () => _details(row),
        child: Container(
          constraints: const BoxConstraints(minHeight: 58),
          padding: const EdgeInsets.fromLTRB(8, 8, 14, 8),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: palette.ink(.05))),
          ),
          child: Row(
            children: [
              ReorderableDragStartListener(
                index: index,
                child: Semantics(
                  label: 'Arrastar ${row.name}',
                  child: Icon(
                    Symbols.drag_indicator_rounded,
                    size: 20,
                    color: shokoFaint,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            row.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 15),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: palette.surfaceHigh,
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            row.lang.toUpperCase(),
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: .4,
                              color: shokoSoft,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: dot,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            status,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: palette.muted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              ShokoSwitch(
                value: row.enabled,
                onChanged: (v) => _toggle(row, v),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final builtin = _rows.where((r) => r.builtin).toList();
    final added = _rows.where((r) => !r.builtin).toList();
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 44),
          children: [
            PageHeader(
              'Fontes',
              actions: [
                PopupMenuButton<void>(
                  icon: const Icon(Symbols.more_vert_rounded),
                  tooltip: 'Mais',
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      onTap: () => _findUpdates(tell: true),
                      child: const Text('Procurar atualizações'),
                    ),
                  ],
                ),
              ],
            ),
            Container(
              margin: const EdgeInsets.fromLTRB(16, 14, 16, 0),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              decoration: BoxDecoration(
                color: accent.withValues(alpha: .1),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Symbols.info_rounded, color: accentText),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'O Shoko não vem com fontes de terceiros. Você adiciona as suas pelo endereço do repositório — e o conteúdo delas é responsabilidade de quem as mantém.',
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.5,
                        color: shokoSoft,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const GroupTitle('INCLUÍDAS'),
            GroupCard(children: [for (final r in builtin) _builtin(r)]),
            GroupTitle(
              'ADICIONADAS POR VOCÊ',
              trailing: added.length > 1 ? 'arraste para priorizar' : null,
            ),
            GroupCard(
              children: [
                ReorderableListView(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  buildDefaultDragHandles: false,
                  onReorderItem: (from, to) {
                    final list = [...added];
                    list.insert(to, list.removeAt(from));
                    setState(() => _rows = [...builtin, ...list]);
                    // The built-in one always comes first.
                    db
                        .reorderSources([for (final r in _rows) r.id])
                        .then((_) => _load());
                  },
                  children: [for (final (i, r) in added.indexed) _added(r, i)],
                ),
                InkWell(
                  onTap: _add,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      children: [
                        Icon(Symbols.add_circle_rounded, color: accentText),
                        const SizedBox(width: 12),
                        Text(
                          'Adicionar fonte',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: accentText,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SettingNote(
              'Desligar uma fonte só a tira da busca: as obras dela continuam abrindo e atualizando. Toque numa fonte para ver os sites que ela usa, atualizar ou remover.',
            ),
          ],
        ),
      ),
    );
  }
}

class _Grabber extends StatelessWidget {
  const _Grabber();

  @override
  Widget build(BuildContext context) => Center(
    child: Container(
      width: 36,
      height: 4,
      decoration: BoxDecoration(
        color: palette.ink(.25),
        borderRadius: BorderRadius.circular(2),
      ),
    ),
  );
}

/// "Adicionar fonte" sheet: paste the address, the app downloads and checks
/// the repository, shows what will come in and only installs on the button
/// tap. Closes with `true` if it installed.
class AddSourceSheet extends StatefulWidget {
  /// Only tests pass these two.
  final http.Client? client;
  final String initialUrl;

  /// Tests only: files already "picked" (name -> content).
  final Map<String, String>? initialFiles;
  const AddSourceSheet({
    super.key,
    this.client,
    this.initialUrl = '',
    this.initialFiles,
  });

  @override
  State<AddSourceSheet> createState() => _AddSourceState();
}

class _AddSourceState extends State<AddSourceSheet> {
  late final _field = TextEditingController(text: widget.initialUrl);
  Timer? _debounce;
  Repo? _repo;
  Uri? _url;
  String? _error;

  /// Install from device files: name -> content. Null = over the network.
  Map<String, String>? _files;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialUrl.isNotEmpty) _check();
    if (widget.initialFiles != null) _useFiles(widget.initialFiles!);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _field.dispose();
    super.dispose();
  }

  void _changed(String _) {
    _debounce?.cancel();
    setState(() {
      _repo = null;
      _error = null;
      _files = null;
    });
    _debounce = Timer(const Duration(milliseconds: 600), _check);
  }

  Future<void> _check() async {
    final text = _field.text.trim();
    if (text.isEmpty) return;
    final url = Uri.tryParse(text.contains('://') ? text : 'https://$text');
    setState(() => _busy = true);
    Repo? repo;
    String? error;
    try {
      if (url == null) throw const RepoException('endereço inválido');
      repo = await fetchRepo(url, client: widget.client);
    } on RepoException catch (e) {
      error = e.message;
    }
    // If the text changed while downloading, this response no longer applies.
    if (!mounted || _field.text.trim() != text) return;
    setState(() {
      _busy = false;
      _url = url;
      _repo = repo;
      _error = error;
    });
  }

  /// The user picks a source's `.js` (it describes itself in the header), or a
  /// repository's `.json` together with its `.js` files.
  Future<void> _pickFiles() async {
    final picked = await FilePicker.pickFiles();
    if (picked.isEmpty || !mounted) return;
    final files = <String, String>{};
    for (final f in picked) {
      final bytes = await f.xFile.readAsBytes();
      // Same cap as network content: repository and script are small text.
      if (bytes.length > 1024 * 1024) continue;
      files[f.name] = utf8.decode(bytes, allowMalformed: true);
    }
    if (mounted) _useFiles(files);
  }

  void _useFiles(Map<String, String> files) {
    _debounce?.cancel();
    final lists = files.keys.where((n) => n.toLowerCase().endsWith('.json'));
    Repo? repo;
    String? error;
    try {
      if (lists.length > 1) {
        throw const RepoException('escolha só um arquivo .json por vez');
      }
      if (lists.isEmpty) {
        // No repository: each .js carries its own data in the header.
        final scripts = files.keys.where(
          (n) => n.toLowerCase().endsWith('.js'),
        );
        if (scripts.isEmpty) {
          throw const RepoException(
            'escolha o arquivo .js da fonte (ou o .json de um repositório com os .js dele)',
          );
        }
        repo = Repo('', [
          for (final name in scripts)
            ...parseSourceFile(files[name]!, name).sources,
        ]);
      } else {
        repo = parseRepoFile(files[lists.single]!);
      }
      for (final s in repo.sources) {
        final name = s.scriptUrl.pathSegments.last;
        if (!files.containsKey(name)) {
          throw RepoException('falta o arquivo $name (o script de ${s.name})');
        }
        if (!scriptMatches(files[name]!, s.sha256)) {
          throw RepoException(
            'o arquivo $name não confere com o sha256 do repositório',
          );
        }
      }
    } on RepoException catch (e) {
      repo = null;
      error = e.message;
    }
    _field.clear();
    setState(() {
      _busy = false;
      _files = files;
      _url = fileRepo;
      _repo = repo;
      _error = error;
    });
  }

  Future<void> _install() async {
    setState(() => _busy = true);
    try {
      await installRepo(
        db,
        _repo!,
        _url!,
        client: widget.client,
        files: _files,
      );
      if (mounted) Navigator.pop(context, true);
    } on RepoException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _repo = null;
        _error = e.message;
      });
    }
  }

  Widget _card(IconData icon, Color color, String title, String detail) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: palette.bg,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, fill: 1, color: color),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    detail,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.45,
                      color: palette.muted,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final repo = _repo;
    final n = repo?.sources.length ?? 0;
    final plural = n == 1 ? 'fonte' : 'fontes';
    OutlineInputBorder border(Color c, double w) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: c, width: w),
    );
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          22,
          10,
          22,
          20 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _Grabber(),
              const SizedBox(height: 16),
              Text(
                'Adicionar fonte',
                style: GoogleFonts.instrumentSerif(fontSize: 28, height: 1.1),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _field,
                autofocus: widget.initialUrl.isEmpty,
                autocorrect: false,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.go,
                onChanged: _changed,
                onSubmitted: (_) {
                  _debounce?.cancel();
                  _check();
                },
                style: const TextStyle(fontSize: 14),
                decoration: InputDecoration(
                  hintText: 'https://…/shoko.json',
                  prefixIcon: Icon(
                    Symbols.link_rounded,
                    size: 20,
                    color: palette.muted,
                  ),
                  filled: true,
                  fillColor: palette.bg,
                  constraints: const BoxConstraints(minHeight: 52),
                  enabledBorder: border(palette.ink(.1), 1),
                  focusedBorder: border(accent, 1.5),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Cole o endereço do repositório. O Shoko confere o formato antes de instalar.',
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.45,
                  color: palette.muted,
                ),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(0, 44),
                  ),
                  onPressed: _busy ? null : _pickFiles,
                  icon: const Icon(Symbols.folder_open_rounded, size: 20),
                  label: const Text('Ou escolher um arquivo do aparelho'),
                ),
              ),
              const SizedBox(height: 8),
              if (repo != null)
                _card(
                  Symbols.check_circle_rounded,
                  shokoSuccess,
                  _files == null ? 'Repositório válido' : 'Arquivos conferidos',
                  [
                    '$n $plural · ${{for (final s in repo.sources) s.lang.toUpperCase()}.join(', ')}',
                    for (final s in repo.sources)
                      '${s.name} — ${[for (final o in s.origins) Uri.parse(o).host].join(', ')}',
                  ].join('\n'),
                )
              else if (_error != null)
                _card(
                  Symbols.error_rounded,
                  shokoDanger,
                  'Não deu para usar este endereço',
                  _error!,
                )
              else if (_busy)
                _card(
                  Symbols.pending_rounded,
                  palette.muted,
                  'Conferindo o repositório…',
                  'Baixando e validando o formato.',
                ),
              if (repo != null || _error != null || _busy)
                const SizedBox(height: 16),
              FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                ),
                onPressed: repo == null || _busy ? null : _install,
                child: Text(
                  repo == null
                      ? 'Adicionar'
                      : _busy
                      ? 'Instalando…'
                      : 'Adicionar $n $plural',
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Uma fonte é código de terceiros que roda no site dela. Ela recebe o que você busca e as obras que abre nela — nada mais do app. O código e o conteúdo são de quem mantém o repositório: só adicione o que você confia.',
                style: TextStyle(fontSize: 12, height: 1.45, color: shokoDim),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
