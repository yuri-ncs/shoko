import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'l10n.dart';
import 'main.dart' show db;
import 'settings_page.dart';
import 'theme.dart';

const _nameKey = 'profile_name';

/// Profile tab (screen 10): who you are at the top and, right below, all the
/// settings. It's the same screen 42, with no button in between: the design
/// split the two with an "All settings" card and a row of shortcuts
/// that repeated what the next screen already showed.
class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  String _name = ''; // empty = not set, shown as "Reader"
  String get _shown => _name.isEmpty ? t('Reader') : _name;

  @override
  void initState() {
    super.initState();
    _loadPrefs();
  }

  Future<void> _loadPrefs() async {
    final name = await db.getSetting(_nameKey);
    if (!mounted) return;
    setState(() => _name = name ?? '');
  }

  Future<void> _set(String key, String value) async {
    await db.setSetting(key, value);
    await _loadPrefs();
  }

  /// Single-field dialog; returns the text, or null if cancelled.
  Future<String?> _ask(
    String title,
    String initial, {
    String? label,
    String? helper,
    int lines = 1,
  }) async {
    final text = TextEditingController(text: initial);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: text,
          autofocus: true,
          maxLines: lines,
          decoration: InputDecoration(labelText: label, helperText: helper),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(t('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(t('Save')),
          ),
        ],
      ),
    );
    final value = text.text.trim();
    text.dispose();
    return ok == true ? value : null;
  }

  Future<void> _editName() async {
    final name = await _ask(t('Your name'), _name, label: t('Name'));
    if (name != null) await _set(_nameKey, name);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // Profile is the settings screen itself, with who you are at the top:
    // no button in between and no shortcuts repeating what's right below.
    return SettingsPage(
      header: Padding(
        padding: EdgeInsets.fromLTRB(22, 14, 22, 4),
        child: Row(
          children: [
            Container(
              width: 68,
              height: 68,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: scheme.secondaryContainer,
                shape: BoxShape.circle,
              ),
              child: ExcludeSemantics(
                child: Text(
                  _shown.characters.first.toUpperCase(),
                  style: GoogleFonts.instrumentSerif(fontSize: 32, height: 1),
                ),
              ),
            ),
            SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _shown,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.instrumentSerif(fontSize: 30, height: 1),
                  ),
                  SizedBox(height: 4),
                  Row(
                    children: [
                      Icon(
                        Symbols.smartphone_rounded,
                        size: 16,
                        color: scheme.onSurfaceVariant,
                      ),
                      SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          t('Local profile · only on this device'),
                          style: TextStyle(
                            fontSize: 12.5,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                minimumSize: Size(0, 38),
                padding: EdgeInsets.symmetric(horizontal: 14),
                foregroundColor: scheme.onSurface,
                side: BorderSide(color: palette.ink(.22)),
                textStyle: uiText(fontSize: 13.5, fontWeight: FontWeight.w600),
              ),
              onPressed: _editName,
              child: Text(t('Edit')),
            ),
          ],
        ),
      ),
    );
  }
}
