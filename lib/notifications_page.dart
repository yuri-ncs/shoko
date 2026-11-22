import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'checker.dart' show notificationsEnabled, requestNotificationPermission;
import 'db.dart';
import 'library_page.dart' show coverImage;
import 'main.dart' show db;
import 'theme.dart';

/// Tela 12: ligar ou desligar os avisos e escolher de quais obras.
/// Lembretes, resumo diário e horário silencioso do design ainda não existem:
/// hoje há um aviso por obra a cada checagem diária.
class NotificationsPage extends StatefulWidget {
  const NotificationsPage({super.key});

  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage> {
  bool _enabled = true;
  List<NovelRow> _novels = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final enabled =
        await db.getSetting(notificationsEnabledKey) != '0' &&
        await notificationsEnabled();
    final novels = await db.novels();
    if (mounted) {
      setState(() {
        _enabled = enabled;
        _novels = novels;
      });
    }
  }

  Future<void> _toggleAll(bool on) async {
    if (on && !await requestNotificationPermission()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Sem permissão. Ative as notificações do Shoko nos ajustes do aparelho.',
            ),
          ),
        );
      }
      return;
    }
    await db.setSetting(notificationsEnabledKey, on ? '1' : '0');
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 40),
          children: [
            const PageHeader('Notificações', size: 34),
            Container(
              margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
              decoration: BoxDecoration(
                color: scheme.surfaceContainer,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(
                children: [
                  Icon(
                    Symbols.notifications_active_rounded,
                    fill: 1,
                    color: accentText,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Permitir notificações',
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Um aviso por obra quando saem capítulos novos',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: palette.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  ShokoSwitch(value: _enabled, onChanged: _toggleAll),
                ],
              ),
            ),
            AnimatedOpacity(
              opacity: _enabled ? 1 : .4,
              duration: const Duration(milliseconds: 200),
              child: IgnorePointer(
                ignoring: !_enabled,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const GroupTitle('POR OBRA', trailing: 'toque no sino'),
                    if (_novels.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 22),
                        child: Text(
                          'As obras da sua biblioteca aparecem aqui.',
                          style: TextStyle(
                            fontSize: 13.5,
                            color: palette.muted,
                          ),
                        ),
                      )
                    else
                      GroupCard(
                        children: [
                          for (final n in _novels)
                            Container(
                              padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                              decoration: BoxDecoration(
                                border: Border(
                                  bottom: BorderSide(color: palette.ink(.05)),
                                ),
                              ),
                              child: Row(
                                children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(4),
                                    child: SizedBox(
                                      width: 34,
                                      height: 48,
                                      child: coverImage(n.coverUrl, n.cover),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          n.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 14.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          n.notify
                                              ? 'Todos os capítulos'
                                              : 'Silenciada',
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            color: palette.muted,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    icon: Icon(
                                      n.notify
                                          ? Symbols.notifications_active_rounded
                                          : Symbols.notifications_off_rounded,
                                      fill: 1,
                                      color: n.notify ? accentText : shokoFaint,
                                    ),
                                    tooltip: n.notify
                                        ? 'Silenciar ${n.title}'
                                        : 'Avisar de ${n.title}',
                                    onPressed: () async {
                                      await db.setNotify(n.id, !n.notify);
                                      await _load();
                                    },
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
