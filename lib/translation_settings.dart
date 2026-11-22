import 'package:material_ui/material_ui.dart';

import 'main.dart' show db;
import 'translator.dart';

/// Diálogo do tradutor: motor (aparelho ou IA), endereço, modelo e chave.
Future<void> showTranslationSettings(BuildContext context) async {
  void say(String text) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  var mode = await db.getSetting(translatorKey) ?? 'off';
  var auto = await db.getSetting(autoTranslateKey) == '1';
  final url = TextEditingController(
    text: await db.getSetting(aiUrlKey) ?? 'http://192.168.1.10:11434/v1',
  );
  final model = TextEditingController(
    text: await db.getSetting(aiModelKey) ?? '',
  );
  final key = TextEditingController(text: await readAiKey());
  if (!context.mounted) return;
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
      say('Preparando o tradutor do aparelho…');
      try {
        await ensureDeviceModel();
        say('Tradutor do aparelho pronto');
      } on Exception catch (e) {
        say(
          'Não deu para preparar o tradutor: ${e is TranslateException ? e.message : e}',
        );
      }
    }
  }
  url.dispose();
  model.dispose();
  key.dispose();
}
