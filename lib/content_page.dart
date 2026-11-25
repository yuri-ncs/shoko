import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import 'l10n.dart';
import 'main.dart' show db;
import 'settings_widgets.dart';
import 'sources.dart';
import 'theme.dart';

const _langNames = {
  'pt': 'Portuguese',
  'en': 'English',
  'es': 'Spanish',
  'ru': 'Russian',
  'ja': 'Japanese',
  'zh': 'Chinese',
  'ko': 'Korean',
  'fr': 'French',
  'id': 'Indonesian',
};

/// Screen 48, the part that applies to novels coming from sources: the novels'
/// languages. "18+", "hidden genres" and "recommendations" from the design
/// depend on data the sources don't provide (rating, genres, catalog).
class ContentPage extends StatefulWidget {
  const ContentPage({super.key});

  @override
  State<ContentPage> createState() => _ContentState();
}

class _ContentState extends State<ContentPage> {
  /// Languages of the installed sources and the ones turned on (null = all).
  List<String> _langs = [];
  Set<String>? _on;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final langs = {
      for (final s in await db.sources())
        for (final l in s.langs) langOf(l),
    }.toList()..sort();
    final on = await contentLangs(db);
    if (mounted) {
      setState(() {
        _langs = langs;
        _on = on;
      });
    }
  }

  Future<void> _toggle(String lang) async {
    final on = {...(_on ?? _langs)};
    if (!on.remove(lang)) on.add(lang);
    if (on.isEmpty) return; // at least one language, or search comes up empty
    // All on = no filter: a new source's language is included automatically.
    final all = on.length == _langs.length;
    if (all) {
      await db.deleteSetting(contentLangsKey);
    } else {
      await db.setSetting(contentLangsKey, jsonEncode(on.toList()));
    }
    await loadSources(db);
    if (mounted) setState(() => _on = all ? null : on);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.only(bottom: 44),
        children: [
          PageHeader(t('Content and filters'), size: 32),
          GroupTitle(t('NOVEL LANGUAGES')),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final lang in _langs)
                  () {
                    final on = _on?.contains(lang) ?? true;
                    return Press(
                      child: GestureDetector(
                        onTap: () => _toggle(lang),
                        child: Container(
                          // No alignment: with it the pill would fill the whole row.
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 9,
                          ),
                          decoration: BoxDecoration(
                            color: on ? accent.withValues(alpha: .14) : null,
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                              color: on ? accent : palette.ink(.18),
                            ),
                          ),
                          child: Text(
                            switch (_langNames[lang]) {
                              final name? => t(name),
                              _ => lang.toUpperCase(),
                            },
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: on ? accentText : shokoSoft,
                            ),
                          ),
                        ),
                      ),
                    );
                  }(),
              ],
            ),
          ),
          SettingNote(
            t(
              'Search and Explore only show novels in these languages. Novels already in the library keep opening and updating.',
            ),
          ),
          SettingNote(
            t(
              'The languages come from the installed sources. 18+ content, hidden genres and recommendations will wait until the sources provide ratings and genres.',
            ),
          ),
        ],
      ),
    ),
  );
}
