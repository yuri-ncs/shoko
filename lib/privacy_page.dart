import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'l10n.dart';
import 'lock.dart';
import 'main.dart' show db;
import 'shelves.dart';
import 'settings_page.dart';
import 'theme.dart';

/// Screen 37: lock, hidden categories and history.
/// "Send error reports" doesn't exist: the app sends nothing to anyone.
class PrivacyPage extends StatefulWidget {
  const PrivacyPage({super.key});

  @override
  State<PrivacyPage> createState() => _PrivacyPageState();
}

class _PrivacyPageState extends State<PrivacyPage> {
  bool _lock = false,
      _bio = false,
      _bioAvailable = false,
      _hide = false,
      _alwaysAnon = false;
  int _after = 0;
  List<String> _shelves = const [];
  Set<String> _hidden = const {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final lock = await lockEnabled();
    final bio = await db.getSetting(lockBioKey) == '1';
    final bioAvailable = await biometricsAvailable();
    final hide = await db.getSetting(hideInRecentsKey) == '1';
    final alwaysAnon = await db.getSetting(alwaysAnonymousKey) == '1';
    final after = int.tryParse(await db.getSetting(lockAfterKey) ?? '') ?? 0;
    final shelves = await loadShelves(db);
    final hidden = await loadHiddenShelves(db);
    if (!mounted) return;
    setState(() {
      _lock = lock;
      _bio = bio;
      _bioAvailable = bioAvailable;
      _hide = hide;
      _alwaysAnon = alwaysAnon;
      _after = after;
      _shelves = shelves;
      _hidden = hidden;
    });
  }

  Future<void> _set(String key, String value) async {
    await db.setSetting(key, value);
    await _load();
  }

  void _say(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _toggleLock(bool on) async {
    if (on) {
      final pin = await createPin(context);
      if (pin == null) return;
      await writePin(pin);
      await _set(lockEnabledKey, '1');
      _say(t('Lock turned on'));
    } else {
      // Turning it off requires the current PIN.
      if (!await confirmPin(context)) return;
      await clearPin();
      await db.setSetting(lockEnabledKey, '0');
      // Without a PIN categories can't be protected: they show up again.
      for (final s in _hidden) {
        await setShelfHidden(db, s, false);
      }
      hiddenUnlocked.value = false;
      await _load();
    }
  }

  Future<void> _changePin() async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => const ChangePinPage()),
    );
  }

  Future<void> _toggleHidden(String shelf) async {
    if (!_lock) {
      _say(t('Turn on the app lock to hide categories'));
      return;
    }
    await setShelfHidden(db, shelf, !_hidden.contains(shelf));
    hiddenUnlocked.value = false;
    await _load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.only(bottom: 40),
        children: [
          PageHeader(t('Privacy')),
          GroupTitle(t('LOCK')),
          GroupCard(
            children: [
              SettingRow(
                Symbols.lock_rounded,
                t('Lock the app'),
                subtitle: t('4-digit PIN'),
                toggle: _lock,
                onToggle: _toggleLock,
              ),
              AnimatedOpacity(
                opacity: _lock ? 1 : .4,
                duration: const Duration(milliseconds: 200),
                child: IgnorePointer(
                  ignoring: !_lock,
                  child: Column(
                    children: [
                      SettingRow(
                        Symbols.pin_rounded,
                        t('Change PIN'),
                        onTap: _changePin,
                      ),
                      if (_bioAvailable)
                        SettingRow(
                          Symbols.fingerprint_rounded,
                          t('Fingerprint or face'),
                          toggle: _bio,
                          onToggle: (v) => _set(lockBioKey, v ? '1' : '0'),
                        ),
                      Container(
                        padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
                        decoration: BoxDecoration(
                          border: Border(
                            bottom: BorderSide(color: palette.ink(.05)),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(Symbols.timer_rounded, color: shokoSoft),
                            const SizedBox(width: 12),
                            SizedBox(
                              width: 104,
                              child: Text(
                                t('Lock after'),
                                maxLines: 1,
                                softWrap: false,
                                style: TextStyle(fontSize: 14.5),
                              ),
                            ),
                            Expanded(
                              child: Container(
                                padding: const EdgeInsets.all(4),
                                decoration: BoxDecoration(
                                  color: palette.bg,
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: Row(
                                  children: [
                                    for (final (label, seconds)
                                        in lockAfterOptions)
                                      Expanded(
                                        child: Semantics(
                                          button: true,
                                          selected: seconds == _after,
                                          child: Press(
                                            child: GestureDetector(
                                              onTap: () => _set(
                                                lockAfterKey,
                                                '$seconds',
                                              ),
                                              child: AnimatedContainer(
                                                duration: const Duration(
                                                  milliseconds: 200,
                                                ),
                                                height: 34,
                                                alignment: Alignment.center,
                                                decoration: BoxDecoration(
                                                  color: seconds == _after
                                                      ? palette.selected
                                                      : Colors.transparent,
                                                  borderRadius:
                                                      BorderRadius.circular(10),
                                                ),
                                                child: Text(
                                                  t(label),
                                                  style: TextStyle(
                                                    fontSize: 12.5,
                                                    fontWeight: FontWeight.w600,
                                                    color: seconds == _after
                                                        ? palette.fg
                                                        : palette.muted,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SettingRow(
                Symbols.visibility_off_rounded,
                t('Hide in the app switcher'),
                subtitle: t('No preview in recents and no screenshots'),
                toggle: _hide,
                onToggle: (v) async {
                  await _set(hideInRecentsKey, v ? '1' : '0');
                  await applyWindowSecure();
                },
              ),
            ],
          ),
          GroupTitle(
            t('HIDDEN CATEGORIES'),
            trailing: t('only show up after the PIN'),
          ),
          GroupCard(
            children: [
              for (final s in _shelves)
                InkWell(
                  onTap: () => _toggleHidden(s),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 56),
                    padding: const EdgeInsets.fromLTRB(16, 8, 14, 8),
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(color: palette.ink(.05)),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          _hidden.contains(s)
                              ? Symbols.visibility_off_rounded
                              : Symbols.visibility_rounded,
                          color: _hidden.contains(s) ? accentText : shokoSoft,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Text(
                            storedLabel(s),
                            style: const TextStyle(fontSize: 15),
                          ),
                        ),
                        Text(
                          _hidden.contains(s) ? t('Hidden') : t('Visible'),
                          style: TextStyle(fontSize: 13, color: palette.muted),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          GroupTitle(t('HISTORY AND DATA')),
          GroupCard(
            children: [
              SettingRow(
                Symbols.visibility_off_rounded,
                t('Always open in anonymous mode'),
                subtitle: t('Nothing goes into the history'),
                toggle: _alwaysAnon,
                onToggle: (v) async {
                  await _set(alwaysAnonymousKey, v ? '1' : '0');
                  anonymous.value = v;
                },
              ),
            ],
          ),
        ],
      ),
    ),
  );
}
