import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'appearance_page.dart';
import 'browser_client.dart';
import 'freewebnovel.dart' show httpClient;
import 'gaps.dart' show detectGapsKey;
import 'main.dart' show db;
import 'session.dart';
import 'shell.dart' show libraryChanged;
import 'theme.dart';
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

  Future<void> _loadPrefs() async {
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
    });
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
    final ua = await _ask(
      'Navegador anunciado',
      _userAgent,
      label: 'User-Agent',
      helper: 'Vazio = o do navegador do aparelho',
      lines: 3,
    );
    if (ua == null || ua == _userAgent) return;
    await setCustomUserAgent(db, ua);
    httpClient = BrowserClient(ua);
    await _loadPrefs();
  }

  Future<void> _backupSheet() => showModalBottomSheet<void>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: Icon(Symbols.backup_rounded),
            title: Text('Criar backup'),
            subtitle: Text('Biblioteca, progresso e ajustes num arquivo'),
            onTap: () {
              Navigator.pop(ctx);
              _exportBackup();
            },
          ),
          ListTile(
            leading: Icon(Symbols.settings_backup_restore_rounded),
            title: Text('Restaurar backup'),
            subtitle: Text('A partir de um arquivo'),
            onTap: () {
              Navigator.pop(ctx);
              _importBackup();
            },
          ),
        ],
      ),
    ),
  );

  void _say(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _exportBackup() async {
    final bytes = utf8.encode(jsonEncode(await db.exportData()));
    final saved = await FilePicker.saveFile(
      fileName: 'shoko-backup.json',
      bytes: Uint8List.fromList(bytes),
      mimeType: 'application/json',
    );
    if (saved != null) _say('Backup salvo');
  }

  Future<void> _importBackup() async {
    final file = await FilePicker.pickFile();
    if (file == null) return;
    try {
      final bytes = await file.xFile.readAsBytes();
      final added = await db.importData(
        jsonDecode(utf8.decode(bytes)),
        DateTime.now(),
      );
      libraryChanged.value++;
      _say('Backup restaurado: $added novel(s) adicionada(s)');
    } on FormatException {
      _say('Esse arquivo não é um backup do Shoko');
    } on FileSystemException {
      _say('Não deu para ler o arquivo');
    }
  }

  Future<void> _translationSettings() async {
    var mode = await db.getSetting(translatorKey) ?? 'off';
    var auto = await db.getSetting(autoTranslateKey) == '1';
    final url = TextEditingController(
      text: await db.getSetting(aiUrlKey) ?? 'http://192.168.1.10:11434/v1',
    );
    final model = TextEditingController(
      text: await db.getSetting(aiModelKey) ?? '',
    );
    final key = TextEditingController(text: await readAiKey());
    if (!mounted) return;
    final save = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Tradução (inglês → português)'),
        content: StatefulBuilder(
          builder: (ctx, setState) => SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SegmentedButton<String>(
                  segments: [
                    ButtonSegment(value: 'off', label: Text('Não')),
                    ButtonSegment(value: 'device', label: Text('Aparelho')),
                    ButtonSegment(value: 'ai', label: Text('IA')),
                  ],
                  selected: {mode},
                  onSelectionChanged: (s) => setState(() => mode = s.first),
                ),
                SizedBox(height: 8),
                if (mode == 'device')
                  Text(
                    'Tradutor offline do Google. Baixa o modelo de português (cerca de 30 MB) uma vez.',
                  ),
                if (mode == 'ai') ...[
                  TextField(
                    controller: url,
                    keyboardType: TextInputType.url,
                    decoration: InputDecoration(
                      labelText: 'Endereço da API',
                      helperText: 'Ollama: http://IP-do-computador:11434/v1',
                    ),
                  ),
                  TextField(
                    controller: model,
                    decoration: InputDecoration(labelText: 'Modelo'),
                  ),
                  TextField(
                    controller: key,
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: 'Chave da API',
                      helperText: 'Deixe vazio para servidor próprio',
                    ),
                  ),
                ],
                if (mode != 'off')
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('Traduzir automaticamente'),
                    subtitle: Text('Ao abrir e ao baixar capítulos'),
                    value: auto,
                    onChanged: (v) => setState(() => auto = v),
                  ),
              ],
            ),
          ),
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
    if (save == true) {
      await db.setSetting(translatorKey, mode);
      await db.setSetting(autoTranslateKey, auto ? '1' : '0');
      await db.setSetting(aiUrlKey, url.text.trim());
      await db.setSetting(aiModelKey, model.text.trim());
      await writeAiKey(key.text.trim());
      if (mode == 'device') {
        _say('Preparando o tradutor do aparelho…');
        try {
          await ensureDeviceModel();
          _say('Tradutor do aparelho pronto');
        } on Exception catch (e) {
          _say(
            'Não deu para preparar o tradutor: ${e is TranslateException ? e.message : e}',
          );
        }
      }
    }
    url.dispose();
    model.dispose();
    key.dispose();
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
              onTap: () {
                final labels = readerPalettes.map((p) => p.label).toList();
                _set(
                  readerThemeKey,
                  labels[(labels.indexOf(_theme) + 1) % labels.length],
                );
              },
            ),
            SettingRow(
              Symbols.translate_rounded,
              'Tradução dos capítulos',
              value: _translatorLabels[_translator] ?? 'Desligada',
              onTap: () async {
                await _translationSettings();
                await _loadPrefs();
              },
            ),
            SettingRow(
              Symbols.text_fields_rounded,
              'Fonte',
              value: '${_serif ? 'Literata' : 'Schibsted Grotesk'} · $_font',
              onTap: () => _set(readerSerifKey, _serif ? '0' : '1'),
            ),
          ]),
          _group('CONTEÚDO', [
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
              value: _userAgent.isEmpty ? 'Padrão' : 'Personalizado',
              onTap: _editUserAgent,
            ),
          ]),
          _group('DADOS', [
            SettingRow(
              Symbols.backup_rounded,
              'Backup e restauração',
              onTap: _backupSheet,
            ),
          ]),
        ],
      ),
    );
  }
}
