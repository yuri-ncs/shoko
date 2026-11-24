import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'main.dart' show db;
import 'settings_widgets.dart';
import 'theme.dart';
import 'translator.dart';

/// Opens the Tradução screen (54).
Future<void> showTranslationSettings(BuildContext context) => Navigator.push(
  context,
  MaterialPageRoute<void>(builder: (_) => const TranslationPage()),
);

const _sample =
    '“Don’t touch anything with blue ink,” Corvin said without turning around. “It’s still alive.”';

enum _Dev { none, downloading, ready, failed }

enum _Test { idle, testing, ok, failed }

/// Screen 54: translation mode (off, on device, by AI), with a real preview.
class TranslationPage extends StatefulWidget {
  const TranslationPage({super.key});

  @override
  State<TranslationPage> createState() => _TranslationState();
}

class _TranslationState extends State<TranslationPage> {
  String _mode = 'off';
  bool _auto = false, _showKey = false;
  _Dev _dev = _Dev.none;
  _Test _test = _Test.idle;
  String _devError = '', _testError = '', _preview = '';
  Duration _testTook = Duration.zero;
  final _url = TextEditingController(),
      _model = TextEditingController(),
      _key = TextEditingController();

  bool get _configured =>
      _url.text.trim().isNotEmpty && _model.text.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    // Left the screen with the model changed and untested: same rule applies.
    syncTranslationCache(db);
    _url.dispose();
    _model.dispose();
    _key.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final mode = await db.getSetting(translatorKey) ?? 'off';
    final auto = await db.getSetting(autoTranslateKey) == '1';
    _url.text = await db.getSetting(aiUrlKey) ?? '';
    _model.text = await db.getSetting(aiModelKey) ?? '';
    _key.text = await readAiKey();
    var ready = false;
    try {
      ready = await deviceModelReady();
    } on Exception {
      ready = false; // no translator service: treat as not downloaded
    }
    if (!mounted) return;
    setState(() {
      _mode = mode;
      _auto = auto;
      _dev = ready ? _Dev.ready : _Dev.none;
    });
    if (mode == 'device' && ready) _previewOnDevice();
  }

  Future<void> _setMode(String mode) async {
    setState(() {
      _mode = mode;
      _preview = '';
    });
    await db.setSetting(translatorKey, mode);
    await _syncCache();
    if (mode == 'device' && _dev == _Dev.ready) _previewOnDevice();
  }

  /// The preview is the actual translation of the sample paragraph.
  Future<void> _previewOnDevice() async {
    try {
      final text = await deviceTranslate(_sample);
      if (mounted && _mode == 'device') setState(() => _preview = text);
    } on Exception {
      // the preview stays empty; the model state already tells what happened
    }
  }

  Future<void> _download() async {
    setState(() => _dev = _Dev.downloading);
    try {
      await ensureDeviceModel();
      if (!mounted) return;
      setState(() => _dev = _Dev.ready);
      await _previewOnDevice();
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _dev = _Dev.failed;
        _devError = e is TranslateException ? e.message : '$e';
      });
    }
  }

  Future<void> _deleteModel() async {
    await deleteDeviceModel();
    if (mounted) {
      setState(() {
        _dev = _Dev.none;
        _preview = '';
      });
    }
  }

  /// New translator or model: the old one's stored translations are deleted,
  /// so the chapters get translated again.
  Future<void> _syncCache() async {
    final cleared = await syncTranslationCache(db);
    if (cleared > 0 && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '$cleared ${cleared == 1 ? 'capítulo será traduzido' : 'capítulos serão traduzidos'} de novo com o tradutor atual',
          ),
        ),
      );
    }
  }

  Future<void> _saveAi() async {
    await db.setSetting(aiUrlKey, _url.text.trim());
    await db.setSetting(aiModelKey, _model.text.trim());
    await writeAiKey(_key.text.trim());
  }

  /// Lists the server's models to pick by the exact name.
  Future<void> _pickModel() async {
    if (_url.text.trim().isEmpty) return;
    FocusScope.of(context).unfocus();
    final List<String> models;
    try {
      models = await aiModels(
        AiConfig(url: _url.text, model: '', key: _key.text.trim()),
      );
    } on TranslateException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.message)));
      }
      return;
    }
    if (!mounted || models.isEmpty) return;
    final i = await pickOption(
      context,
      'Modelos do servidor',
      models,
      models.indexOf(_model.text.trim()),
    );
    if (i == null || !mounted) return;
    setState(() {
      _model.text = models[i];
      _test = _Test.idle;
      _preview = '';
    });
    await _saveAi();
  }

  Future<void> _runTest() async {
    if (!_configured || _test == _Test.testing) return;
    FocusScope.of(context).unfocus();
    await _saveAi();
    await _syncCache();
    if (!mounted) return;
    setState(() {
      _test = _Test.testing;
      _preview = '';
    });
    final watch = Stopwatch()..start();
    try {
      final text = await aiTranslate(
        AiConfig(url: _url.text, model: _model.text, key: _key.text.trim()),
        _sample,
        // The test is one paragraph: if it isn't back in a minute, it failed.
        timeout: const Duration(seconds: 60),
        retryWaits: const [Duration(seconds: 3)],
      );
      if (!mounted) return;
      setState(() {
        _test = _Test.ok;
        _testTook = watch.elapsed;
        _preview = text;
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _test = _Test.failed;
        _testError = e is TranslateException ? e.message : '$e';
      });
    }
  }

  Color get _ok => palette.light ? const Color(0xFF2F7A55) : shokoSuccess;

  /// Icon and message of the empty preview block, according to the state.
  (IconData, String) get _emptyPreview {
    if (_mode == 'off') {
      return (
        Symbols.block_rounded,
        'Tradução desligada — o capítulo aparece só no original.',
      );
    }
    if (_mode == 'device') {
      return switch (_dev) {
        _Dev.none => (
          Symbols.download_rounded,
          'Baixe o modelo de português para ver a prévia.',
        ),
        _Dev.downloading => (
          Symbols.downloading_rounded,
          'A prévia aparece quando o modelo terminar de baixar.',
        ),
        _Dev.failed => (
          Symbols.error_rounded,
          'Sem prévia — o download do modelo falhou.',
        ),
        _Dev.ready => (Symbols.hourglass_top_rounded, 'Traduzindo o exemplo…'),
      };
    }
    if (!_configured) {
      return (
        Symbols.settings_rounded,
        'Configure o servidor abaixo para ver a prévia.',
      );
    }
    return switch (_test) {
      _Test.testing => (Symbols.hourglass_top_rounded, 'Testando conexão…'),
      _Test.failed => (
        Symbols.error_rounded,
        'Sem prévia — a conexão com o servidor falhou.',
      ),
      _ => (
        Symbols.network_check_rounded,
        'Toque em “Testar conexão” para ver a prévia.',
      ),
    };
  }

  Widget _card(Widget child) => Container(
    margin: const EdgeInsets.symmetric(horizontal: 16),
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: palette.surface,
      borderRadius: BorderRadius.circular(20),
    ),
    child: child,
  );

  Widget _box(Color color, Widget child) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(12),
    ),
    child: child,
  );

  Widget _field(
    String label,
    TextEditingController controller,
    String hint, {
    String? optional,
    bool secret = false,
    TextInputType? keyboard,
    Widget? suffix,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 6,
    children: [
      Text.rich(
        TextSpan(
          text: label,
          children: [
            if (optional != null)
              TextSpan(
                text: ' $optional',
                style: TextStyle(
                  fontWeight: FontWeight.w400,
                  color: palette.muted,
                ),
              ),
          ],
        ),
        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
      ),
      TextField(
        controller: controller,
        keyboardType: keyboard,
        autocorrect: false,
        enableSuggestions: false,
        obscureText: secret && !_showKey,
        style: const TextStyle(fontSize: 13.5, fontFamily: 'monospace'),
        onChanged: (_) {
          // Server changed: the previous test no longer holds.
          setState(() {
            _test = _Test.idle;
            if (_mode == 'ai') _preview = '';
          });
          _saveAi();
        },
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(
            fontSize: 13.5,
            fontFamily: 'monospace',
            color: palette.muted,
          ),
          filled: true,
          fillColor: palette.bg,
          constraints: const BoxConstraints(minHeight: 48),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 14,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: palette.ink(.1)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: palette.ink(.1)),
          ),
          suffixIcon: secret
              ? IconButton(
                  icon: Icon(
                    _showKey
                        ? Symbols.visibility_off_rounded
                        : Symbols.visibility_rounded,
                    size: 20,
                    color: palette.muted,
                  ),
                  tooltip: _showKey ? 'Ocultar chave' : 'Mostrar chave',
                  onPressed: () => setState(() => _showKey = !_showKey),
                )
              : suffix,
        ),
      ),
    ],
  );

  Widget _deviceSection() {
    final (icon, status, color) = switch (_dev) {
      _Dev.none => (
        Symbols.download_rounded,
        'Não baixado · cerca de 30 MB',
        palette.muted,
      ),
      _Dev.downloading => (
        Symbols.downloading_rounded,
        'Baixando… cerca de 30 MB',
        palette.fg,
      ),
      _Dev.ready => (Symbols.check_circle_rounded, 'Pronto · no aparelho', _ok),
      _Dev.failed => (Symbols.error_rounded, 'Falhou: $_devError', shokoDanger),
    };
    final button = switch (_dev) {
      _Dev.none => 'Baixar',
      _Dev.failed => 'Tentar de novo',
      _ => null,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const GroupTitle('NO APARELHO'),
        _card(
          Column(
            children: [
              Container(
                constraints: const BoxConstraints(minHeight: 64),
                padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
                child: Row(
                  children: [
                    Icon(icon, color: color),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Semantics(
                        liveRegion: true,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 2,
                          children: [
                            const Text(
                              'Modelo de português',
                              style: TextStyle(fontSize: 15),
                            ),
                            Text(
                              status,
                              style: TextStyle(
                                fontSize: 12.5,
                                height: 1.35,
                                color: color,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (button != null)
                      FilledButton(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 44),
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          textStyle: uiText(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        onPressed: _download,
                        child: Text(button),
                      ),
                  ],
                ),
              ),
              if (_dev == _Dev.downloading)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    // The device translator doesn't report the percentage.
                    child: LinearProgressIndicator(
                      minHeight: 6,
                      backgroundColor: palette.ink(.08),
                      color: accent,
                    ),
                  ),
                ),
              if (_dev == _Dev.ready)
                InkWell(
                  onTap: _deleteModel,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 56),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      border: Border(top: BorderSide(color: palette.ink(.08))),
                    ),
                    child: Row(
                      children: [
                        Icon(Symbols.delete_rounded, color: shokoDanger),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 2,
                            children: [
                              Text(
                                'Apagar modelo',
                                style: TextStyle(
                                  fontSize: 15,
                                  color: shokoDanger,
                                ),
                              ),
                              Text(
                                'Libera cerca de 30 MB · dá para baixar de novo',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: palette.muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 10, 22, 0),
          child: Text(
            'Baixa uma vez (cerca de 30 MB). Depois funciona sem internet.',
            style: TextStyle(fontSize: 12.5, height: 1.5, color: palette.muted),
          ),
        ),
      ],
    );
  }

  Widget _aiSection() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const GroupTitle('POR IA'),
      _card(
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _field(
                'Endereço da API',
                _url,
                'http://192.168.1.10:11434/v1',
                keyboard: TextInputType.url,
              ),
              const SizedBox(height: 6),
              Text(
                'Ex.: um Ollama na sua rede local',
                style: TextStyle(fontSize: 12, color: palette.muted),
              ),
              const SizedBox(height: 14),
              _field(
                'Modelo',
                _model,
                'ex.: qwen2.5:7b',
                suffix: IconButton(
                  icon: Icon(
                    Symbols.list_rounded,
                    size: 20,
                    color: palette.muted,
                  ),
                  tooltip: 'Ver modelos do servidor',
                  onPressed: _pickModel,
                ),
              ),
              const SizedBox(height: 14),
              _field(
                'Chave da API',
                _key,
                'Opcional',
                optional: '(opcional)',
                secret: true,
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Icon(Symbols.lock_rounded, size: 14, color: palette.muted),
                  const SizedBox(width: 5),
                  Text(
                    'Guardada no cofre do sistema',
                    style: TextStyle(fontSize: 12, color: palette.muted),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  foregroundColor: palette.fg,
                  side: BorderSide(color: palette.ink(.22)),
                  textStyle: uiText(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                icon: const Icon(Symbols.network_check_rounded, size: 20),
                label: const Text('Testar conexão'),
                onPressed: _configured && _test != _Test.testing
                    ? _runTest
                    : null,
              ),
              if (!_configured) ...[
                const SizedBox(height: 8),
                Text(
                  'Preencha endereço e modelo para testar.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: palette.muted),
                ),
              ],
              if (_configured && _test != _Test.idle) ...[
                const SizedBox(height: 14),
                Semantics(
                  liveRegion: true,
                  child: switch (_test) {
                    _Test.testing => _box(
                      palette.bg,
                      Row(
                        children: [
                          SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.5,
                              color: accent,
                              backgroundColor: palette.ink(.08),
                            ),
                          ),
                          const SizedBox(width: 10),
                          const Text(
                            'Testando conexão…',
                            style: TextStyle(fontSize: 13.5),
                          ),
                        ],
                      ),
                    ),
                    _Test.ok => _box(
                      _ok.withValues(alpha: .12),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 8,
                        children: [
                          Row(
                            children: [
                              Icon(
                                Symbols.check_circle_rounded,
                                size: 19,
                                fill: 1,
                                color: _ok,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                'Funcionou · respondeu em ${(_testTook.inMilliseconds / 1000).toStringAsFixed(1).replaceAll('.', ',')} s',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: _ok,
                                ),
                              ),
                            ],
                          ),
                          Text(
                            '“$_preview”',
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.literata(
                              fontSize: 13.5,
                              height: 1.5,
                              fontStyle: FontStyle.italic,
                            ),
                          ),
                        ],
                      ),
                    ),
                    _ => _box(
                      shokoDanger.withValues(alpha: .12),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 6,
                        children: [
                          Row(
                            children: [
                              Icon(
                                Symbols.error_rounded,
                                size: 19,
                                color: shokoDanger,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                'Falhou',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: shokoDanger,
                                ),
                              ),
                            ],
                          ),
                          Text(
                            _testError,
                            style: const TextStyle(
                              fontSize: 12,
                              height: 1.5,
                              fontFamily: 'monospace',
                            ),
                          ),
                          Text(
                            'Confira se o servidor está ligado e na mesma rede.',
                            style: TextStyle(
                              fontSize: 12.5,
                              height: 1.45,
                              color: palette.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final off = _mode == 'off';
    final (engineIcon, engine) = switch (_mode) {
      'device' => (Symbols.smartphone_rounded, 'No aparelho'),
      'ai' => (Symbols.dns_rounded, 'Por IA'),
      _ => (Symbols.block_rounded, 'Desligado'),
    };
    final (emptyIcon, emptyText) = _emptyPreview;
    TextStyle small(Color color) => TextStyle(
      fontSize: 10.5,
      fontWeight: FontWeight.w700,
      letterSpacing: 1.05,
      color: color,
    );
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 44),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 6, 8, 0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  IconButton(
                    icon: const Icon(Symbols.arrow_back_rounded),
                    tooltip: 'Voltar',
                    onPressed: () => Navigator.pop(context),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Tradução',
                          style: GoogleFonts.instrumentSerif(
                            fontSize: 32,
                            height: 1.1,
                          ),
                        ),
                        Text(
                          'Inglês → português · novels',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: palette.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Container(
              margin: const EdgeInsets.fromLTRB(16, 14, 16, 0),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: palette.surface,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 12,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Kicker('PRÉVIA'),
                      Container(
                        height: 26,
                        padding: const EdgeInsets.fromLTRB(8, 0, 10, 0),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(13),
                          border: Border.all(color: palette.ink(.22)),
                        ),
                        child: Row(
                          children: [
                            Icon(engineIcon, size: 15),
                            const SizedBox(width: 5),
                            Text(
                              engine,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 5,
                    children: [
                      Text('ORIGINAL · INGLÊS', style: small(palette.muted)),
                      Text(
                        _sample,
                        style: GoogleFonts.literata(
                          fontSize: 14.5,
                          height: 1.55,
                          color: palette.muted,
                        ),
                      ),
                    ],
                  ),
                  Divider(height: 1, color: palette.ink(.08)),
                  Semantics(
                    liveRegion: true,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 6,
                      children: [
                        Text('TRADUÇÃO · PORTUGUÊS', style: small(accentText)),
                        if (_preview.isNotEmpty)
                          Text(
                            _preview,
                            style: GoogleFonts.literata(
                              fontSize: 15.5,
                              height: 1.55,
                            ),
                          )
                        else
                          _box(
                            palette.bg,
                            Row(
                              children: [
                                Icon(emptyIcon, size: 20, color: palette.muted),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    emptyText,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      height: 1.4,
                                      color: palette.muted,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const GroupTitle('MODO'),
            _card(
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(6),
                    child: SegBar(
                      const ['Desligado', 'No aparelho', 'Por IA'],
                      const ['off', 'device', 'ai'].indexOf(_mode).clamp(0, 2),
                      (i) => _setMode(const ['off', 'device', 'ai'][i]),
                      height: 44,
                      fontSize: 13.5,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
                    child: Text(
                      switch (_mode) {
                        'device' =>
                          'Tradução offline, feita no próprio telefone.',
                        'ai' =>
                          'Usa um servidor compatível com a API da OpenAI configurado por você.',
                        _ => 'Os capítulos aparecem só no original em inglês.',
                      },
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.45,
                        color: palette.muted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (_mode == 'device')
              _In(key: const ValueKey('device'), child: _deviceSection()),
            if (_mode == 'ai')
              _In(key: const ValueKey('ai'), child: _aiSection()),
            const GroupTitle('AUTOMÁTICO'),
            _card(
              Opacity(
                opacity: off ? .45 : 1,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 60),
                  padding: const EdgeInsets.fromLTRB(16, 8, 14, 8),
                  child: Row(
                    children: [
                      const Icon(Symbols.auto_mode_rounded),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 2,
                          children: [
                            const Text(
                              'Traduzir automaticamente',
                              style: TextStyle(fontSize: 15),
                            ),
                            Text(
                              off
                                  ? 'Escolha um modo primeiro'
                                  : 'Ao abrir e ao baixar capítulos',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: palette.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      ShokoSwitch(
                        value: _auto && !off,
                        onChanged: off
                            ? null
                            : (v) async {
                                setState(() => _auto = v);
                                await db.setSetting(
                                  autoTranslateKey,
                                  v ? '1' : '0',
                                );
                              },
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Container(
              margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: palette.ink(.22)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Symbols.shield_rounded, color: accentText),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Text(
                      'Por IA, o texto do capítulo é enviado ao servidor que você configurou. No aparelho, nada sai do telefone.',
                      style: TextStyle(fontSize: 13, height: 1.5),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Entrance of the sections when switching mode: fades in rising 8 px (450 ms).
class _In extends StatelessWidget {
  final Widget child;
  const _In({super.key, required this.child});

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: Duration(
      milliseconds: MediaQuery.disableAnimationsOf(context) ? 150 : 450,
    ),
    curve: const Cubic(.32, .72, 0, 1),
    builder: (_, t, child) => Opacity(
      opacity: t,
      child: Transform.translate(offset: Offset(0, 8 * (1 - t)), child: child),
    ),
    child: child,
  );
}
