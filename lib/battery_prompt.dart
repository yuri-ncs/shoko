import 'package:device_info_plus/device_info_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';

import 'db.dart';

/// Fabricantes cujo Android costuma encerrar tarefas em segundo plano.
const aggressiveOems = {
  'samsung',
  'xiaomi',
  'redmi',
  'poco',
  'huawei',
  'honor',
  'oppo',
  'realme',
  'vivo',
  'oneplus',
};

bool isAggressiveOem(String manufacturer) =>
    aggressiveOems.contains(manufacturer.trim().toLowerCase());

/// Aviso para a biblioteca quando a checagem não tem sucesso há mais de 2 dias.
String? staleLabel(DateTime? checkedAt, DateTime now) {
  if (checkedAt == null) return null;
  final days = now.difference(checkedAt).inDays;
  return days > 2 ? 'checado há $days dias' : null;
}

const _offKey = 'battery_prompt_off';

Future<void> maybeShowBatteryPrompt(BuildContext context, Db db) async {
  if (await db.getSetting(_offKey) == '1') return;
  final String maker;
  try {
    maker = (await DeviceInfoPlugin().androidInfo).manufacturer;
  } on Object {
    return; // sem saber o fabricante, não há o que avisar
  }
  if (!isAggressiveOem(maker)) return;
  if (await Permission.ignoreBatteryOptimizations.isGranted) return;
  if (!context.mounted) return;

  var dontShow = false;
  final allow = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: Text('Aviso de capítulos pode não chegar'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Aparelhos ${maker[0].toUpperCase()}${maker.substring(1)} costumam encerrar tarefas em '
              'segundo plano. Para o Shoko avisar de capítulos novos todo dia, libere-o da '
              'otimização de bateria.',
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text('Não mostrar de novo'),
              value: dontShow,
              onChanged: (v) => setState(() => dontShow = v ?? false),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Agora não'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Liberar'),
          ),
        ],
      ),
    ),
  );
  if (dontShow) await db.setSetting(_offKey, '1');
  if (allow == true) await Permission.ignoreBatteryOptimizations.request();
}
