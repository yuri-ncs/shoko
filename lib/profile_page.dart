import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'main.dart' show db;
import 'settings_page.dart';
import 'theme.dart';

const _nameKey = 'profile_name';

/// Aba Perfil (tela 10): quem você é no topo e, logo abaixo, todas as
/// configurações. É a mesma tela 42, sem botão intermediário: o design
/// separava as duas com um cartão "Todas as configurações" e uma fileira de
/// atalhos que repetiam o que a tela seguinte já mostrava.
class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  String _name = 'Leitor';

  @override
  void initState() {
    super.initState();
    _loadPrefs();
  }

  Future<void> _loadPrefs() async {
    final name = await db.getSetting(_nameKey);
    if (!mounted) return;
    setState(() => _name = name == null || name.isEmpty ? 'Leitor' : name);
  }

  Future<void> _set(String key, String value) async {
    await db.setSetting(key, value);
    await _loadPrefs();
  }

  /// Diálogo de um campo só; devolve o texto ou null se cancelado.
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
            child: Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Salvar'),
          ),
        ],
      ),
    );
    final value = text.text.trim();
    text.dispose();
    return ok == true ? value : null;
  }

  Future<void> _editName() async {
    final name = await _ask(
      'Seu nome',
      _name == 'Leitor' ? '' : _name,
      label: 'Nome',
    );
    if (name != null) await _set(_nameKey, name);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // O Perfil é a própria tela de configurações, com quem você é no topo:
    // sem botão intermediário nem atalhos repetindo o que está logo abaixo.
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
                  _name.characters.first.toUpperCase(),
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
                    _name,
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
                          'Perfil local · só neste aparelho',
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
              child: Text('Editar'),
            ),
          ],
        ),
      ),
    );
  }
}
