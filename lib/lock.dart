/// Bloqueio do app por PIN ou digital (telas 26 e 37).
library;

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:local_auth/local_auth.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'main.dart' show db, navigatorKey;
import 'shelves.dart' show hiddenUnlocked;
import 'theme.dart';

const lockEnabledKey = 'lock_enabled', lockBioKey = 'lock_bio';
const lockAfterKey =
    'lock_after'; // segundos em segundo plano antes de pedir o PIN de novo
const hideInRecentsKey = 'hide_in_recents';

/// Opções de "Bloquear após": rótulo e segundos.
const lockAfterOptions = [('Na hora', 0), ('1 min', 60), ('5 min', 300)];

const _secrets = FlutterSecureStorage();
const _window = MethodChannel(
  'shoko/window',
); // implementado em MainActivity.kt

Future<String?> readPin() => _secrets.read(key: 'pin');
Future<void> writePin(String pin) => _secrets.write(key: 'pin', value: pin);
Future<void> clearPin() => _secrets.delete(key: 'pin');

Future<bool> lockEnabled() async =>
    await db.getSetting(lockEnabledKey) == '1' && await readPin() != null;

/// Liga ou desliga o "Esconder na troca de apps".
Future<void> applyWindowSecure() async {
  try {
    await _window.invokeMethod<void>(
      'secure',
      await db.getSetting(hideInRecentsKey) == '1',
    );
  } on PlatformException {
    // sem suporte nesta plataforma: segue sem esconder
  } on MissingPluginException {
    // idem (testes, outras plataformas)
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
      localizedReason: 'Desbloquear o Shoko',
      biometricOnly: true,
    );
  } on Exception {
    return false; // sem digital cadastrada, cancelado ou bloqueado: cai no PIN
  }
}

bool _showing = false;
DateTime? _leftAt;

/// Chamado quando o app vai para segundo plano.
void noteAppPaused() => _leftAt = DateTime.now();

/// Mostra a tela de bloqueio se o bloqueio estiver ligado. [resumed]: só
/// bloqueia se o app ficou fora mais que o tempo de "Bloquear após".
Future<void> lockIfNeeded({bool resumed = false}) async {
  if (_showing || !await lockEnabled()) return;
  if (resumed) {
    final left = _leftAt;
    final after = int.tryParse(await db.getSetting(lockAfterKey) ?? '') ?? 0;
    if (left == null || DateTime.now().difference(left).inSeconds < after) {
      return;
    }
  }
  final navigator = navigatorKey.currentState;
  if (navigator == null) return;
  _showing = true;
  // Sai do bloqueio, as categorias ocultas voltam a exigir o PIN.
  hiddenUnlocked.value = false;
  await navigator.push(
    PageRouteBuilder<void>(
      opaque: true,
      pageBuilder: (_, _, _) => const LockPage(),
      transitionDuration: Duration.zero,
    ),
  );
  _showing = false;
}

/// Pede o PIN por cima da tela atual; devolve se acertou. Sem PIN definido, devolve false.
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

/// Cria um PIN novo, digitado duas vezes. Devolve o PIN ou null se cancelado.
Future<String?> createPin(BuildContext context) => Navigator.push(
  context,
  MaterialPageRoute<String>(builder: (_) => const LockPage(create: true)),
);

class LockPage extends StatefulWidget {
  /// Criar PIN em vez de conferir.
  final bool create;

  /// Pode ser fechada com voltar (confirmação pontual), ao contrário do bloqueio do app.
  final bool dismissible;
  const LockPage({super.key, this.create = false, this.dismissible = false});

  @override
  State<LockPage> createState() => _LockPageState();
}

class _LockPageState extends State<LockPage> {
  String _typed = '', _first = ''; // _first: primeira digitação ao criar
  bool _error = false, _bio = false;

  @override
  void initState() {
    super.initState();
    if (!widget.create) _offerBiometrics();
  }

  Future<void> _offerBiometrics() async {
    final bio =
        await db.getSetting(lockBioKey) == '1' && await biometricsAvailable();
    if (!mounted) return;
    setState(() => _bio = bio);
    if (bio) _tryBiometrics();
  }

  Future<void> _tryBiometrics() async {
    if (await biometricUnlock() && mounted) Navigator.pop(context, true);
  }

  Future<void> _press(String digit) async {
    if (_typed.length >= 4) return;
    setState(() {
      _typed += digit;
      _error = false;
    });
    if (_typed.length < 4) return;
    await Future<void>.delayed(
      const Duration(milliseconds: 120),
    ); // deixa o quarto ponto aparecer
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
      // Confirma em verde por um instante antes de abrir.
      setState(() => _unlocked = true);
      await Future<void>.delayed(const Duration(milliseconds: 380));
      if (mounted) Navigator.pop(context, true);
    } else {
      HapticFeedback.heavyImpact();
      if (mounted) {
        setState(() {
          _typed = '';
          _error = true;
        });
      }
    }
  }

  bool _unlocked = false;

  String get _title {
    if (_unlocked) return 'Desbloqueado';
    if (widget.create) {
      if (_error) return 'Os PINs não batem';
      return _first.isEmpty ? 'Crie um PIN' : 'Repita o PIN';
    }
    return _error ? 'PIN incorreto' : 'Digite seu PIN';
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
              // Só os números têm o disco; digital e apagar ficam soltos.
              color: digit == null ? Colors.transparent : palette.surface,
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: onTap ?? () => _press(digit!),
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
                        : _error
                        ? scheme.error
                        : null,
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Semantics(
                label: '${_typed.length} de 4 dígitos',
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
                          label: 'Usar digital ou rosto',
                          onTap: _tryBiometrics,
                        )
                      : _key(),
                  const SizedBox(width: 26),
                  _key(digit: '0'),
                  const SizedBox(width: 26),
                  _key(
                    icon: Symbols.backspace_rounded,
                    label: 'Apagar',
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
                  child: const Text('Cancelar'),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(40, 8, 40, 44),
                child: Text(
                  'Pede o PIN ao abrir o app e ao mostrar categorias ocultas. Perfil → Privacidade.',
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
