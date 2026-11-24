import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';

import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'db.dart';
import 'l10n.dart';
import 'main.dart' show db;
import 'settings_widgets.dart';
import 'source_install.dart';
import 'source_repo.dart';
import 'sources.dart';
import 'theme.dart';

/// Screen 18: the sources the novels come from. The app only ships the
/// built-in one; the user adds others by a repository's address. The design's
/// "Shoko catalog" and "Local files" don't exist in the app.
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
              ? t('No source updates')
              : n == 1
              ? t('1 source has a new version: tap it to update')
              : t('{n} sources have a new version: tap one to update', {
                  'n': n,
                }),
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(t('Did not update: {error}', {'error': e.message})),
        ),
      );
    }
  }

  /// The source's novels stay in the library, "without a source", until it comes back.
  Future<void> _remove(SourceRow row) async {
    final n = await db.novelsOfSource(row.id);
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(t('Remove {name}?', {'name': row.name})),
        content: Text(
          n == 0
              ? t('No novel in your library comes from this source.')
              : n == 1
              ? t(
                  '1 novel stays in the library without a source: the downloaded chapters still open, but it does not update or download until the source is added again.',
                )
              : t(
                  '{n} novels stay in the library without a source: the downloaded chapters still open, but they do not update or download until the source is added again.',
                  {'n': n},
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(t('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(t('Remove')),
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
                t('SITES IT USES'),
                [for (final o in row.origins) Uri.parse(o).host].join('\n'),
              ),
              line(
                t('REPOSITORY'),
                row.repoUrl == '$fileRepo'
                    ? t('Installed from device files (no automatic updates)')
                    : row.repoUrl ?? '—',
              ),
              line(
                t('VERSION'),
                '${row.version} · ${row.lang.toUpperCase()} · ${row.id}',
              ),
              // The new version may change sites: shown to the user before accepting.
              if (update != null)
                line(
                  t('VERSION {version} USES', {'version': update.version}),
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
                    child: Text(
                      t('Update to version {version}', {
                        'version': update.version,
                      }),
                    ),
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
                  label: Text(t('Remove source')),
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
                t('Novels · {lang} · built into the app', {
                  'lang': row.lang.toUpperCase(),
                }),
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
        ? (shokoDanger, t('Froze the app and was turned off'))
        : update != null
        ? (
            accent,
            t('Version {version} available', {'version': update.version}),
          )
        : row.enabled
        ? (
            shokoSuccess,
            t('Active · version {version}', {'version': row.version}),
          )
        : (shokoFaint, t('Not in search'));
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
                  label: t('Drag {name}', {'name': row.name}),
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
              t('Sources'),
              actions: [
                PopupMenuButton<void>(
                  icon: const Icon(Symbols.more_vert_rounded),
                  tooltip: t('More'),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      onTap: () => _findUpdates(tell: true),
                      child: Text(t('Check for updates')),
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
                      t(
                        'Shoko does not ship with third-party sources. You add your own by the repository address — and their content is the responsibility of whoever maintains them.',
                      ),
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
            GroupTitle(t('INCLUDED')),
            GroupCard(children: [for (final r in builtin) _builtin(r)]),
            GroupTitle(
              t('ADDED BY YOU'),
              trailing: added.length > 1 ? t('drag to prioritize') : null,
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
                          t('Add source'),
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
            SettingNote(
              t(
                'Turning a source off only takes it out of search: its novels still open and update. Tap a source to see the sites it uses, update or remove it.',
              ),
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

/// "Add source" sheet: paste the address, the app downloads and checks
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
      if (url == null) throw RepoException(t('invalid address'));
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
        throw RepoException(t('pick only one .json file at a time'));
      }
      if (lists.isEmpty) {
        // No repository: each .js carries its own data in the header.
        final scripts = files.keys.where(
          (n) => n.toLowerCase().endsWith('.js'),
        );
        if (scripts.isEmpty) {
          throw RepoException(
            t(
              'pick the .js file of the source (or the .json of a repository with its .js files)',
            ),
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
          throw RepoException(
            t('the file {file} is missing (the script of {source})', {
              'file': name,
              'source': s.name,
            }),
          );
        }
        if (!scriptMatches(files[name]!, s.sha256)) {
          throw RepoException(
            t('the file {file} does not match the sha256 in the repository', {
              'file': name,
            }),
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
    final count = n == 1 ? t('1 source') : t('{n} sources', {'n': n});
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
                t('Add source'),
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
                t(
                  'Paste the repository address. Shoko checks the format before installing.',
                ),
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
                  label: Text(t('Or pick a file from the device')),
                ),
              ),
              const SizedBox(height: 8),
              if (repo != null)
                _card(
                  Symbols.check_circle_rounded,
                  shokoSuccess,
                  _files == null ? t('Valid repository') : t('Files checked'),
                  [
                    '$count · ${{for (final s in repo.sources) s.lang.toUpperCase()}.join(', ')}',
                    for (final s in repo.sources)
                      '${s.name} — ${[for (final o in s.origins) Uri.parse(o).host].join(', ')}',
                  ].join('\n'),
                )
              else if (_error != null)
                _card(
                  Symbols.error_rounded,
                  shokoDanger,
                  t('Could not use this address'),
                  _error!,
                )
              else if (_busy)
                _card(
                  Symbols.pending_rounded,
                  palette.muted,
                  t('Checking the repository…'),
                  t('Downloading and validating the format.'),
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
                      ? t('Add')
                      : _busy
                      ? t('Installing…')
                      : n == 1
                      ? t('Add 1 source')
                      : t('Add {n} sources', {'n': n}),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                t(
                  'A source is third-party code that runs on its own site. It receives what you search for and the novels you open in it — nothing else from the app. The code and the content belong to whoever maintains the repository: only add what you trust.',
                ),
                style: TextStyle(fontSize: 12, height: 1.45, color: shokoDim),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
