import 'dart:async';
import 'dart:ui';

import 'package:flutter/physics.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'checker.dart' show DownloadStatus, downloadStatus;
import 'downloads_page.dart';
import 'explore_page.dart';
import 'home_page.dart';
import 'library_page.dart';
import 'profile_page.dart';
import 'theme.dart';

/// Incrementado sempre que a biblioteca muda (novel adicionada, removida,
/// backup restaurado), para as abas recarregarem.
final libraryChanged = ValueNotifier<int>(0);

/// Aba atual; as telas trocam de aba escrevendo aqui (ex.: "Ver tudo").
final shellTab = ValueNotifier<int>(1);

/// Esconde a ilha (a biblioteca mostra a barra de ações da seleção no lugar).
final islandHidden = ValueNotifier<bool>(false);

/// Barra que ocupa o lugar da ilha (a de ações da seleção, na biblioteca).
/// Fica aqui, e não dentro da tela, para ser desenhada por cima da faixa que
/// esmaece o conteúdo; dentro da tela ela ficaria escurecida junto.
final islandBar = ValueNotifier<Widget?>(null);

const _tabs = [
  (Symbols.home_rounded, 'Início'),
  (Symbols.book_5_rounded, 'Biblioteca'),
  (Symbols.explore_rounded, 'Explorar'),
  (Symbols.download_rounded, 'Downloads'),
  (Symbols.person_rounded, 'Perfil'),
];

/// Casca do app: as cinco abas e a ilha flutuante no centro inferior.
class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int get _tab => shellTab.value;

  void _onTab() => setState(() {});

  @override
  void initState() {
    super.initState();
    shellTab.addListener(_onTab);
    islandHidden.addListener(_onTab);
    islandBar.addListener(_onTab);
  }

  @override
  void dispose() {
    shellTab.removeListener(_onTab);
    islandHidden.removeListener(_onTab);
    islandBar.removeListener(_onTab);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bg = Theme.of(context).scaffoldBackgroundColor;
    return Scaffold(
      body: Stack(
        children: [
          IndexedStack(
            index: _tab,
            children: const [
              HomePage(),
              LibraryPage(),
              ExplorePage(),
              DownloadsPage(),
              ProfilePage(),
            ],
          ),
          // Esmaece o conteúdo atrás da ilha.
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 150,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [bg, bg, bg.withValues(alpha: 0)],
                    stops: const [0, .3, 1],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 30,
            child: IgnorePointer(
              ignoring: islandHidden.value,
              child: AnimatedOpacity(
                opacity: islandHidden.value ? 0 : 1,
                duration: const Duration(milliseconds: 200),
                child: Center(
                  child: _Island(index: _tab, onTap: (i) => shellTab.value = i),
                ),
              ),
            ),
          ),
          if (islandBar.value != null)
            Positioned(
              left: 16,
              right: 16,
              bottom: 30,
              child: islandBar.value!,
            ),
        ],
      ),
    );
  }
}

// Molas do guia (seção 6): a da navegação e a da ilha mudando de forma.
const _navSpring = SpringDescription(mass: 1, stiffness: 128, damping: 16.7);
const _boxSpring = SpringDescription(mass: 1, stiffness: 143, damping: 14.8);

/// Medidas da ilha em modo navegação: item ativo = 62 + largura do nome.
const _itemSize = 50.0, _itemGap = 2.0, _activeExtra = 62.0;

/// A ilha ("Shoko Ilha", variação 1h): a pílula desliza com leve estica — a
/// borda da frente sai 50 ms antes —, o nome antigo some desfocando e o novo
/// surge nítido, tudo na mesma mola. Durante um download, a ilha muda de
/// forma e mostra o progresso; um toque devolve a navegação.
class _Island extends StatefulWidget {
  final int index;
  final ValueChanged<int> onTap;
  const _Island({required this.index, required this.onTap});

  @override
  State<_Island> createState() => _IslandState();
}

class _IslandState extends State<_Island> with TickerProviderStateMixin {
  late final _lead = AnimationController.unbounded(vsync: this, value: 1);
  late final _trail = AnimationController.unbounded(vsync: this, value: 1);
  late final _box = AnimationController.unbounded(
    vsync: this,
  ); // 0 = navegação, 1 = download
  Timer? _trailDelay;
  bool _movingRight = true, _pressed = false, _dismissed = false;
  // Geometria de onde a animação parte: larguras dos itens e bordas da pílula.
  List<double>? _fromWidths;
  double _fromLeft = 0, _fromRight = 0;
  List<double> _labelWidths = const [];

  @override
  void initState() {
    super.initState();
    downloadStatus.addListener(_onDownload);
  }

