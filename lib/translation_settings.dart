import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'l10n.dart';
import 'main.dart' show db;
import 'settings_widgets.dart';
import 'theme.dart';
import 'translator.dart';

/// Opens the Translation screen (54).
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
  String _mode = 'off', _to = 'pt';
  bool _auto = false, _showKey = false;
  int _ahead = 1;
  bool _unsaved = false; // address, model or key typed and not saved yet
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
    // Left the screen: saves what was typed; with the model changed and
    // untested, the same rule applies.
    _saveAi().then((_) => syncTranslationCache(db));
    _url.dispose();
    _model.dispose();
    _key.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final mode = await db.getSetting(translatorKey) ?? 'off';
    final to = await translateTo(db);
    final auto = await db.getSetting(autoTranslateKey) == '1';
    final ahead = await translateAhead(db);
    _url.text = await db.getSetting(aiUrlKey) ?? '';
    _model.text = await db.getSetting(aiModelKey) ?? '';
    _key.text = await readAiKey();
    var ready = false;
    try {
      ready = await deviceModelReady(to);
    } on Exception {
      ready = false; // no translator service: treat as not downloaded
    }
    if (!mounted) return;
    setState(() {
      _mode = mode;
      _to = to;
      _auto = auto;
      _ahead = ahead;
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

  String _aheadLabel(int count) => switch (count) {
    0 => t('Off'),
    1 => t('1 chapter'),
    _ => t('{count} chapters', {'count': count}),
  };

  Future<void> _pickAhead() async {
    final index = await pickOption(context, t('Translate ahead'), [
      for (final count in translateAheadOptions) _aheadLabel(count),
    ], translateAheadOptions.indexOf(_ahead));
    if (index == null || !mounted) return;
    final count = translateAheadOptions[index];
    setState(() => _ahead = count);
    await db.setSetting(translateAheadKey, '$count');
  }

  /// Picks the language chapters are translated into. The translations
  /// already stored are in the old one: [_syncCache] deletes them.
  Future<void> _pickLanguage() async {
    // In the order of the names as shown (they are translated).
    final codes = [...translateLanguages]
      ..sort((a, b) => t(languageName(a)).compareTo(t(languageName(b))));
    final i = await pickOption(context, t('Translate to'), [
      for (final code in codes) t(languageName(code)),
    ], codes.indexOf(_to));
    if (i == null || codes[i] == _to) return;
    await db.setSetting(translateToKey, codes[i]);
    await _syncCache();
    if (!mounted) return;
    setState(() {
      _preview = '';
      _test = _Test.idle;
    });
    await _load();
  }

  /// The preview is the actual translation of the sample paragraph.
  Future<void> _previewOnDevice() async {
    try {
      final text = await deviceTranslate(_sample, to: _to);
      if (mounted && _mode == 'device') setState(() => _preview = text);
    } on Exception {
      // the preview stays empty; the model state already tells what happened
    }
  }

  Future<void> _download() async {
    setState(() => _dev = _Dev.downloading);
    try {
      await ensureDeviceModel(_to);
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
    await deleteDeviceModel(_to);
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
            cleared == 1
                ? t(
                    '1 chapter will be translated again with the current translator',
                  )
                : t(
                    '{n} chapters will be translated again with the current translator',
                    {'n': cleared},
                  ),
          ),
        ),
      );
    }
  }

  /// Saves the fields when they changed (on submit, on leaving a field or
  /// the screen), not on every keystroke.
  Future<void> _saveAi() async {
    if (!_unsaved) return;
    _unsaved = false;
    final url = _url.text.trim(), model = _model.text.trim();
    final key = _key.text.trim();
    await db.setSetting(aiUrlKey, url);
    await db.setSetting(aiModelKey, model);
    await writeAiKey(key);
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
      t('Server models'),
      models,
      models.indexOf(_model.text.trim()),
    );
    if (i == null || !mounted) return;
    setState(() {
      _unsaved = true;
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
        to: _to,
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
        t('Translation off — the chapter shows only in the original.'),
      );
    }
    if (_mode == 'device') {
      return switch (_dev) {
        _Dev.none => (
          Symbols.download_rounded,
          t('Download the {language} model to see the preview.', {
            'language': t(languageName(_to)),
          }),
        ),
        _Dev.downloading => (
          Symbols.downloading_rounded,
          t('The preview shows up when the model finishes downloading.'),
        ),
        _Dev.failed => (
          Symbols.error_rounded,
          t('No preview — the model download failed.'),
        ),
        _Dev.ready => (
          Symbols.hourglass_top_rounded,
          t('Translating the sample…'),
        ),
      };
    }
    if (!_configured) {
      return (
        Symbols.settings_rounded,
        t('Set up the server below to see the preview.'),
      );
    }
    return switch (_test) {
      _Test.testing => (
        Symbols.hourglass_top_rounded,
        t('Testing connection…'),
      ),
      _Test.failed => (
        Symbols.error_rounded,
        t('No preview — the connection to the server failed.'),
      ),
      _ => (
        Symbols.network_check_rounded,
        t('Tap “Test connection” to see the preview.'),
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
      Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (on) {
          if (!on) _saveAi();
        },
        child: TextField(
          controller: controller,
          onSubmitted: (_) => _saveAi(),
          keyboardType: keyboard,
          autocorrect: false,
          enableSuggestions: false,
          obscureText: secret && !_showKey,
          style: const TextStyle(fontSize: 13.5, fontFamily: 'monospace'),
          onChanged: (_) {
            // Server changed: the previous test no longer holds.
            setState(() {
              _unsaved = true;
              _test = _Test.idle;
              if (_mode == 'ai') _preview = '';
            });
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
                    tooltip: _showKey ? t('Hide key') : t('Show key'),
                    onPressed: () => setState(() => _showKey = !_showKey),
                  )
                : suffix,
          ),
        ),
      ),
    ],
  );

  Widget _deviceSection() {
    final (icon, status, color) = switch (_dev) {
      _Dev.none => (
        Symbols.download_rounded,
        t('Not downloaded · about 30 MB'),
        palette.muted,
      ),
      _Dev.downloading => (
        Symbols.downloading_rounded,
        t('Downloading… about 30 MB'),
        palette.fg,
      ),
      _Dev.ready => (
        Symbols.check_circle_rounded,
        t('Ready · on the device'),
        _ok,
      ),
      _Dev.failed => (
        Symbols.error_rounded,
        t('Failed: {e}', {'e': _devError}),
        shokoDanger,
      ),
    };
    final button = switch (_dev) {
      _Dev.none => t('Download'),
      _Dev.failed => t('Try again'),
      _ => null,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GroupTitle(t('ON DEVICE')),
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
                            Text(
                              t('{language} model', {
                                'language': t(languageName(_to)),
                              }),
                              style: const TextStyle(fontSize: 15),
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
                                t('Delete model'),
                                style: TextStyle(
                                  fontSize: 15,
                                  color: shokoDanger,
                                ),
                              ),
                              Text(
                                t(
                                  'Frees about 30 MB · can be downloaded again',
                                ),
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
            t(
              'Downloads once (about 30 MB). After that it works without internet.',
            ),
            style: TextStyle(fontSize: 12.5, height: 1.5, color: palette.muted),
          ),
        ),
      ],
    );
  }

  Widget _aiSection() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      GroupTitle(t('BY AI')),
      _card(
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _field(
                t('API address'),
                _url,
                'http://192.168.1.10:11434/v1',
                keyboard: TextInputType.url,
              ),
              const SizedBox(height: 6),
              Text(
                t('E.g. an Ollama on your local network'),
                style: TextStyle(fontSize: 12, color: palette.muted),
              ),
              const SizedBox(height: 14),
              _field(
                t('Model'),
                _model,
                t('e.g. qwen2.5:7b'),
                suffix: IconButton(
                  icon: Icon(
                    Symbols.list_rounded,
                    size: 20,
                    color: palette.muted,
                  ),
                  tooltip: t('See the server models'),
                  onPressed: _pickModel,
                ),
              ),
              const SizedBox(height: 14),
              _field(
                t('API key'),
                _key,
                t('Optional'),
                optional: t('(optional)'),
                secret: true,
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Icon(Symbols.lock_rounded, size: 14, color: palette.muted),
                  const SizedBox(width: 5),
                  Text(
                    t('Kept in the system vault'),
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
                label: Text(t('Test connection')),
                onPressed: _configured && _test != _Test.testing
                    ? _runTest
                    : null,
              ),
              if (!_configured) ...[
                const SizedBox(height: 8),
                Text(
                  t('Fill in address and model to test.'),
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
                          Text(
                            t('Testing connection…'),
                            style: const TextStyle(fontSize: 13.5),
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
                                t('Worked · answered in {s} s', {
                                  's': (_testTook.inMilliseconds / 1000)
                                      .toStringAsFixed(1)
                                      .replaceAll('.', t('.')),
                                }),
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
                                t('Failed'),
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
                            t(
                              'Check that the server is on and on the same network.',
                            ),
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
      'device' => (Symbols.smartphone_rounded, t('On device')),
      'ai' => (Symbols.dns_rounded, t('By AI')),
      _ => (Symbols.block_rounded, t('Off')),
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
                    tooltip: t('Back'),
                    onPressed: () => Navigator.pop(context),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          t('Translation'),
                          style: GoogleFonts.instrumentSerif(
                            fontSize: 32,
                            height: 1.1,
                          ),
                        ),
                        Text(
                          t('English → {language} · novels', {
                            'language': t(languageName(_to)),
                          }),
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
                      Kicker(t('PREVIEW')),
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
                      Text(
                        t('ORIGINAL · ENGLISH'),
                        style: small(palette.muted),
                      ),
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
                        Text(
                          t('TRANSLATION · {language}', {
                            'language': t(languageName(_to)).toUpperCase(),
                          }),
                          style: small(accentText),
                        ),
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
            GroupTitle(t('MODE')),
            _card(
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(6),
                    child: SegBar(
                      [t('Off'), t('On device'), t('By AI')],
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
                        'device' => t(
                          'Offline translation, done on the phone itself.',
                        ),
                        'ai' => t(
                          'Uses a server compatible with the OpenAI API that you set up.',
                        ),
                        _ => t('Chapters show only in the English original.'),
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
            if (_mode != 'off') ...[
              GroupTitle(t('LANGUAGE')),
              GroupCard(
                children: [
                  SettingRow(
                    Symbols.language_rounded,
                    t('Translate to'),
                    value: t(languageName(_to)),
                    onTap: _pickLanguage,
                  ),
                ],
              ),
            ],
            if (_mode == 'device')
              _In(key: const ValueKey('device'), child: _deviceSection()),
            if (_mode == 'ai')
              _In(key: const ValueKey('ai'), child: _aiSection()),
            GroupTitle(t('AUTOMATIC')),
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
                            Text(
                              t('Translate automatically'),
                              style: const TextStyle(fontSize: 15),
                            ),
                            Text(
                              off
                                  ? t('Pick a mode first')
                                  : t('When opening and downloading chapters'),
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
            if (_auto && !off)
              GroupCard(
                children: [
                  SettingRow(
                    Symbols.fast_forward_rounded,
                    t('Translate ahead'),
                    value: _aheadLabel(_ahead),
                    onTap: _pickAhead,
                  ),
                ],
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
                  Expanded(
                    child: Text(
                      t(
                        'By AI, the chapter text is sent to the server you set up. On device, nothing leaves the phone.',
                      ),
                      style: const TextStyle(fontSize: 13, height: 1.5),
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
