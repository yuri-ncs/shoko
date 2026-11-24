import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'lock.dart';
import 'main.dart' show db;
import 'shelves.dart';
import 'settings_page.dart';
import 'theme.dart';

/// Screen 37: lock, hidden categories and history.
/// "Enviar relatórios de erro" doesn't exist: the app sends nothing to anyone.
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
      _say('Bloqueio ligado');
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
      _say('Ligue o bloqueio do app para ocultar categorias');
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
          const PageHeader('Privacidade'),
          const GroupTitle('BLOQUEIO'),
          GroupCard(
            children: [
              SettingRow(
                Symbols.lock_rounded,
                'Bloquear o app',
                subtitle: 'PIN de 4 dígitos',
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
                        'Alterar PIN',
                        onTap: _changePin,
                      ),
                      if (_bioAvailable)
                        SettingRow(
                          Symbols.fingerprint_rounded,
                          'Digital ou rosto',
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
                            const SizedBox(
                              width: 104,
                              child: Text(
                                'Bloquear após',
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
                                                  label,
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
                'Esconder na troca de apps',
                subtitle: 'Sem prévia no multitarefa nem capturas de tela',
                toggle: _hide,
                onToggle: (v) async {
                  await _set(hideInRecentsKey, v ? '1' : '0');
                  await applyWindowSecure();
                },
              ),
            ],
          ),
          const GroupTitle(
            'CATEGORIAS OCULTAS',
            trailing: 'só aparecem após o PIN',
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
                          child: Text(s, style: const TextStyle(fontSize: 15)),
                        ),
                        Text(
                          _hidden.contains(s) ? 'Oculta' : 'Visível',
                          style: TextStyle(fontSize: 13, color: palette.muted),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          const GroupTitle('HISTÓRICO E DADOS'),
          GroupCard(
            children: [
              SettingRow(
                Symbols.visibility_off_rounded,
                'Abrir sempre em modo anônimo',
                subtitle: 'Nada entra no histórico',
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
