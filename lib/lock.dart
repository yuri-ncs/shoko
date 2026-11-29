/// App lock by PIN or fingerprint (screens 26 and 37).
library;

import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:local_auth/local_auth.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'l10n.dart';
import 'main.dart' show db;
import 'shelves.dart' show hiddenUnlocked;
import 'theme.dart';

const lockEnabledKey = 'lock_enabled', lockBioKey = 'lock_bio';
const lockAfterKey =
    'lock_after'; // seconds in the background before asking for the PIN again
const hideInRecentsKey = 'hide_in_recents';

/// Options of "Lock after": label and seconds.
const lockAfterOptions = [('Right away', 0), ('1 min', 60), ('5 min', 300)];

const _secrets = FlutterSecureStorage();
const _window = MethodChannel('shoko/window'); // implemented in MainActivity.kt

Future<String?> readPin() => _secrets.read(key: 'pin');
Future<void> writePin(String pin) => _secrets.write(key: 'pin', value: pin);
Future<void> clearPin() => _secrets.delete(key: 'pin');

Future<bool> lockEnabled() async =>
    await db.getSetting(lockEnabledKey) == '1' && await readPin() != null;

/// Turns "Hide in the app switcher" on or off.
Future<void> applyWindowSecure() async {
  try {
    await _window.invokeMethod<void>(
      'secure',
      await db.getSetting(hideInRecentsKey) == '1',
    );
  } on PlatformException {
    // not supported on this platform: carry on without hiding
  } on MissingPluginException {
    // same (tests, other platforms)
  }
}

Future<bool> biometricsAvailable() async {
  try {
    final auth = LocalAuthentication();
    return await auth.isDeviceSupported() && await auth.canCheckBiometrics;
  } on PlatformException {
    return false;
  }
}

Future<bool> biometricUnlock() async {
  try {
    return await LocalAuthentication().authenticate(
      localizedReason: t('Unlock Shoko'),
      biometricOnly: true,
    );
  } on Exception {
    return false; // no fingerprint enrolled, canceled or locked out: use PIN
  }
}

/// Wrong PINs in a row, and until when the keypad waits (ms since epoch).
const _pinFailsKey = 'pin_fails', _pinWaitKey = 'pin_wait_until';

/// How long the keypad stays blocked after [fails] wrong PINs in a row: the
/// first four are free, then 30 s, doubling with each further miss (up to
/// 64 min).
Duration pinWait(int fails) =>
    fails < 5 ? Duration.zero : Duration(seconds: 30 << min(fails - 5, 7));

/// True while the app lock covers the screen.
final appLocked = ValueNotifier<bool>(false);

/// `MaterialApp.builder`: draws the lock above the Navigator, so no route
/// pushed meanwhile (notification, shortcut) covers it and no `pop` closes it.
Widget lockGate(BuildContext context, Widget? child) =>
    ValueListenableBuilder<bool>(
      valueListenable: appLocked,
      builder: (_, locked, _) => Stack(
        fit: StackFit.expand,
        children: [
          // Below the lock nothing is painted, touched, focused or read aloud.
          ExcludeFocus(
            excluding: locked,
            child: Offstage(offstage: locked, child: child),
          ),
          // Its own messenger: snack bars from the screens below stay there.
          if (locked) const ScaffoldMessenger(child: LockPage()),
        ],
      ),
    );

DateTime? _leftAt;

/// Called when the app goes to the background.
void noteAppPaused() => _leftAt = DateTime.now();

/// Covers the app with the lock screen if the lock is on. [resumed]: only
/// locks if the app was away longer than the "Lock after" time.
Future<void> lockIfNeeded({bool resumed = false}) async {
  if (appLocked.value || !await lockEnabled()) return;
  if (resumed) {
    final left = _leftAt;
    final after = int.tryParse(await db.getSetting(lockAfterKey) ?? '') ?? 0;
    if (left == null || DateTime.now().difference(left).inSeconds < after) {
      return;
    }
  }
  // On leaving the lock, the hidden categories require the PIN again.
  hiddenUnlocked.value = false;
  appLocked.value = true;
}

