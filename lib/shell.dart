import 'dart:ui';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'explore_page.dart';
import 'downloads_page.dart';
import 'home_page.dart';
import 'library_page.dart';
import 'profile_page.dart';
import 'theme.dart';

/// Incrementado sempre que a biblioteca muda (novel adicionada, removida,
/// backup restaurado), para as abas recarregarem.
final libraryChanged = ValueNotifier<int>(0);

/// Aba atual; as telas trocam de aba escrevendo aqui (ex.: "Ver tudo").
final shellTab = ValueNotifier<int>(1);

const _tabs = [
  (Symbols.home_rounded, 'Início'),
  (Symbols.book_5_rounded, 'Biblioteca'),
  (Symbols.explore_rounded, 'Explorar'),
  (Symbols.download_rounded, 'Downloads'),
  (Symbols.person_rounded, 'Perfil'),
];

/// Casca do app: as cinco abas e o seletor flutuante no centro inferior.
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
  }

  @override
  void dispose() {
    shellTab.removeListener(_onTab);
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
            children: [
              HomePage(),
              LibraryPage(),
              ExplorePage(),
              DownloadsPage(),
              ProfilePage(),
            ],
          ),
          // Esmaece o conteúdo atrás do seletor.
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
                    stops: [0, .3, 1],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 30,
            child: Center(
              child: _Selector(index: _tab, onTap: (i) => shellTab.value = i),
            ),
          ),
        ],
      ),
    );
  }
}

class _Selector extends StatelessWidget {
  final int index;
  final ValueChanged<int> onTap;
  const _Selector({required this.index, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.all(Radius.circular(32)),
        boxShadow: [
          BoxShadow(
            color: Color(0x99000000),
            blurRadius: 34,
            offset: Offset(0, 14),
            spreadRadius: -8,
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(32),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
          child: Container(
            padding: EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: palette.pill,
              borderRadius: BorderRadius.circular(32),
              border: Border.all(color: palette.ink(.09)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (i, (icon, label)) in _tabs.indexed)
                  Padding(
                    padding: EdgeInsets.only(left: i == 0 ? 0 : 2),
                    child: Semantics(
                      button: true,
                      selected: i == index,
                      label: label,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => onTap(i),
                        child: AnimatedContainer(
                          duration: Duration(milliseconds: 300),
                          curve: Curves.easeOutCubic,
                          height: 50,
                          constraints: BoxConstraints(minWidth: 50),
                          padding: i == index
                              ? EdgeInsets.only(left: 14, right: 18)
                              : EdgeInsets.zero,
                          decoration: BoxDecoration(
                            color: i == index
                                ? scheme.primary
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(25),
                          ),
                          child: AnimatedSize(
                            duration: Duration(milliseconds: 300),
                            curve: Curves.easeOutCubic,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  icon,
                                  fill: i == index ? 1 : 0,
                                  color: i == index
                                      ? scheme.onPrimary
                                      : (palette.light
                                            ? palette.muted
                                            : shokoSoft),
                                ),
                                if (i == index) ...[
                                  SizedBox(width: 6),
                                  ExcludeSemantics(
                                    child: Text(
                                      label,
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                        color: scheme.onPrimary,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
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
      ),
    );
  }
}
