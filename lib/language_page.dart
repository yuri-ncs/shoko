import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'l10n.dart';
import 'main.dart' show db;
import 'theme.dart';

/// Languages on screen 39: id, name, note and whether it exists yet. Language
/// names stay in their own language; the rest goes through [t].
const _languages = [
  ('system', 'Follow the device', '', true),
  ('en', 'English', '', true),
  ('pt', 'Português (Brasil)', '', true),
  ('es', 'Español', 'Coming soon', false),
  ('ja', '日本語', 'Coming soon', false),
];

/// Screen 39: language of the app's menus and text, separate from the novels'.
class LanguagePage extends StatefulWidget {
  const LanguagePage({super.key});

  @override
  State<LanguagePage> createState() => _LanguagePageState();
}

class _LanguagePageState extends State<LanguagePage> {
  String _lang = 'system';

  @override
  void initState() {
    super.initState();
    db.getSetting(appLanguageKey).then((v) {
      if (mounted && v != null) setState(() => _lang = v);
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.only(bottom: 40),
        children: [
          PageHeader(t('App language')),
          const SizedBox(height: 14),
          GroupCard(
            children: [
              for (final (id, label, note, available) in _languages)
                Semantics(
                  inMutuallyExclusiveGroup: true,
                  checked: id == _lang,
                  enabled: available,
                  child: InkWell(
                    onTap: available
                        ? () async {
                            await db.setSetting(appLanguageKey, id);
                            applyLanguage(id);
                            appearance.value++; // MaterialApp locale
                            rebuildAllWidgets();
                            setState(() => _lang = id);
                          }
                        : null,
                    child: Opacity(
                      opacity: available ? 1 : .45,
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 56),
                        padding: const EdgeInsets.fromLTRB(16, 8, 14, 8),
                        decoration: BoxDecoration(
                          border: Border(
                            bottom: BorderSide(color: palette.ink(.05)),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              id == _lang
                                  ? Symbols.radio_button_checked_rounded
                                  : Symbols.radio_button_unchecked_rounded,
                              fill: id == _lang ? 1 : 0,
                              color: id == _lang ? accentText : shokoFaint,
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    id == 'system' ? t(label) : label,
                                    style: const TextStyle(fontSize: 15),
                                  ),
                                  if (note.isNotEmpty)
                                    Text(
                                      t(note),
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        color: palette.muted,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 16, 22, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Symbols.info_rounded, size: 18, color: palette.muted),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    t(
                      'This changes the app menus and texts. Novel translation lives in the reader itself.',
                    ),
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.5,
                      color: palette.muted,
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
