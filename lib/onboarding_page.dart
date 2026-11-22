import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'main.dart' show db;
import 'backup_page.dart';
import 'theme.dart';
import 'translator.dart';

const onboardedKey = 'onboarded';

/// Tela 01, reduzida ao que o app faz hoje: a apresentação e as preferências
/// de leitura de novels. Os passos de tipos, gêneros e direção do mangá do
/// design não teriam efeito nenhum ainda.
class OnboardingPage extends StatefulWidget {
  /// Só para rever: percorre as telas sem gravar nenhuma escolha.
  final bool preview;

  /// Passo em que a tela abre (0 boas-vindas, 1 preferências); usado para
  /// desenhar cada passo na conferência visual.
  final int initialStep;
  const OnboardingPage({super.key, this.preview = false, this.initialStep = 0});

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage> {
  late int _step = widget.initialStep;
  int _theme = 2; // índice em readerPalettes; Escuro
  bool _translate = false;

  Future<void> _finish({bool skipped = false}) async {
    if (widget.preview) {
      if (mounted) Navigator.pop(context);
      return;
    }
    if (!skipped) {
      await db.setSetting(readerThemeKey, readerPalettes[_theme].label);
      if (_translate) {
        await db.setSetting(translatorKey, 'device');
        await db.setSetting(autoTranslateKey, '1');
      }
    }
    await db.setSetting(onboardedKey, '1');
    if (mounted) Navigator.pop(context);
  }

  Widget _hero() {
    // Colunas inclinadas de capas vazias, só como textura.
    final tones = [
      palette.selected,
      palette.surfaceHigh,
      palette.surface,
      accent.withValues(alpha: .35),
    ];
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned(
          top: -70,
          left: -80,
          right: -80,
          height: 640,
          child: ExcludeSemantics(
            child: Transform.rotate(
              angle: -.157,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final (c, offset) in const [
                    -40.0,
                    40.0,
                    -90.0,
                    10.0,
                  ].indexed)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Transform.translate(
                        offset: Offset(0, offset),
                        // A parede de capas é mais alta que a tela de propósito:
                        // sem a OverflowBox o Flutter acusa estouro de layout.
                        child: SizedBox(
                          width: 118,
                          child: OverflowBox(
                            alignment: Alignment.topCenter,
                            minHeight: 0,
                            maxHeight: double.infinity,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (var i = 0; i < 4; i++)
                                  Container(
                                    width: 118,
                                    height: 174,
                                    margin: const EdgeInsets.only(bottom: 12),
                                    decoration: BoxDecoration(
                                      color: tones[(c + i) % tones.length],
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                palette.bg.withValues(alpha: .6),
                palette.bg.withValues(alpha: 0),
                palette.bg.withValues(alpha: .25),
                palette.bg,
              ],
              stops: const [0, .16, .4, .64],
            ),
          ),
        ),
      ],
    );
  }

  /// Marca, título e frase da primeira tela. Fica na mesma coluna do botão
  /// (ver build): assim nunca encosta nele, com qualquer barra de gestos ou
  /// tamanho de letra.
  Widget _heroText() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text.rich(
        TextSpan(
          text: 'shoko',
          children: [
            TextSpan(
              text: '.',
              style: TextStyle(color: accent),
            ),
          ],
        ),
        style: GoogleFonts.instrumentSerif(fontSize: 24, height: 1),
      ),
      const SizedBox(height: 16),
      Text.rich(
        const TextSpan(
          text: 'Toda leitura,\n',
          children: [
            TextSpan(
              text: 'num só lugar.',
              style: TextStyle(fontStyle: FontStyle.italic),
            ),
          ],
        ),
        // Altura 1.0: com menos, a perna do "g" encosta na frase de baixo.
        style: GoogleFonts.instrumentSerif(fontSize: 50, height: 1),
      ),
      const SizedBox(height: 16),
      Text(
        'Suas novels com aviso de capítulo novo, tradução e leitura sem internet.',
        style: TextStyle(fontSize: 15.5, height: 1.5, color: palette.muted),
      ),
    ],
  );

