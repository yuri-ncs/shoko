import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'checker.dart' show notificationsEnabled, requestNotificationPermission;
import 'l10n.dart';
import 'main.dart' show db;
import 'theme.dart';

const _askedKey = 'notif_asked';

/// Screen 29: explains before the system dialog. Shows once, after the first
/// novel is added, and only if the permission hasn't been granted yet.
Future<void> maybeAskNotifications(BuildContext context) async {
  if (await db.getSetting(_askedKey) == '1' || await notificationsEnabled()) {
    return;
  }
  await db.setSetting(_askedKey, '1');
  if (!context.mounted) return;
  final scheme = Theme.of(context).colorScheme;
  final accept = await showModalBottomSheet<bool>(
    context: context,
    sheetAnimationStyle: shokoSheetMotion,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(24, 10, 24, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: palette.ink(.25),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            SizedBox(height: 22),
            Align(
              alignment: Alignment.centerLeft,
              child: Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: .14),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Symbols.notifications_active_rounded,
                  fill: 1,
                  size: 30,
                  color: accentText,
                ),
              ),
            ),
            SizedBox(height: 14),
            Text(
              t('Notify when a new chapter comes out?'),
              style: GoogleFonts.instrumentSerif(fontSize: 31, height: 1.05),
            ),
            SizedBox(height: 18),
            for (final line in [
              t('Only for the novels you choose'),
              t('One check a day, in the background'),
              t('You can change it anytime in Profile'),
            ])
              Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: Row(
                  children: [
                    Icon(Symbols.check_rounded, size: 20, color: accentText),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        line,
                        style: TextStyle(fontSize: 14.5, color: palette.fg),
                      ),
                    ),
                  ],
                ),
              ),
            SizedBox(height: 10),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(t('Turn on notifications')),
            ),
            SizedBox(height: 14),
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: Size(0, 44),
                foregroundColor: shokoSoft,
                textStyle: uiText(fontSize: 14.5, fontWeight: FontWeight.w600),
              ),
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(t('Not now')),
            ),
          ],
        ),
      ),
    ),
  );
  final granted = accept == true && await requestNotificationPermission();
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Row(
        children: [
          if (granted) ...[
            Icon(Symbols.notifications_rounded, size: 20, color: accentText),
            SizedBox(width: 10),
          ],
          Expanded(
            child: Text(
              granted
                  ? t('Notifications on · adjust anytime in Profile')
                  : t('All right — you can turn them on later in Profile'),
            ),
          ),
        ],
      ),
    ),
  );
}
