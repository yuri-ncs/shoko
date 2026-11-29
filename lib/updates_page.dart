import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'banner.dart';
import 'checker.dart';
import 'sources.dart' show sourceOrigin, sourceRegistry;
import 'db.dart';
import 'l10n.dart';
import 'library_page.dart' show coverImage;
import 'main.dart' show db;
import 'novel_page.dart';
import 'shell.dart' show libraryChanged;
import 'theme.dart';
import 'verify_page.dart';

/// Screen 33: updates the library showing progress, failures and what's new.
class UpdatesPage extends StatefulWidget {
  const UpdatesPage({super.key});

  @override
  State<UpdatesPage> createState() => _UpdatesPageState();
}

class _UpdatesPageState extends State<UpdatesPage> {
  bool _running = false;
  int _done = 0, _total = 0;
  CheckResult? _result;

  /// The source's name, if there is only one; otherwise, how many there are.
  String get _sourcesLabel {
    final all = sourceRegistry.all;
    return all.length == 1
        ? all.first.name
        : t('{n} sources', {'n': all.length});
  }

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    if (_running) return;
    setState(() {
      _running = true;
      _done = 0;
      _result = null;
    });
    final result = await checkAll(
      db,
      onNew: announceNew,
      onProgress: (done, total) {
        if (mounted) {
          setState(() {
            _done = done;
            _total = total;
          });
        }
      },
    );
    libraryChanged.value++;
    if (mounted) {
      setState(() {
        _running = false;
        _result = result;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = scheme.onSurfaceVariant;
    final result = _result;
    final added = result?.added ?? <NovelRow, int>{};
    final chapters = added.values.fold<int>(0, (a, b) => a + b);
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: EdgeInsets.only(bottom: 40),
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(6, 6, 8, 0),
              child: Row(
                children: [
                  IconButton(
                    icon: Icon(Symbols.arrow_back_rounded),
                    tooltip: t('Back'),
                    onPressed: () => Navigator.pop(context),
                  ),
                  Expanded(
                    child: Text(
                      t('Updates'),
                      style: GoogleFonts.instrumentSerif(
                        fontSize: 32,
                        height: 1.1,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: Icon(Symbols.refresh_rounded),
                    tooltip: t('Update now'),
                    onPressed: _running ? null : _run,
                  ),
                ],
              ),
            ),
            Container(
              margin: EdgeInsets.fromLTRB(16, 14, 16, 0),
              padding: EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: scheme.surfaceContainer,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _running
                        ? t('Checking {done} of {total} novels…', {
                            'done': _done,
                            'total': _total,
                          })
                        : _total == 0
                        ? t('No novels to check')
                        : t('Check finished'),
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  SizedBox(height: 12),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(
                      value: _total == 0
                          ? (_running ? null : 1)
                          : _done / _total,
                      minHeight: 6,
                      backgroundColor: palette.ink(.12),
                      color: scheme.primary,
                    ),
                  ),
                  SizedBox(height: 12),
                  Row(
                    children: [
                      Icon(
                        _running
                            ? Symbols.sync_rounded
                            : (result?.failed ?? 0) > 0
                            ? Symbols.error_rounded
                            : Symbols.check_circle_rounded,
                        fill: 1,
                        size: 18,
                        color: _running
                            ? muted
                            : (result?.failed ?? 0) > 0
                            ? scheme.primary
                            : shokoSuccess,
                      ),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _sourcesLabel,
                          style: TextStyle(fontSize: 13.5),
                        ),
                      ),
                      Text(
                        _running
                            ? t('checking')
                            : (result?.failed ?? 0) > 0
                            ? t('{n} failed', {'n': result!.failed})
                            : t('all good'),
                        style: TextStyle(fontSize: 12.5, color: muted),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (result != null && result.failed > 0)
              Container(
                margin: EdgeInsets.fromLTRB(16, 12, 16, 0),
                padding: EdgeInsets.fromLTRB(14, 12, 12, 12),
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: .12),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  children: [
                    Icon(Symbols.error_rounded, color: accentText),
                    SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            result.blocked
                                ? t('{name} asked for verification', {
                                    'name':
                                        sourceRegistry
                                            .byId(result.blockedSources.first)
                                            ?.name ??
                                        t('A source'),
                                  })
                                : t('{name} did not respond', {
                                    'name': sourceRegistry.all.length == 1
                                        ? _sourcesLabel
                                        : t('A source'),
                                  }),
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            result.failed == 1
                                ? t('1 novel was not updated')
                                : t('{n} novels were not updated', {
                                    'n': result.failed,
                                  }),
                            style: TextStyle(fontSize: 12.5, color: shokoSoft),
                          ),
                        ],
                      ),
                    ),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        minimumSize: Size(0, 36),
                        padding: EdgeInsets.symmetric(horizontal: 14),
                        textStyle: uiText(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      onPressed: () async {
                        if (!result.blocked ||
                            await verifySite(
                              context,
                              origin: sourceOrigin(result.blockedSources.first),
                            )) {
                          await _run();
                        }
                      },
                      child: Text(result.blocked ? t('Verify') : t('Retry')),
                    ),
                  ],
                ),
              ),
            if (result != null) ...[
              Padding(
                padding: EdgeInsets.fromLTRB(22, 24, 22, 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Kicker(t("WHAT'S NEW")),
                    Text(
                      added.isEmpty
                          ? t('nothing new')
                          : t('{chapters} in {novels}', {
                              'chapters': chapters == 1
                                  ? t('1 chapter')
                                  : t('{n} chapters', {'n': chapters}),
                              'novels': added.length == 1
                                  ? t('1 novel')
                                  : t('{n} novels', {'n': added.length}),
                            }),
                      style: TextStyle(fontSize: 12, color: shokoDim),
                    ),
                  ],
                ),
              ),
              for (final e in added.entries)
                InkWell(
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => NovelPage(novelId: e.key.id),
                    ),
                  ),
                  child: Container(
                    margin: EdgeInsets.symmetric(horizontal: 22),
                    padding: EdgeInsets.symmetric(vertical: 9),
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(color: palette.ink(.07)),
                      ),
                    ),
                    child: Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: SizedBox(
                            width: 40,
                            height: 56,
                            child: coverImage(
                              e.key.coverUrl,
                              e.key.cover,
                              e.key.source,
                            ),
                          ),
                        ),
                        SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                e.key.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              SizedBox(height: 2),
                              Text(
                                e.value == 1
                                    ? t('1 new chapter')
                                    : t('{n} new chapters', {'n': e.value}),
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: accentText,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Icon(
                          Symbols.chevron_right_rounded,
                          size: 20,
                          color: shokoFaint,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
            Padding(
              padding: EdgeInsets.fromLTRB(22, 20, 22, 0),
              child: Text(
                t(
                  'In the Library, pull down to update the category on screen. The automatic check runs on its own; the interval is in Settings → Library.',
                ),
                style: TextStyle(fontSize: 12.5, height: 1.5, color: shokoDim),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
