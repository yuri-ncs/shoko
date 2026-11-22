import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'browser_client.dart';
import 'freewebnovel.dart' show httpClient;
import 'gaps.dart' show detectGapsKey;
import 'main.dart' show db;
import 'session.dart';
import 'shell.dart' show libraryChanged;
import 'theme.dart';
import 'translator.dart';

/// Aba Perfil. Por enquanto reúne as configurações que já existiam; o
/// desenho da tela 10 (perfil local, aparência, notificações) vem depois.
class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  void _say(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _exportBackup() async {
    final bytes = utf8.encode(jsonEncode(await db.exportData()));
    final saved = await FilePicker.saveFile(
        fileName: 'shoko-backup.json', bytes: Uint8List.fromList(bytes), mimeType: 'application/json');
    if (saved != null) _say('Backup salvo');
  }

  Future<void> _importBackup() async {
    final file = await FilePicker.pickFile();
    if (file == null) return;
    try {
      final bytes = await file.xFile.readAsBytes();
      final added = await db.importData(jsonDecode(utf8.decode(bytes)), DateTime.now());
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
    final url = TextEditingController(text: await db.getSetting(aiUrlKey) ?? 'http://192.168.1.10:11434/v1');
    final model = TextEditingController(text: await db.getSetting(aiModelKey) ?? '');
    final key = TextEditingController(text: await readAiKey());
    if (!mounted) return;
    final save = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Tradução (inglês → português)'),
        content: StatefulBuilder(
          builder: (ctx, setState) => SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'off', label: Text('Não')),
                    ButtonSegment(value: 'device', label: Text('Aparelho')),
                    ButtonSegment(value: 'ai', label: Text('IA')),
                  ],
                  selected: {mode},
                  onSelectionChanged: (s) => setState(() => mode = s.first),
                ),
                const SizedBox(height: 8),
                if (mode == 'device')
                  const Text('Tradutor offline do Google. Baixa o modelo de português (cerca de 30 MB) uma vez.'),
                if (mode == 'ai') ...[
                  TextField(
                    controller: url,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(
                        labelText: 'Endereço da API', helperText: 'Ollama: http://IP-do-computador:11434/v1'),
                  ),
                  TextField(controller: model, decoration: const InputDecoration(labelText: 'Modelo')),
                  TextField(
                    controller: key,
                    obscureText: true,
                    decoration: const InputDecoration(
                        labelText: 'Chave da API', helperText: 'Deixe vazio para servidor próprio'),
                  ),
                ],
                if (mode != 'off')
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Traduzir automaticamente'),
                    subtitle: const Text('Ao abrir e ao baixar capítulos'),
                    value: auto,
                    onChanged: (v) => setState(() => auto = v),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Salvar')),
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
          _say('Não deu para preparar o tradutor: ${e is TranslateException ? e.message : e}');
        }
      }
    }
    url.dispose();
    model.dispose();
    key.dispose();
  }

  Future<void> _settings() async {
    final oldUa = await customUserAgent(db);
    var detectGaps = await db.getSetting(detectGapsKey) == '1';
    final text = TextEditingController(text: oldUa);
    if (!mounted) return;
    final save = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Leitura e rede'),
        content: StatefulBuilder(
          builder: (ctx, setState) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Detectar capítulos faltando'),
                subtitle: const Text('Avisa quando a numeração dos títulos pula'),
                value: detectGaps,
                onChanged: (v) => setState(() => detectGaps = v),
              ),
              // Navegador que o app anuncia ao site (User-Agent do WebView das requisições).
              TextField(
                controller: text,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Navegador anunciado (User-Agent)',
                  helperText: 'Vazio = o do navegador do aparelho',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Salvar')),
        ],
      ),
    );
    if (save == true) {
      await db.setSetting(detectGapsKey, detectGaps ? '1' : '0');
      final ua = text.text.trim();
      if (ua != oldUa) {
        await setCustomUserAgent(db, ua);
        httpClient = BrowserClient(ua);
      }
    }
    text.dispose();
  }

  Widget _item(IconData icon, String title, String subtitle, VoidCallback onTap) => ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 22),
        leading: Icon(icon, color: Theme.of(context).colorScheme.onSurfaceVariant),
        title: Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
        subtitle: Text(subtitle,
            style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant)),
        onTap: onTap,
      );

  @override
  Widget build(BuildContext context) => SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 130),
          children: [
            const ScreenTitle('Perfil'),
            const SizedBox(height: 14),
            _item(Symbols.translate_rounded, 'Tradução dos capítulos', 'No aparelho ou por IA',
                _translationSettings),
            _item(Symbols.settings_rounded, 'Leitura e rede', 'Capítulos faltando, navegador anunciado',
                _settings),
            _item(Symbols.backup_rounded, 'Criar backup', 'Biblioteca, progresso e ajustes num arquivo',
                _exportBackup),
            _item(Symbols.settings_backup_restore_rounded, 'Restaurar backup', 'A partir de um arquivo',
                _importBackup),
          ],
        ),
      );
}
