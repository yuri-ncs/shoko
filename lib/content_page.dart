import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import 'main.dart' show db;
import 'settings_widgets.dart';
import 'sources.dart';
import 'theme.dart';

const _langNames = {
  'pt': 'Português',
  'en': 'Inglês',
  'es': 'Espanhol',
  'ru': 'Russo',
  'ja': 'Japonês',
  'zh': 'Chinês',
  'ko': 'Coreano',
  'fr': 'Francês',
  'id': 'Indonésio',
};

/// Tela 48, na parte que vale para novels vindas de fontes: os idiomas das
/// obras. "+18", "gêneros ocultos" e "recomendações" do design dependem de
/// dados que as fontes não informam (classificação, gêneros, catálogo).
class ContentPage extends StatefulWidget {
  const ContentPage({super.key});

  @override
  State<ContentPage> createState() => _ContentState();
}

class _ContentState extends State<ContentPage> {
  /// Idiomas das fontes instaladas e os que estão ligados (null = todos).
  List<String> _langs = [];
  Set<String>? _on;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final langs = {for (final s in await db.sources()) langOf(s.lang)}.toList()
      ..sort();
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
    if (on.isEmpty) return; // pelo menos um idioma, senão a busca fica vazia
    // Todos ligados = sem filtro: idioma de fonte nova já entra sozinho.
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
          const PageHeader('Conteúdo e filtros', size: 32),
          const GroupTitle('IDIOMAS DAS OBRAS'),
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
                          // Sem alinhamento: com ele a pílula ocuparia a linha toda.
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
                            _langNames[lang] ?? lang.toUpperCase(),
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
          const SettingNote(
            'Busca e Explorar só mostram obras nesses idiomas. As obras que já estão na biblioteca continuam abrindo e atualizando.',
          ),
          const SettingNote(
            'Os idiomas vêm das fontes instaladas. Conteúdo +18, gêneros ocultos e recomendações ficam para quando as fontes informarem classificação e gêneros.',
          ),
        ],
      ),
    ),
  );
}
