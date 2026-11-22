import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'checker.dart' show notificationsEnabled, requestNotificationPermission;
import 'main.dart' show db;

const _askedKey = 'notif_asked';

/// Tela 29: explica antes do diálogo do sistema. Aparece uma vez, depois de
/// adicionar a primeira obra, e só se a permissão ainda não existe.
Future<void> maybeAskNotifications(BuildContext context) async {
  if (await db.getSetting(_askedKey) == '1' || await notificationsEnabled()) return;
  await db.setSetting(_askedKey, '1');
  if (!context.mounted) return;
  final scheme = Theme.of(context).colorScheme;
  final accept = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 10, 24, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                  width: 36,
                  height: 4,
                  decoration:
                      BoxDecoration(color: const Color(0x40F2EDE4), borderRadius: BorderRadius.circular(2))),
            ),
            const SizedBox(height: 22),
            Align(
              alignment: Alignment.centerLeft,
              child: Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(color: scheme.primary.withValues(alpha: .14), shape: BoxShape.circle),
                child: Icon(Symbols.notifications_active_rounded, fill: 1, size: 30, color: scheme.primary),
              ),
            ),
            const SizedBox(height: 14),
            Text('Avisar quando sair capítulo novo?', style: GoogleFonts.instrumentSerif(fontSize: 31, height: 1.05)),
            const SizedBox(height: 18),
            for (final line in const [
              'Uma checagem por dia, em segundo plano',
              'Um aviso por obra com capítulos novos',
              'Dá pra mudar quando quiser nos ajustes do aparelho',
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  children: [
                    Icon(Symbols.check_rounded, size: 20, color: scheme.primary),
                    const SizedBox(width: 10),
                    Expanded(
                        child: Text(line, style: const TextStyle(fontSize: 14.5, color: Color(0xFFE6DFD3)))),
                  ],
                ),
              ),
            const SizedBox(height: 10),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Ativar notificações')),
            TextButton(
              style: TextButton.styleFrom(
                  minimumSize: const Size(0, 44), foregroundColor: const Color(0xFFCFC8BC)),
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Agora não'),
            ),
          ],
        ),
      ),
    ),
  );
  if (accept != true) return;
  final granted = await requestNotificationPermission();
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(granted
          ? 'Notificações ativadas'
          : 'Sem permissão. Dá para ativar nos ajustes do aparelho.')));
}
