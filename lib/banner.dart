import 'dart:async';
import 'dart:ui';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:material_ui/material_ui.dart';

import 'checker.dart' show newChapterAlertsOn, notifyIfAllowed;
import 'db.dart';
import 'l10n.dart';
import 'library_page.dart' show coverImage;
import 'main.dart' show db, navigatorKey, openNovel;
import 'theme.dart';

/// No network right now. The screens show only what is downloaded (screen 22).
final offline = ValueNotifier<bool>(false);

StreamSubscription<List<ConnectivityResult>>? _connectivity;

Future<void> checkConnectivity() async {
  final result = await Connectivity().checkConnectivity();
  offline.value = result.every((r) => r == ConnectivityResult.none);
}

void watchConnectivity() {
  checkConnectivity();
  _connectivity ??= Connectivity().onConnectivityChanged.listen(
    (result) =>
        offline.value = result.every((r) => r == ConnectivityResult.none),
  );
}

OverlayEntry? _banner;
Timer? _bannerTimer;

void _dismissBanner() {
  _bannerTimer?.cancel();
  _banner?.remove();
  _banner = null;
}

/// New chapters found with the app open (screen 16): shows the banner at the
/// top instead of the system notification. One at a time: news that comes
/// while one shows, or outside the foreground, goes to the system
/// notification. Muted novels and alerts turned off show nothing.
Future<void> announceNew(NovelRow novel, int count) async {
  final overlay = navigatorKey.currentState?.overlay;
  final foreground =
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  if (overlay == null || !foreground || _banner != null) {
    return notifyIfAllowed(db, novel, count);
  }
  if (!await newChapterAlertsOn(db, novel)) return;
  // The newest chapter gives the banner's title ("Novel · Ch. N").
  final latest = await db.latestChapter(novel.id);
  if (_banner != null) return notifyIfAllowed(db, novel, count);
  _banner = OverlayEntry(
    builder: (_) =>
        _NewChaptersBanner(novel: novel, count: count, latest: latest),
  );
  overlay.insert(_banner!);
  _bannerTimer = Timer(const Duration(seconds: 5), _dismissBanner);
}

class _NewChaptersBanner extends StatefulWidget {
  final NovelRow novel;
  final int count;
  final ChapterRow? latest;
  const _NewChaptersBanner({
    required this.novel,
    required this.count,
    this.latest,
  });

  @override
  State<_NewChaptersBanner> createState() => _NewChaptersBannerState();
}

class _NewChaptersBannerState extends State<_NewChaptersBanner> {
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _shown = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final n = widget.novel;
    return Positioned(
      top: MediaQuery.paddingOf(context).top + 4,
      left: 10,
      right: 10,
      child: AnimatedSlide(
        // Comes down with a slight overshoot (guide: 400 ms, easeOutBack).
        offset: _shown || reduced ? Offset.zero : const Offset(0, -1.4),
        duration: const Duration(milliseconds: 400),
        curve: Curves.easeOutBack,
        child: AnimatedOpacity(
          opacity: _shown ? 1 : 0,
          duration: Duration(milliseconds: reduced ? 150 : 300),
          child: Dismissible(
            key: const ValueKey('banner'),
            direction: DismissDirection.up,
            onDismissed: (_) => _dismissBanner(),
            child: Material(
              color: Colors.transparent,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(22),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
                    decoration: BoxDecoration(
                      color: palette.surfaceHigh.withValues(alpha: .94),
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(color: palette.ink(.08)),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0xB3000000),
                          blurRadius: 40,
                          offset: Offset(0, 18),
                          spreadRadius: -10,
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: SizedBox(
                                width: 40,
                                height: 56,
                                child: coverImage(
                                  n.coverUrl,
                                  n.cover,
                                  n.source,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    widget.count == 1
                                        ? t('NEW CHAPTER')
                                        : t('NEW CHAPTERS'),
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 1.05,
                                      color: accentText,
                                    ),
                                  ),
                                  Text(
                                    widget.latest == null
                                        ? n.title
                                        : t('{title} · Ch. {n}', {
                                            'title': n.title,
                                            'n': chapterNo(
                                              widget.latest!.ord,
                                              widget.latest!.title,
                                            ),
                                          }),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w600,
                                      color: palette.fg,
                                    ),
                                  ),
                                  Text(
                                    widget.latest == null
                                        ? (widget.count == 1
                                              ? t('1 new chapter')
                                              : t('{n} new chapters', {
                                                  'n': widget.count,
                                                }))
                                        : widget.count == 1
                                        ? widget.latest!.title
                                        : t('{n} new chapters · {title}', {
                                            'n': widget.count,
                                            'title': widget.latest!.title,
                                          }),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: palette.muted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            FilledButton(
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(0, 36),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                ),
                                textStyle: uiText(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              onPressed: () {
                                _dismissBanner();
                                openNovel(n.id);
                              },
                              child: Text(t('Read novel')),
                            ),
                            IconButton(
                              icon: Icon(
                                Icons.close_rounded,
                                size: 19,
                                color: palette.muted,
                              ),
                              tooltip: t('Dismiss'),
                              onPressed: _dismissBanner,
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Container(
                          width: 32,
                          height: 4,
                          decoration: BoxDecoration(
                            color: palette.ink(.22),
                            borderRadius: BorderRadius.circular(2),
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
      ),
    );
  }
}
