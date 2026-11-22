import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'about_page.dart';
import 'appearance_page.dart';
import 'backup_page.dart';
import 'browser_client.dart';
import 'freewebnovel.dart' show httpClient;
import 'gaps.dart' show detectGapsKey;
import 'history_page.dart';
import 'language_page.dart';
import 'main.dart' show db;
import 'notifications_page.dart';
import 'privacy_page.dart';
import 'session.dart';
import 'shell.dart' show libraryChanged;
import 'storage_page.dart';
import 'settings_page.dart';
import 'settings_pages.dart';
import 'theme.dart';
import 'translation_settings.dart';
import 'translator.dart';

const _nameKey = 'profile_name';
const _translatorLabels = {'device': 'No aparelho', 'ai': 'Por IA'};

/// Aba Perfil (tela 10): perfil local, sem conta, e os grupos de ajustes.
/// Só aparecem as linhas que já funcionam; as demais do design (tema do app,
/// ícone, notificações, fontes, importar arquivos) entram com as telas delas.
class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  String _name = 'Leitor',
      _theme = 'Escuro',
      _translator = 'off',
      _userAgent = '';
  bool _serif = true, _keepOn = true, _detectGaps = false;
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

  String _appIcon = 'Editorial';
  String _defaultUa = ''; // o User-Agent do WebView do aparelho

  Future<void> _loadPrefs() async {
    if (_defaultUa.isEmpty) _defaultUa = await deviceUserAgent();
    final icon = await db.getSetting(appIconKey);
    _appIcon =
        appIcons.where((i) => i.$2 == icon).firstOrNull?.$1 ?? 'Editorial';
    final name = await db.getSetting(_nameKey);
    final theme = await db.getSetting(readerThemeKey);
    final translator = await db.getSetting(translatorKey);
    final serif = await db.getSetting(readerSerifKey) != '0';
    final keepOn = await db.getSetting(keepScreenOnKey) != '0';
    final detect = await db.getSetting(detectGapsKey) == '1';
    final font =
        double.tryParse(await db.getSetting(readerFontKey) ?? '')?.round() ??
        18;
    final ua = await customUserAgent(db);
    final notifications = await db.getSetting(notificationsEnabledKey) != '0';
    if (!mounted) return;
    setState(() {
      _name = name == null || name.isEmpty ? 'Leitor' : name;
      _theme = readerPalettes.any((p) => p.label == theme) ? theme! : 'Escuro';
      _translator = translator ?? 'off';
      _serif = serif;
      _keepOn = keepOn;
      _detectGaps = detect;
      _font = font;
      _userAgent = ua;
      _notifications = notifications;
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

  /// Navegador que o app anuncia ao site (User-Agent do WebView das requisições).
  Future<void> _editUserAgent() async {
    var ua = await _ask(
      'Navegador anunciado',
      // Sem escolha própria, mostra o padrão em uso para ver e editar.
      _userAgent.isEmpty ? _defaultUa : _userAgent,
      label: 'User-Agent',
      helper: 'Vazio = volta ao padrão do aparelho',
      lines: 4,
    );
    if (ua == null) return;
    // Igual ao padrão não é personalizar: continua acompanhando o aparelho.
    if (ua.trim() == _defaultUa) ua = '';
    if (ua == _userAgent) return;
    await setCustomUserAgent(db, ua);
    httpClient = BrowserClient(ua);
    await _loadPrefs();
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
                    textStyle: TextStyle(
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
          _group('APARÊNCIA', [
            SettingRow(
              Symbols.contrast_rounded,
              'Tema do app',
              value:
                  '${appThemes.firstWhere((t) => t.$1 == appThemeId).$2} · $accentName',
              onTap: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute<void>(builder: (_) => AppearancePage()),
                );
                if (mounted) setState(() {});
              },
            ),
            SettingRow(
              Symbols.apps_rounded,
              'Ícone do app',
              value: _appIcon,
              onTap: () async {
                await _open(const AppearancePage());
                await _loadPrefs();
              },
            ),
            SettingRow(
              Symbols.language_rounded,
              'Idioma do app',
              value: 'Português (Brasil)',
              onTap: () => _open(const LanguagePage()),
            ),
          ]),
          _group('LEITURA', [
            SettingRow(
              Symbols.brightness_high_rounded,
              'Manter tela ligada',
              toggle: _keepOn,
              onToggle: (v) => _set(keepScreenOnKey, v ? '1' : '0'),
            ),
          ]),
          _group('NOVELS', [
            SettingRow(
              Symbols.palette_rounded,
              'Tema de leitura',
              value: _theme,
              onTap: () async {
                await _open(const NovelReaderSettingsPage());
                await _loadPrefs();
              },
            ),
            SettingRow(
              Symbols.translate_rounded,
              'Tradução dos capítulos',
              value: _translatorLabels[_translator] ?? 'Desligada',
              onTap: () async {
                await showTranslationSettings(context);
                await _loadPrefs();
              },
            ),
            SettingRow(
              Symbols.text_fields_rounded,
              'Fonte',
              value: '${_serif ? 'Literata' : 'Schibsted Grotesk'} · $_font',
              onTap: () async {
                await _open(const NovelReaderSettingsPage());
                await _loadPrefs();
              },
            ),
          ]),
          _group('CONTEÚDO', [
            SettingRow(
              Symbols.notifications_rounded,
              'Notificações',
              value: _notifications ? 'Ligadas' : 'Desligadas',
              onTap: () => _open(const NotificationsPage()),
            ),
            SettingRow(
              Symbols.report_rounded,
              'Detectar capítulos faltando',
              subtitle: 'Avisa quando a numeração pula',
              toggle: _detectGaps,
              onToggle: (v) => _set(detectGapsKey, v ? '1' : '0'),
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
          ]),
          _group('DADOS', [
            SettingRow(
              Symbols.shield_rounded,
              'Privacidade',
              onTap: () => _open(const PrivacyPage()),
            ),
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
