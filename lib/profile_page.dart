import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'about_page.dart';
import 'appearance_page.dart';
import 'backup_page.dart';
import 'history_page.dart';
import 'main.dart' show db;
import 'notifications_page.dart';
import 'shell.dart' show libraryChanged;
import 'sources_page.dart';
import 'storage_page.dart';
import 'settings_page.dart';
import 'settings_pages.dart';
import 'theme.dart';
import 'translation_settings.dart';
import 'translator.dart';

const _nameKey = 'profile_name';
const _translatorLabels = {'device': 'No aparelho', 'ai': 'Por IA'};

/// Aba Perfil (tela 10): perfil local, sem conta, a porta para "Todas as
/// configurações" (tela 42) e poucos atalhos — um por tela, nunca dois para
/// o mesmo lugar. Todo ajuste mora numa tela de Configurações; aqui não há
/// chave nem ajuste que só exista no Perfil.
class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  String _name = 'Leitor', _theme = 'Escuro', _translator = 'off';
  bool _serif = true;
  bool _notifications = true;
  int _font = 18;

  @override
  void initState() {
    super.initState();
    _loadPrefs();
    // O leitor muda tema e fonte; recarrega quando a biblioteca é revisitada.
    libraryChanged.addListener(_loadPrefs);
  }

  @override
  void dispose() {
    libraryChanged.removeListener(_loadPrefs);
    super.dispose();
  }

  int _sources = 0; // fontes adicionadas pelo dono

  Future<void> _loadPrefs() async {
    final sources = (await db.sources()).where((s) => !s.builtin).length;
    final name = await db.getSetting(_nameKey);
    final theme = await db.getSetting(readerThemeKey);
    final translator = await db.getSetting(translatorKey);
    final serif = await db.getSetting(readerSerifKey) != '0';
    final font =
        double.tryParse(await db.getSetting(readerFontKey) ?? '')?.round() ??
        18;
    final notifications = await db.getSetting(notificationsEnabledKey) != '0';
    if (!mounted) return;
    setState(() {
      _name = name == null || name.isEmpty ? 'Leitor' : name;
      _theme = readerPalettes.any((p) => p.label == theme) ? theme! : 'Escuro';
      _translator = translator ?? 'off';
      _serif = serif;
      _font = font;
      _notifications = notifications;
      _sources = sources;
    });
  }

  Future<void> _open(Widget page) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => page),
    );
    await _loadPrefs();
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

  Widget _group(String title, List<Widget> rows) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: EdgeInsets.fromLTRB(22, 24, 22, 8),
        child: Kicker(title),
      ),
      GroupCard(children: rows),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      bottom: false,
      child: ListView(
        padding: EdgeInsets.only(bottom: 130),
        children: [
          Padding(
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
                      style: GoogleFonts.instrumentSerif(
                        fontSize: 32,
                        height: 1,
                      ),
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
                        style: GoogleFonts.instrumentSerif(
                          fontSize: 30,
                          height: 1,
                        ),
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
                    textStyle: uiText(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onPressed: _editName,
                  child: Text('Editar'),
                ),
              ],
            ),
          ),
          // Atalho para o índice completo (tela 42).
          Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: Material(
              color: scheme.surfaceContainer,
              borderRadius: BorderRadius.circular(16),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () async {
                  await _open(const SettingsPage());
                  await _loadPrefs();
                },
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  child: Row(
                    children: [
                      Icon(Symbols.settings_rounded, color: accentText),
                      SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Todas as configurações',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Icon(
                        Symbols.chevron_right_rounded,
                        size: 20,
                        color: shokoFaint,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          // Um atalho por tela, sem repetir destino: o que não está aqui
          // está em "Todas as configurações".
          _group('ATALHOS', [
            SettingRow(
              Symbols.palette_rounded,
              'Aparência',
              value:
                  '${appThemes.firstWhere((t) => t.$1 == appThemeId).$2} · $accentName',
              onTap: () async {
                await _open(const AppearancePage());
                if (mounted) setState(() {});
              },
            ),
            SettingRow(
              Symbols.menu_book_rounded,
              'Leitor de novel',
              value: '$_theme · ${_serif ? 'Serifada' : 'Sem serifa'} $_font',
              onTap: () => _open(const NovelReaderSettingsPage()),
            ),
            SettingRow(
              Symbols.translate_rounded,
              'Tradução',
              value: _translatorLabels[_translator] ?? 'Desligada',
              onTap: () async {
                await showTranslationSettings(context);
                await _loadPrefs();
              },
            ),
            SettingRow(
              Symbols.notifications_rounded,
              'Notificações',
              value: _notifications ? 'Ligadas' : 'Desligadas',
              onTap: () => _open(const NotificationsPage()),
            ),
            SettingRow(
              Symbols.extension_rounded,
              'Fontes',
              value: _sources == 0
                  ? 'Só a do app'
                  : '$_sources ${_sources == 1 ? 'adicionada' : 'adicionadas'}',
              onTap: () => _open(const SourcesPage()),
            ),
          ]),
          _group('SEUS DADOS', [
            SettingRow(
              Symbols.history_rounded,
              'Histórico',
              onTap: () => _open(const HistoryPage()),
            ),
            SettingRow(
              Symbols.backup_rounded,
              'Backup e restauração',
              onTap: () => _open(const BackupPage()),
            ),
            SettingRow(
              Symbols.sd_storage_rounded,
              'Armazenamento',
              onTap: () => _open(const StoragePage()),
            ),
            SettingRow(
              Symbols.info_rounded,
              'Sobre o Shoko',
              onTap: () => _open(const AboutPage()),
            ),
          ]),
        ],
      ),
    );
  }
}