  @override
  void dispose() {
    downloadStatus.removeListener(_onDownload);
    _trailDelay?.cancel();
    _lead.dispose();
    _trail.dispose();
    _box.dispose();
    super.dispose();
  }

  bool get _reduced => MediaQuery.disableAnimationsOf(context);

  void _onDownload() {
    final downloading = downloadStatus.value != null;
    if (!downloading) _dismissed = false;
    _runBox(downloading && !_dismissed ? 1 : 0);
    if (mounted) setState(() {});
  }

  void _runBox(double target) {
    if (_reduced) {
      _box.value = target;
    } else {
      _box.animateWith(SpringSimulation(_boxSpring, _box.value, target, 0));
    }
  }

  List<double> _widths(int active) => [
    for (var i = 0; i < _tabs.length; i++)
      i == active ? _activeExtra + _labelWidths[i] : _itemSize,
  ];

  static double _x(List<double> widths, int i) => [
    for (var k = 0; k < i; k++) widths[k] + _itemGap,
  ].fold(0.0, (a, b) => a + b);

  /// Larguras e bordas da pílula neste instante, entre a origem e o destino.
  ({List<double> widths, double left, double right}) _now(int active) {
    final to = _widths(active);
    final from = _fromWidths ?? to;
    final toLeft = _x(to, active), toRight = toLeft + to[active];
    final widths = [
      for (var i = 0; i < to.length; i++)
        lerpDouble(from[i], to[i], _lead.value)!,
    ];
    final leftT = (_movingRight ? _trail : _lead).value,
        rightT = (_movingRight ? _lead : _trail).value;
    return (
      widths: widths,
      left: lerpDouble(
        _fromWidths == null ? toLeft : _fromLeft,
        toLeft,
        leftT,
      )!,
      right: lerpDouble(
        _fromWidths == null ? toRight : _fromRight,
        toRight,
        rightT,
      )!,
    );
  }

  @override
  void didUpdateWidget(_Island old) {
    super.didUpdateWidget(old);
    if (old.index == widget.index || _labelWidths.isEmpty) return;
    // Parte de onde a ilha está agora, mesmo no meio de outra troca.
    final now = _now(old.index);
    _fromWidths = now.widths;
    _fromLeft = now.left;
    _fromRight = now.right;
    _movingRight = widget.index > old.index;
    _trailDelay?.cancel();
    if (_reduced) {
      _lead.value = 1;
      _trail.value = 1;
      return;
    }
    _lead.animateWith(SpringSimulation(_navSpring, 0, 1, 0));
    _trail.value = 0;
    _trailDelay = Timer(const Duration(milliseconds: 50), () {
      if (mounted) _trail.animateWith(SpringSimulation(_navSpring, 0, 1, 0));
    });
  }