  Widget _preferences() => SafeArea(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 6, 14, 0),
          child: Row(
            children: [
              IconButton(
                icon: const Icon(Symbols.arrow_back_rounded),
                tooltip: 'Voltar',
                onPressed: () => setState(() => _step = 0),
              ),
              const SizedBox(width: 10),
              // Dois passos (boas-vindas e preferências), os dois já percorridos aqui.
              for (var i = 0; i < 2; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(
                  child: Container(
                    height: 4,
                    decoration: BoxDecoration(
                      color: accent,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              ],
              TextButton(
                style: TextButton.styleFrom(foregroundColor: palette.muted),
                onPressed: () => _finish(skipped: true),
                child: const Text('Pular'),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 130),
            children: [
              Text(
                'Como você\nprefere ler?',
                style: GoogleFonts.instrumentSerif(fontSize: 38, height: 1),
              ),
              const SizedBox(height: 10),
              Text(
                'Padrões iniciais — tudo muda depois no leitor e em Perfil.',
                style: TextStyle(
                  fontSize: 14.5,
                  height: 1.5,
                  color: palette.muted,
                ),
              ),
              const SizedBox(height: 22),
              const Kicker('TEMA DE LEITURA'),
              const SizedBox(height: 10),
              Row(
                children: [
                  for (final (i, t) in readerPalettes.indexed) ...[
                    if (i > 0) const SizedBox(width: 10),
                    Expanded(
                      child: Semantics(
                        button: true,
                        selected: i == _theme,
                        label: 'Tema ${t.label}',
                        child: Press(
                          child: GestureDetector(
                            onTap: () => setState(() => _theme = i),
                            child: Container(
                              height: 66,
                              decoration: BoxDecoration(
                                color: t.bg,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: i == _theme
                                      ? accent
                                      : palette.ink(.12),
                                  width: i == _theme ? 2 : 1,
                                ),
                              ),
                              child: ExcludeSemantics(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(
                                      'Aa',
                                      style: GoogleFonts.instrumentSerif(
                                        fontSize: 24,
                                        height: 1,
                                        color: t.fg,
                                      ),
                                    ),
                                    const SizedBox(height: 1),
                                    Text(
                                      t.label,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                        color: t.fg,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 26),
              const Kicker('NOVELS'),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.fromLTRB(12, 12, 16, 12),
                decoration: BoxDecoration(
                  color: palette.surface,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: palette.surfaceHigh,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Symbols.translate_rounded),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Traduzir automaticamente',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Para português (Brasil)',
                            style: TextStyle(
                              fontSize: 13,
                              color: palette.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    ShokoSwitch(
                      value: _translate,
                      onChanged: (v) => setState(() => _translate = v),
                    ),
                  ],
                ),
              ),
              if (_translate)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
                  child: Text(
                    'Usa o tradutor do aparelho, que baixa o idioma (cerca de 30 MB) na primeira tradução. '
                    'Dá para trocar por uma IA em Perfil.',
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.45,
                      color: palette.muted,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && _step > 0) setState(() => _step = 0);
    },
    child: Scaffold(
      body: Stack(
        children: [
          Positioned.fill(child: _step == 0 ? _hero() : _preferences()),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              padding: EdgeInsets.fromLTRB(
                24,
                _step == 0 ? 48 : 28,
                24,
                (_step == 0 ? 12 : 34) + MediaQuery.paddingOf(context).bottom,
              ),
              // Degradê: a lista de preferências some por baixo do botão.
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [
                    palette.bg,
                    palette.bg,
                    palette.bg.withValues(alpha: 0),
                  ],
                  // Na primeira tela o degradê cobre também o texto.
                  stops: [0, _step == 0 ? .86 : .72, 1],
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_step == 0) ...[_heroText(), const SizedBox(height: 28)],
                  FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(56),
                      textStyle: uiText(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    onPressed: () =>
                        _step == 0 ? setState(() => _step = 1) : _finish(),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(_step == 0 ? 'Começar' : 'Entrar no Shoko'),
                        const SizedBox(width: 8),
                        const Icon(Symbols.arrow_forward_rounded, size: 20),
                      ],
                    ),
                  ),
                  if (_step == 0)
                    TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size.fromHeight(46),
                        foregroundColor: shokoSoft,
                        textStyle: uiText(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => const BackupPage(),
                        ),
                      ),
                      child: const Text('Restaurar um backup'),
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
