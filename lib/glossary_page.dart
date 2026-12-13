import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'db.dart';
import 'l10n.dart';
import 'translator.dart';

class GlossaryPage extends StatefulWidget {
  final Db db;
  final NovelRow novel;

  const GlossaryPage({super.key, required this.db, required this.novel});

  @override
  State<GlossaryPage> createState() => _GlossaryPageState();
}

class _GlossaryPageState extends State<GlossaryPage> {
  String? _to;
  Map<String, String> _terms = const {};
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final to = _to ?? await translateTo(widget.db);
    final terms = await widget.db.translationGlossary(widget.novel.id, to);
    if (!mounted) return;
    setState(() {
      _to = to;
      _terms = terms;
    });
  }

  Future<void> _edit([String? term]) async {
    final to = _to;
    if (to == null || _saving) return;
    final entry = await showDialog<(String, String)>(
      context: context,
      builder: (_) => _TermDialog(
        term: term,
        replacement: _terms[term],
        otherTerms: {
          for (final key in _terms.keys)
            if (term != key) key.toLowerCase(),
        },
      ),
    );
    if (!mounted || entry == null) return;
    await _save(
      () => widget.db.saveGlossaryTerm(
        widget.novel.id,
        to,
        entry.$1,
        entry.$2,
        previousTerm: term,
      ),
    );
  }

  Future<void> _save(Future<void> Function() change) async {
    setState(() => _saving = true);
    try {
      await change();
      await _load();
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(t('Could not save the glossary'))),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final to = _to;
    return Scaffold(
      appBar: AppBar(title: Text(t('Translation glossary'))),
      floatingActionButton: to == null
          ? null
          : FloatingActionButton.extended(
              onPressed: _saving ? null : _edit,
              icon: const Icon(Symbols.add_rounded),
              label: Text(t('Add term')),
            ),
      body: to == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
              children: [
                ListTile(
                  title: Text(widget.novel.title),
                  subtitle: Text(t(languageName(to))),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  child: Text(
                    t(
                      'Use preferred names and terms in future translations of this novel.',
                    ),
                  ),
                ),
                for (final MapEntry(key: term, value: replacement)
                    in _terms.entries)
                  ListTile(
                    title: Text(term),
                    subtitle: Text(replacement),
                    onTap: _saving ? null : () => _edit(term),
                    trailing: IconButton(
                      icon: const Icon(Symbols.delete_outline_rounded),
                      tooltip: t('Remove term'),
                      onPressed: _saving
                          ? null
                          : () => _save(
                              () => widget.db.removeGlossaryTerm(
                                widget.novel.id,
                                to,
                                term,
                              ),
                            ),
                    ),
                  ),
              ],
            ),
    );
  }
}

class _TermDialog extends StatefulWidget {
  final String? term, replacement;
  final Set<String> otherTerms;

  const _TermDialog({this.term, this.replacement, required this.otherTerms});

  @override
  State<_TermDialog> createState() => _TermDialogState();
}

class _TermDialogState extends State<_TermDialog> {
  final _key = GlobalKey<FormState>();
  late final _term = TextEditingController(text: widget.term);
  late final _replacement = TextEditingController(text: widget.replacement);

  @override
  void dispose() {
    _term.dispose();
    _replacement.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.term == null ? t('Add term') : t('Edit term')),
    scrollable: true,
    content: Form(
      key: _key,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            controller: _term,
            autofocus: true,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(labelText: t('Original term')),
            validator: (value) {
              final term = value?.trim() ?? '';
              if (term.isEmpty) return t('Enter the original term');
              if (widget.otherTerms.contains(term.toLowerCase())) {
                return t('This term already exists');
              }
              return null;
            },
          ),
          TextFormField(
            controller: _replacement,
            decoration: InputDecoration(labelText: t('Preferred translation')),
            validator: (value) => value == null || value.trim().isEmpty
                ? t('Enter the preferred translation')
                : null,
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(t('Cancel')),
      ),
      FilledButton(
        onPressed: () {
          if (_key.currentState!.validate()) {
            Navigator.pop(context, (
              _term.text.trim(),
              _replacement.text.trim(),
            ));
          }
        },
        child: Text(t('Save')),
      ),
    ],
  );
}