  /// A camada de navegação e a largura que ela ocupa agora.
  (Widget, double) _nav(ColorScheme scheme) {
    const labelStyle = TextStyle(fontSize: 14, fontWeight: FontWeight.w600);
    final scaler = MediaQuery.textScalerOf(context);
    final family = DefaultTextStyle.of(context).style;
    _labelWidths = [
      for (final (_, label) in _tabs)
        (TextPainter(
          text: TextSpan(text: label, style: family.merge(labelStyle)),
          textDirection: TextDirection.ltr,
          textScaler: scaler,
        )..layout()).width.ceilToDouble(),
    ];
    final idle = palette.light ? palette.muted : shokoSoft;
    final now = _now(widget.index);
    final inner =
        now.widths.fold(0.0, (a, b) => a + b) + _itemGap * (_tabs.length - 1);
    // A mola passa do alvo; a pílula nunca sai da ilha: as bordas param nas dela.
    final pillLeft = now.left.clamp(0.0, inner);
    final pillRight = now.right.clamp(pillLeft, inner);
    final layer = SizedBox(
      width: inner,
      height: _itemSize,
      child: Stack(
        children: [
          Positioned(
            left: pillLeft,
            width: pillRight - pillLeft,
            top: 0,
            height: _itemSize,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: scheme.primary,
                borderRadius: BorderRadius.circular(25),
              ),
            ),
          ),
          Row(
            children: [
              for (final (i, (icon, label)) in _tabs.indexed) ...[
                if (i > 0) const SizedBox(width: _itemGap),
                () {
                  final w = now.widths[i];
                  // 0 = só o ícone, 1 = nome todo à mostra.
                  final t =
                      ((w - _itemSize) /
                              (_activeExtra + _labelWidths[i] - _itemSize))
                          .clamp(0.0, 1.0);
                  final color = Color.lerp(idle, scheme.onPrimary, t)!;
                  return Semantics(
                    button: true,
                    selected: i == widget.index,
                    label: label,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => widget.onTap(i),
                      child: SizedBox(
                        width: w,
                        height: _itemSize,
                        child: ClipRect(
                          child: OverflowBox(
                            alignment: Alignment.centerLeft,
                            minWidth: 0,
                            maxWidth: double.infinity,
                            child: ExcludeSemantics(
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  // Solto, o ícone fica no centro dos 50; ativo, 16 de cada lado.
                                  SizedBox(width: 13 + 3 * t),
                                  Icon(
                                    icon,
                                    fill: t > .5 ? 1 : 0,
                                    color: color,
                                  ),
                                  const SizedBox(width: 6),
                                  if (t > 0)
                                    Opacity(
                                      opacity: t,
                                      child: ImageFiltered(
                                        imageFilter: ImageFilter.blur(
                                          sigmaX: 4 * (1 - t),
                                          sigmaY: 4 * (1 - t),
                                        ),
                                        child: Transform.scale(
                                          scale: .8 + .2 * t,
                                          alignment: Alignment.centerLeft,
                                          child: Text(
                                            label,
                                            style: labelStyle.copyWith(
                                              color: color,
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
                      ),
                    ),
                  );
                }(),
              ],
            ],
          ),
        ],
      ),
    );
    return (layer, inner);
  }

  Widget _download(DownloadStatus? status) {
    final done = status?.done ?? 0, total = status?.total ?? 0;
    return Padding(
      padding: const EdgeInsets.only(left: 10, right: 16),
      child: Row(
        children: [
          SizedBox(
            width: 36,
            height: 36,
            child: Stack(
              alignment: Alignment.center,
              children: [
                CircularProgressIndicator(
                  value: total == 0 ? null : done / total,
                  strokeWidth: 4,
                  backgroundColor: palette.ink(.15),
                  color: accent,
                ),
                Icon(Symbols.download_rounded, size: 16, color: palette.fg),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Baixando ${done + 1 > total ? total : done + 1} de $total',
                  maxLines: 1,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  status?.title ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: palette.muted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Uma camada da ilha: some desfocando e encolhendo para .88.
  Widget _layer(double visible, Widget child) => IgnorePointer(
    ignoring: visible < .5,
    child: Opacity(
      opacity: visible.clamp(0.0, 1.0),
      child: ImageFiltered(
        imageFilter: ImageFilter.blur(
          sigmaX: 8 * (1 - visible).clamp(0.0, 1.0),
          sigmaY: 8 * (1 - visible).clamp(0.0, 1.0),
        ),
        child: Transform.scale(
          scale: .88 + .12 * visible.clamp(0.0, 1.2),
          child: child,
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AnimatedBuilder(
      animation: Listenable.merge([_lead, _trail, _box]),
      builder: (context, _) {
        final (nav, navInner) = _nav(scheme);
        final navWidth = navInner + 14;
        final b = _box.value;
        final width = lerpDouble(navWidth, 232, b)!.clamp(120.0, 400.0);
        final height = lerpDouble(64, 58, b)!;
        return Listener(
          onPointerDown: (_) => setState(() => _pressed = true),
          onPointerUp: (_) => setState(() => _pressed = false),
          onPointerCancel: (_) => setState(() => _pressed = false),
          child: AnimatedScale(
            scale: _pressed ? .97 : 1,
            duration: const Duration(milliseconds: 120),
            child: GestureDetector(
              // Em modo download, um toque devolve a navegação.
              onTap: b > .5
                  ? () {
                      _dismissed = true;
                      _runBox(0);
                    }
                  : null,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(height / 2),
                  boxShadow: [
                    BoxShadow(
                      color: palette.light
                          ? const Color(0x401F1B17)
                          : const Color(0x99000000),
                      blurRadius: 34,
                      offset: const Offset(0, 14),
                      spreadRadius: palette.light ? -10 : -8,
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(height / 2),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                    child: Container(
                      width: width,
                      height: height,
                      decoration: BoxDecoration(
                        color: palette.pill,
                        borderRadius: BorderRadius.circular(height / 2),
                        border: Border.all(color: palette.ink(.09)),
                      ),
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          // A navegação não encolhe com a caixa: é cortada por ela.
                          _layer(
                            1 - b,
                            OverflowBox(
                              minWidth: 0,
                              maxWidth: double.infinity,
                              child: nav,
                            ),
                          ),
                          if (b > .01)
                            Positioned.fill(
                              child: _layer(b, _download(downloadStatus.value)),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