/// Asks for the PIN on top of the current screen; returns whether it was
/// right. With no PIN set, returns false.
Future<bool> confirmPin(BuildContext context) async {
  if (await readPin() == null || !context.mounted) return false;
  return await Navigator.push(
        context,
        MaterialPageRoute<bool>(
          builder: (_) => const LockPage(dismissible: true),
        ),
      ) ==
      true;
}

/// Creates a new PIN, typed twice. Returns the PIN or null if canceled.
Future<String?> createPin(BuildContext context) => Navigator.push(
  context,
  MaterialPageRoute<String>(builder: (_) => const LockPage(create: true)),
);

class LockPage extends StatefulWidget {
  /// Create a PIN instead of checking one.
  final bool create;

  /// A route closed with back (one-off confirmation); otherwise it is the app
  /// lock drawn by [lockGate].
  final bool dismissible;
  const LockPage({super.key, this.create = false, this.dismissible = false});

  @override
  State<LockPage> createState() => _LockPageState();
}

class _LockPageState extends State<LockPage> {
  String _typed = '', _first = ''; // _first: first entry when creating
  bool _error = false, _bio = false;
  DateTime? _waitUntil; // too many wrong PINs: the keypad waits until then
  Timer? _tick; // counts the wait down on screen

  @override
  void initState() {
    super.initState();
    if (!widget.create) {
      _offerBiometrics();
      _loadWait();
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _loadWait() async {
    final until = int.tryParse(await db.getSetting(_pinWaitKey) ?? '');
    if (until != null && mounted) {
      _wait(DateTime.fromMillisecondsSinceEpoch(until));
    }
  }

  // shortcut: the wait follows the device clock, so moving the clock forward
  // ends it; use the time since boot if that matters.
  Duration get _waitLeft =>
      _waitUntil?.difference(DateTime.now()) ?? Duration.zero;

  bool get _waiting => _waitLeft > Duration.zero;

  void _wait(DateTime until) {
    if (!until.isAfter(DateTime.now())) return;
    _tick?.cancel();
    setState(() => _waitUntil = until);
    _tick = Timer.periodic(const Duration(seconds: 1), (tick) {
      if (!_waiting) tick.cancel();
      setState(() {});
    });
  }

  Future<void> _offerBiometrics() async {
    final bio =
        await db.getSetting(lockBioKey) == '1' && await biometricsAvailable();
    if (!mounted) return;
    setState(() => _bio = bio);
    if (bio) _tryBiometrics();
  }

  Future<void> _tryBiometrics() async {
    if (await biometricUnlock() && mounted) _unlock();
  }

  Future<void> _press(String digit) async {
    if (_typed.length >= 4 || _waiting) return;
    setState(() {
      _typed += digit;
      _error = false;
    });
    if (_typed.length < 4) return;
    await Future<void>.delayed(
      const Duration(milliseconds: 120),
    ); // lets the fourth dot show up
    if (!mounted) return;
    if (widget.create) {
      if (_first.isEmpty) {
        setState(() {
          _first = _typed;
          _typed = '';
        });
      } else if (_first == _typed) {
        Navigator.pop(context, _typed);
      } else {
        setState(() {
          _first = '';
          _typed = '';
          _error = true;
        });
      }
    } else if (_typed == await readPin()) {
      if (!mounted) return;
      // Confirms in green for a moment before opening.
      setState(() => _unlocked = true);
      await Future<void>.delayed(const Duration(milliseconds: 380));
      if (mounted) _unlock();
    } else {
      HapticFeedback.heavyImpact();
      // Read again, not kept: another lock screen may have counted too.
      final fails =
          (int.tryParse(await db.getSetting(_pinFailsKey) ?? '') ?? 0) + 1;
      final until = DateTime.now().add(pinWait(fails));
      await db.setSetting(_pinFailsKey, '$fails');
      await db.setSetting(_pinWaitKey, '${until.millisecondsSinceEpoch}');
      if (mounted) {
        setState(() {
          _typed = '';
          _error = true;
        });
        _wait(until);
      }
    }
  }

  bool _unlocked = false;

  /// Right PIN or fingerprint: the count of wrong ones starts over.
  void _unlock() {
    db.deleteSetting(_pinFailsKey);
    db.deleteSetting(_pinWaitKey);
    widget.dismissible ? Navigator.pop(context, true) : appLocked.value = false;
  }

  String get _title {
    if (_unlocked) return t('Unlocked');
    if (widget.create) {
      if (_error) return t('The PINs do not match');
      return _first.isEmpty ? t('Create a PIN') : t('Repeat the PIN');
    }
    if (_waiting) {
      final s = (_waitLeft.inMilliseconds / 1000).ceil();
      return t('Try again in {time}', {
        'time': '${s ~/ 60}:${'${s % 60}'.padLeft(2, '0')}',
      });
    }
    return _error ? t('Wrong PIN') : t('Enter your PIN');
  }

  Widget _key({
    String? digit,
    IconData? icon,
    String? label,
    VoidCallback? onTap,
  }) => SizedBox(
    width: 76,
    height: 76,
    child: digit == null && icon == null
        ? null
        : Press(
            child: Material(
              // Only the digits have the disc; fingerprint and delete are bare.
              color: digit == null ? Colors.transparent : palette.surface,
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: onTap ?? (_waiting ? null : () => _press(digit!)),
                child: Center(
                  child: digit != null
                      ? Text(
                          digit,
                          style: const TextStyle(
                            fontSize: 30,
                            fontWeight: FontWeight.w500,
                          ),
                        )
                      : Icon(
                          icon,
                          size: 28,
                          color: shokoSoft,
                          semanticLabel: label,
                        ),
                ),
              ),
            ),
          ),
  );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return PopScope(
      canPop: widget.create || widget.dismissible,
      child: Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              const SizedBox(height: 56),
              ClipRRect(
                borderRadius: BorderRadius.circular(15),
                child: Image.asset(
                  'assets/icon/shoko-editorial-1024.png',
                  width: 64,
                  height: 64,
                ),
              ),
              const SizedBox(height: 22),
              Semantics(
                liveRegion: true,
                child: Text(
                  _title,
                  style: GoogleFonts.instrumentSerif(
                    fontSize: 30,
                    height: 1.1,
                    color: _unlocked
                        ? shokoSuccess
                        : _error || _waiting
                        ? scheme.error
                        : null,
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Semantics(
                label: t('{n} of 4 digits', {'n': _typed.length}),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < 4; i++)
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 150),
                        width: 14,
                        height: 14,
                        margin: const EdgeInsets.symmetric(horizontal: 9),
                        decoration: BoxDecoration(
                          color: _unlocked
                              ? shokoSuccess
                              : i < _typed.length
                              ? accent
                              : Colors.transparent,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: _unlocked
                                ? shokoSuccess
                                : i < _typed.length
                                ? accent
                                : palette.ink(.35),
                            width: 1.5,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 44),
              for (final row in const [
                ['1', '2', '3'],
                ['4', '5', '6'],
                ['7', '8', '9'],
              ])
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final (i, d) in row.indexed) ...[
                        if (i > 0) const SizedBox(width: 26),
                        _key(digit: d),
                      ],
                    ],
                  ),
                ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _bio
                      ? _key(
                          icon: Symbols.fingerprint_rounded,
                          label: t('Use fingerprint or face'),
                          onTap: _tryBiometrics,
                        )
                      : _key(),
                  const SizedBox(width: 26),
                  _key(digit: '0'),
                  const SizedBox(width: 26),
                  _key(
                    icon: Symbols.backspace_rounded,
                    label: t('Delete'),
                    onTap: () => setState(() {
                      if (_typed.isNotEmpty) {
                        _typed = _typed.substring(0, _typed.length - 1);
                      }
                    }),
                  ),
                ],
              ),
              const Spacer(),
              if (widget.create || widget.dismissible)
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(t('Cancel')),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(40, 8, 40, 44),
                child: Text(
                  t(
                    'Asks for the PIN when opening the app and when showing hidden categories. Profile → Privacy.',
                  ),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.5,
                    color: shokoDim,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
