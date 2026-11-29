import 'dart:async';
import 'dart:ui';

import 'package:flutter/physics.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'checker.dart' show DownloadStatus, downloadStatus;
import 'downloads_page.dart';
import 'explore_page.dart';
import 'home_page.dart';
import 'l10n.dart';
import 'library_page.dart';
import 'profile_page.dart';
import 'theme.dart';

/// Incremented whenever the library changes (novel added, removed, backup
/// restored), so the tabs reload.
final libraryChanged = ValueNotifier<int>(0);

/// Current tab; screens switch tabs by writing here (e.g. "See all").
final shellTab = ValueNotifier<int>(1);

/// Hides the island (the library shows the selection action bar instead).
final islandHidden = ValueNotifier<bool>(false);

/// Bar that takes the island's place (the selection action bar, in the
/// library). It lives here, not inside the screen, so it is drawn on top of
/// the strip that fades the content; inside the screen it would be dimmed too.
final islandBar = ValueNotifier<Widget?>(null);

/// Where a floating button sits on the tabs: just above the island (30 from
/// the bottom, 64 high) with a gap.
const aboveIsland = 108.0;

/// Tells a screen that the page above it closed ([RouteAware.didPopNext]).
/// The reader replaces itself chapter after chapter, so whoever opened it
/// can't just wait for the page it pushed.
final pageRoutes = RouteObserver<PageRoute<dynamic>>();

const _tabs = [
  (Symbols.home_rounded, 'Home'),
  (Symbols.book_5_rounded, 'Library'),
  (Symbols.explore_rounded, 'Explore'),
  (Symbols.download_rounded, 'Downloads'),
  (Symbols.person_rounded, 'Profile'),
];

/// The app's shell: the five tabs and the floating island at bottom center.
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
          // Fades the content behind the island.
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

// The guide's springs (section 6): navigation's and the island changing shape.
const _navSpring = SpringDescription(mass: 1, stiffness: 128, damping: 16.7);
const _boxSpring = SpringDescription(mass: 1, stiffness: 143, damping: 14.8);

/// Where a swipe across the island goes from tab [at]: a swipe to the left
/// ([dx] pixels, at [velocity] px/s) goes to the next tab, to the right to the
/// previous one, one at a time. A short, slow movement stays where it is.
int swipeTab(int at, double dx, double velocity, int count) {
  final step = velocity.abs() > 300
      ? -velocity.sign.toInt()
      : dx.abs() > 32
      ? -dx.sign.toInt()
      : 0;
  return (at + step).clamp(0, count - 1);
}

/// The island's sizes in navigation mode: active item = 62 + name width.
const _itemSize = 50.0, _itemGap = 2.0, _activeExtra = 62.0;
const _labelStyle = TextStyle(fontSize: 14, fontWeight: FontWeight.w600);

/// The island ("Shoko Ilha", variation 1h): the pill slides with a slight
/// stretch — the leading edge leaves 50 ms earlier —, the old name blurs
/// away and the new one comes in sharp, all on the same spring. During a
/// download, the island changes shape and shows the progress; a tap brings
/// the navigation back.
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
  ); // 0 = navigation, 1 = download
  Timer? _trailDelay;
  bool _movingRight = true, _pressed = false, _dismissed = false;
  double _swiped = 0; // how far a swipe across the island has gone
  // Geometry the animation starts from: item widths and the pill's edges.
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

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Measured when the language, text size or font change, not on every
    // frame of a tab switch.
    Localizations.localeOf(context); // t() follows the app language
    final style = DefaultTextStyle.of(context).style.merge(_labelStyle);
    final scaler = MediaQuery.textScalerOf(context);
    _labelWidths = [
      for (final (_, label) in _tabs)
        () {
          final painter = TextPainter(
            text: TextSpan(text: t(label), style: style),
            textDirection: TextDirection.ltr,
            textScaler: scaler,
          )..layout();
          final width = painter.width.ceilToDouble();
          painter.dispose();
          return width;
        }(),
    ];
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

  /// The pill's widths and edges right now, between the origin and the target.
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
    // Starts from where the island is now, even in the middle of a switch.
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

  /// The navigation layer and the width it takes up now.
  (Widget, double) _nav(ColorScheme scheme) {
    final idle = palette.light ? palette.muted : shokoSoft;
    final now = _now(widget.index);
    final inner =
        now.widths.fold(0.0, (a, b) => a + b) + _itemGap * (_tabs.length - 1);
    // The spring overshoots; the pill never leaves the island: its edges stop
    // at the island's.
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
                  // 0 = icon only, 1 = whole name showing.
                  final f =
                      ((w - _itemSize) /
                              (_activeExtra + _labelWidths[i] - _itemSize))
                          .clamp(0.0, 1.0);
                  final color = Color.lerp(idle, scheme.onPrimary, f)!;
                  return Semantics(
                    button: true,
                    selected: i == widget.index,
                    label: t(label),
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
                                  // Inactive, the icon sits at the center of
                                  // the 50; active, 16 on each side.
                                  SizedBox(width: 13 + 3 * f),
                                  Icon(
                                    icon,
                                    fill: f > .5 ? 1 : 0,
                                    color: color,
                                  ),
                                  const SizedBox(width: 6),
                                  if (f > 0)
                                    Opacity(
                                      opacity: f,
                                      child: ImageFiltered(
                                        // Only while the name comes in: a
                                        // blur of 0 still costs a layer on
                                        // every frame.
                                        enabled: f < 1,
                                        imageFilter: ImageFilter.blur(
                                          sigmaX: 4 * (1 - f),
                                          sigmaY: 4 * (1 - f),
                                        ),
                                        child: Transform.scale(
                                          scale: .8 + .2 * f,
                                          alignment: Alignment.centerLeft,
                                          child: Text(
                                            t(label),
                                            style: _labelStyle.copyWith(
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
                  t('Downloading {n} of {total}', {
                    'n': done + 1 > total ? total : done + 1,
                    'total': total,
                  }),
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

  /// A layer of the island: fades out blurring and shrinking to .88.
  Widget _layer(double visible, Widget child) => IgnorePointer(
    ignoring: visible < .5,
    child: Opacity(
      opacity: visible.clamp(0.0, 1.0),
      child: ImageFiltered(
        // Only while it fades: at rest a blur of 0 still costs a layer on
        // every frame.
        enabled: visible < 1,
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
              // In download mode, a tap brings the navigation back.
              onTap: b > .5
                  ? () {
                      _dismissed = true;
                      _runBox(0);
                    }
                  : null,
              // A swipe across it goes to the next or the previous tab.
              onHorizontalDragStart: b > .5 ? null : (_) => _swiped = 0,
              onHorizontalDragUpdate: b > .5
                  ? null
                  : (d) => _swiped += d.delta.dx,
              onHorizontalDragEnd: b > .5
                  ? null
                  : (d) {
                      final to = swipeTab(
                        widget.index,
                        _swiped,
                        d.primaryVelocity ?? 0,
                        _tabs.length,
                      );
                      if (to == widget.index) return;
                      HapticFeedback.selectionClick();
                      widget.onTap(to);
                    },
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
                          // Navigation doesn't shrink with the box: it's clipped.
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
