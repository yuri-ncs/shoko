import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'checker.dart';
import 'db.dart';
import 'l10n.dart';
import 'library_page.dart' show coverImage;
import 'main.dart' show db;
import 'settings_widgets.dart';
import 'theme.dart';

/// Screen 12: turn notifications on or off and choose for which novels.
/// Reminders, daily digest and quiet hours from the design don't exist yet:
/// today there is one notification per novel on each daily check.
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

  bool _news = true, _downloads = false, _quiet = false;
  String _delivery = 'now';
  static const _deliveries = ['now', 'daily', 'weekly'];

  Future<void> _set(String key, String value) async {
    await db.setSetting(key, value);
    await _load();
  }

  Future<void> _load() async {
    final enabled =
        await db.getSetting(notificationsEnabledKey) != '0' &&
        await notificationsEnabled();
    final novels = await db.novels();
    final news = await db.getSetting(notifyNewKey) != '0';
    final downloads = await db.getSetting(notifyDownloadsKey) == '1';
    final delivery = await db.getSetting(notifyDeliveryKey) ?? 'now';
    final quiet = await db.getSetting(notifyQuietKey) == '1';
    if (mounted) {
      setState(() {
        _news = news;
        _downloads = downloads;
        _delivery = delivery;
        _quiet = quiet;
        _enabled = enabled;
        _novels = novels;
      });
    }
  }

  Future<void> _toggleAll(bool on) async {
    if (on && !await requestNotificationPermission()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              t(
                'No permission. Turn on Shoko notifications in the device settings.',
              ),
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
            PageHeader(t('Notifications'), size: 34),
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
                        Text(
                          t('Allow notifications'),
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          t('You choose what, when and for which novels'),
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
                    GroupTitle(t('WHAT TO NOTIFY')),
                    GroupCard(
                      children: [
                        SettingRow(
                          Symbols.new_releases_rounded,
                          t('New chapters'),
                          subtitle: t('From novels with the bell on'),
                          toggle: _news,
                          onToggle: (v) => _set(notifyNewKey, v ? '1' : '0'),
                        ),
                        SettingRow(
                          Symbols.download_done_rounded,
                          t('Finished downloads'),
                          subtitle: t(
                            'When the new chapters are ready offline',
                          ),
                          toggle: _downloads,
                          onToggle: (v) =>
                              _set(notifyDownloadsKey, v ? '1' : '0'),
                        ),
                      ],
                    ),
                    GroupTitle(t('DELIVERY')),
                    GroupCard(
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(8),
                          child: SegBar(
                            [t('Right away'), t('7 PM digest'), t('Weekly')],
                            _deliveries.indexOf(_delivery).clamp(0, 2),
                            (i) => _set(notifyDeliveryKey, _deliveries[i]),
                            height: 38,
                            fontSize: 13.5,
                          ),
                        ),
                        SettingRow(
                          Symbols.bedtime_rounded,
                          t('Quiet hours'),
                          subtitle: t('22:00 – 08:00 · no sound or vibration'),
                          toggle: _quiet,
                          onToggle: (v) => _set(notifyQuietKey, v ? '1' : '0'),
                        ),
                      ],
                    ),
                    GroupTitle(t('PER NOVEL'), trailing: t('tap the bell')),
                    if (_novels.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 22),
                        child: Text(
                          t('The novels in your library show up here.'),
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
                                      child: coverImage(
                                        n.coverUrl,
                                        n.cover,
                                        n.source,
                                      ),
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
                                          [
                                            t('Muted'),
                                            t('Default'),
                                            t('Priority · sound and highlight'),
                                          ][n.notifyLevel.clamp(0, 2)],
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
                                      const [
                                        Symbols.notifications_off_rounded,
                                        Symbols.notifications_rounded,
                                        Symbols.notifications_active_rounded,
                                      ][n.notifyLevel.clamp(0, 2)],
                                      fill: 1,
                                      color: [
                                        shokoFaint,
                                        shokoSoft,
                                        accentText,
                                      ][n.notifyLevel.clamp(0, 2)],
                                    ),
                                    // Default → Priority → Muted → Default.
                                    tooltip: [
                                      t(
                                        'Bell for {title}: muted. Tap to change',
                                        {'title': n.title},
                                      ),
                                      t(
                                        'Bell for {title}: default. Tap to change',
                                        {'title': n.title},
                                      ),
                                      t(
                                        'Bell for {title}: priority. Tap to change',
                                        {'title': n.title},
                                      ),
                                    ][n.notifyLevel.clamp(0, 2)],
                                    onPressed: () async {
                                      await db.setNotifyLevel(
                                        n.id,
                                        const [1, 2, 0][n.notifyLevel.clamp(
                                          0,
                                          2,
                                        )],
                                      );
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
