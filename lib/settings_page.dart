import 'package:flutter/foundation.dart';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:webview_flutter/webview_flutter.dart' show WebViewCookieManager;

import 'about_page.dart';
import 'appearance_page.dart';
import 'backup_page.dart';
import 'browser_client.dart';
import 'session.dart';
import 'sources.dart' show loadSources;
import 'checker.dart' show runBackgroundCheckNow, scheduleDaily;
import 'content_page.dart';
import 'db.dart';
import 'downloads_page.dart' show formatBytes;
import 'gaps.dart';
import 'history_page.dart';
import 'reading_stats.dart';
import 'book_import.dart';
import 'l10n.dart';
import 'language_page.dart';
import 'lock.dart';
import 'main.dart' show db;
import 'notifications_page.dart';
import 'onboarding_page.dart';
import 'page_images.dart' show pageImages;
import 'privacy_page.dart';
import 'settings_pages.dart';
import 'settings_widgets.dart';
import 'sources_page.dart';
import 'shell.dart' show libraryChanged, shellTab;
import 'shelves.dart';
import 'storage_page.dart';
import 'theme.dart';
import 'translation_settings.dart';
import 'translator.dart' show translatorKey, writeAiKey;
import 'webdav_backup.dart' show WebDavConfig;

/// An index row: without [page], the row shows as "COMING SOON".
typedef _Entry = (
  String group,
  IconData icon,
  String label,
  String sub,
  Widget Function()? page,
);

/// Screen 42: index of all settings; each row leads to its screen.
class SettingsPage extends StatefulWidget {
  /// With [header], the screen is the Profile tab: the header in place of the
  /// title, no back button, and space at the bottom for the navigation island.
  final Widget? header;
  const SettingsPage({super.key, this.header});

  @override
  State<SettingsPage> createState() => _SettingsState();
}

class _SettingsState extends State<SettingsPage> {
  String _query = '', _backup = t('Never done'), _storage = '', _version = '';
  int _shelves = defaultShelves.length;
  String _translator = t('Off');
  String _sources = t('None installed');

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final shelves = await loadShelves(db);
    final size = await db.fileSize();
    final last = int.tryParse(await db.getSetting(lastBackupKey) ?? '');
    final info = await PackageInfo.fromPlatform();
    final translator = await db.getSetting(translatorKey);
    final added = (await db.sources()).length;
    if (!mounted) return;
    setState(() {
      _translator = switch (translator) {
        'device' => t('On device'),
        'ai' => t('By AI'),
        _ => t('Off'),
      };
      _shelves = shelves.length;
      _sources = added == 0
          ? t('None installed')
          : added == 1
          ? t('1 added')
          : t('{n} added', {'n': added});
      _storage = formatBytes(size);
      _version = 'v${info.version}';
      _backup = t('Never done');
      if (last != null) {
        final days = DateTime.now()
            .difference(DateTime.fromMillisecondsSinceEpoch(last))
            .inDays;
        _backup = days == 0
            ? t('Last: today')
            : days == 1
            ? t('Last: 1 day ago')
            : t('Last: {n} days ago', {'n': days});
      }
    });
  }

  List<_Entry> get _entries => [
    (
      'GENERAL',
      Symbols.palette_rounded,
      'Appearance',
      t('Theme, text size, accent color, icon'),
      () => const AppearancePage(),
    ),
    (
      'GENERAL',
      Symbols.language_rounded,
      'App language',
      appLang == 'pt' ? 'Português (Brasil)' : 'English',
      () => const LanguagePage(),
    ),
    (
      'GENERAL',
      Symbols.notifications_rounded,
      'Notifications',
      t('What, when and for which novels'),
      () => const NotificationsPage(),
    ),
    (
      'READING',
      Symbols.auto_stories_rounded,
      'Manga reader',
      t('Direction, taps, image'),
      () => const MangaReaderSettingsPage(),
    ),
    (
      'READING',
      Symbols.menu_book_rounded,
      'Novel reader',
      t('Theme, text, translation'),
      () => const NovelReaderSettingsPage(),
    ),
    (
      'READING',
      Symbols.translate_rounded,
      'Translation',
      _translator,
      () => const TranslationPage(),
    ),
    (
      'LIBRARY',
      Symbols.book_5_rounded,
      'Library',
      t('Updating and display'),
      () => const LibrarySettingsPage(),
    ),
    (
      'LIBRARY',
      Symbols.label_rounded,
      'Categories',
      t('{n} categories', {'n': _shelves}),
      () => const CategoriesPage(),
    ),
    (
      'LIBRARY',
      Symbols.download_rounded,
      'Downloads',
      t('Wi-Fi and automatic'),
      () => const DownloadSettingsPage(),
    ),
    (
      'LIBRARY',
      Symbols.extension_rounded,
      'Sources',
      _sources,
      () => const SourcesPage(),
    ),
    (
      'CONTENT AND PRIVACY',
      Symbols.tune_rounded,
      'Content and filters',
      t('Reading languages'),
      () => const ContentPage(),
    ),
    (
      'CONTENT AND PRIVACY',
      Symbols.lock_rounded,
      'Privacy and lock',
      t('PIN, hidden categories'),
      () => const PrivacyPage(),
    ),
    (
      'DATA',
      Symbols.backup_rounded,
      'Backup and restore',
      _backup,
      () => const BackupPage(),
    ),
    (
      'DATA',
      Symbols.storage_rounded,
      'Storage',
      _storage,
      () => const StoragePage(),
    ),
    (
      'DATA',
      Symbols.build_rounded,
      'Advanced',
      t('Logs, browser, reset'),
      () => const AdvancedPage(),
    ),
    (
      'OTHER',
      Symbols.sync_alt_rounded,
      'Tracking',
      'MyAnimeList, AniList',
      null,
    ),
    (
      'OTHER',
      Symbols.info_rounded,
      'About Shoko',
      _version,
      () => const AboutPage(),
    ),
  ];

  /// The order and groups the rows appear in. What doesn't exist yet
  /// ("coming soon") is left out: a row that opens nothing just takes up space.
  static const _layout = {
    'READING': ['Novel reader', 'Manga reader', 'Translation'],
    'LIBRARY': [
      'Library',
      'Import a book',
      'Categories',
      'Downloads',
      'Sources',
      'Content and filters',
    ],
    'APP': ['Appearance', 'App language', 'Notifications', 'Privacy and lock'],
    'YOUR DATA': [
      'History',
      'Reading statistics',
      'Backup and restore',
      'Storage',
      'Advanced',
    ],
    '': ['About Shoko'],
  };

  List<_Entry> get _arranged {
    final all = {
      for (final e in [
        ..._entries,
        (
          '',
          Symbols.upload_file_rounded,
          'Import a book',
          'EPUB · TXT · CBZ',
          () => const BookImportPage(),
        ),
        (
          '',
          Symbols.bar_chart_rounded,
          'Reading statistics',
          t('Reading activity and most read books'),
          () => const ReadingStatsPage(),
        ),
        (
          '',
          Symbols.history_rounded,
          'History',
          t('What you read, by day'),
          () => const HistoryPage(),
        ),
      ])
        e.$3: e,
    };
    return [
      for (final group in _layout.entries)
        for (final label in group.value)
          if (all[label] case final e? when e.$5 != null)
            (group.key, e.$2, e.$3, e.$4, e.$5),
    ];
  }

  Widget _row(_Entry e) {
    final (_, icon, key, sub, page) = e;
    final label = t(key);
    if (page != null) {
      return SettingRow(
        icon,
        label,
        subtitle: sub.isEmpty ? null : sub,
        onTap: () async {
          await Navigator.push(
            context,
            MaterialPageRoute<void>(builder: (_) => page()),
          );
          await _load();
        },
      );
    }
    return Semantics(
      label: t('{label}, coming soon', {'label': label}),
      child: ExcludeSemantics(
        child: Opacity(
          opacity: .55,
          child: Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.fromLTRB(16, 8, 14, 8),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: palette.ink(.05))),
            ),
            child: Row(
              children: [
                Icon(icon, color: shokoSoft),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(label, style: const TextStyle(fontSize: 15)),
                      Text(
                        sub,
                        style: TextStyle(fontSize: 12.5, color: palette.muted),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: .14),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    t('COMING SOON'),
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      letterSpacing: .8,
                      color: accentText,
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

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final entries = _arranged;
    final found = entries
        .where((e) => '${t(e.$3)} ${e.$4}'.toLowerCase().contains(q))
        .toList();
    final groups = <String>[];
    for (final e in entries) {
      if (!groups.contains(e.$1)) groups.add(e.$1);
    }
    final embedded = widget.header != null;
    final body = SafeArea(
      bottom: !embedded,
      child: ListView(
        padding: EdgeInsets.only(bottom: embedded ? 130 : 44),
        children: [
          widget.header ?? PageHeader(t('Settings'), size: 32),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: TextField(
              onChanged: (v) => setState(() => _query = v),
              textInputAction: TextInputAction.search,
              style: const TextStyle(fontSize: 14.5),
              decoration: InputDecoration(
                hintText: t('Search settings'),
                hintStyle: TextStyle(fontSize: 14.5, color: shokoDim),
                prefixIcon: Padding(
                  padding: const EdgeInsets.only(left: 16, right: 10),
                  child: Icon(
                    Symbols.search_rounded,
                    size: 20,
                    color: shokoDim,
                  ),
                ),
                prefixIconConstraints: const BoxConstraints(),
                filled: true,
                fillColor: palette.surface,
                isDense: true,
                // 46 tall, as in the design: the text line plus 14 above and below.
                constraints: const BoxConstraints.tightFor(height: 46),
                contentPadding: const EdgeInsets.symmetric(vertical: 14),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(23),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          if (q.isNotEmpty) ...[
            const SizedBox(height: 16),
            if (found.isEmpty)
              Padding(
                padding: const EdgeInsets.all(22),
                child: Text(
                  t('No setting with that name.'),
                  style: TextStyle(fontSize: 13.5, color: palette.muted),
                ),
              )
            else
              GroupCard(children: found.map(_row).toList()),
          ] else
            for (final g in groups) ...[
              // Unnamed group ("About", at the end): just the spacing.
              if (g.isEmpty) const SizedBox(height: 24) else GroupTitle(t(g)),
              GroupCard(
                children: entries.where((e) => e.$1 == g).map(_row).toList(),
              ),
            ],
        ],
      ),
    );
    return embedded ? body : Scaffold(body: body);
  }
}

/// Screen 49: tools and danger zone.
class AdvancedPage extends StatefulWidget {
  const AdvancedPage({super.key});

  @override
  State<AdvancedPage> createState() => _AdvancedState();
}

class _AdvancedState extends State<AdvancedPage> {
  int _novels = 0, _errorsToday = 0;
  bool _scanning = false;

  /// Chosen User-Agent (empty = the device's) and the device default.
  String _userAgent = '', _defaultUa = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final novels = await db.novels();
    final now = DateTime.now();
    final errors = await db.errorsSince(DateTime(now.year, now.month, now.day));
    final ua = await customUserAgent(db);
    if (_defaultUa.isEmpty) _defaultUa = await deviceUserAgent();
    if (!mounted) return;
    setState(() {
      _novels = novels.length;
      _errorsToday = errors;
      _userAgent = ua;
    });
  }

  /// Browser the app announces to sites (User-Agent of the internal WebView).
  Future<void> _editUserAgent() async {
    // With no custom choice, shows the default in use to view and edit.
    final text = TextEditingController(
      text: _userAgent.isEmpty ? _defaultUa : _userAgent,
    );
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(t('Announced browser')),
        content: TextField(
          controller: text,
          autofocus: true,
          maxLines: 4,
          decoration: InputDecoration(
            labelText: 'User-Agent',
            helperText: t('Empty = back to the device default'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(t('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(t('Save')),
          ),
        ],
      ),
    );
    var ua = text.text.trim();
    text.dispose();
    if (ok != true) return;
    // Same as the default isn't customizing: it keeps following the device.
    if (ua == _defaultUa) ua = '';
    if (ua == _userAgent) return;
    await setCustomUserAgent(db, ua);
    await loadSources(db); // script sources use the same browser
    await _load();
  }

  void _say(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  /// Looks for numbering jumps in every novel and notes them in the logs.
  Future<void> _scanGaps() async {
    if (_scanning) return;
    setState(() => _scanning = true);
    var gaps = 0, works = 0;
    for (final n in await db.novels()) {
      final found = findGaps(
        await db.chapterTitles(n.id, from: 0, limit: null),
      );
      if (found.isEmpty) continue;
      works++;
      gaps += found.length;
      for (final g in found) {
        await db.addLog(
          logWarning,
          t('Gaps'),
          t('{title}: chapters {from}–{to} are missing', {
            'title': n.title,
            'from': g.from,
            'to': g.to,
          }),
        );
      }
    }
    if (!mounted) return;
    setState(() => _scanning = false);
    _say(
      gaps == 0
          ? t('No gaps found')
          : gaps == 1
          ? t('1 gap in 1 novel — see the logs')
          : works == 1
          ? t('{gaps} gaps in 1 novel — see the logs', {'gaps': gaps})
          : t('{gaps} gaps in {works} novels — see the logs', {
              'gaps': gaps,
              'works': works,
            }),
    );
  }

  Future<void> _exportDiagnostic() async {
    final info = await PackageInfo.fromPlatform();
    final logs = await db.logs();
    final text = [
      'Shoko ${info.version}+${info.buildNumber}',
      t('Novels: {n} · database: {size}', {
        'n': _novels,
        'size': formatBytes(await db.fileSize()),
      }),
      t('Theme: {theme} · accent: {accent}', {
        'theme': appThemeId,
        'accent': accentName,
      }),
      '',
      for (final l in logs)
        '${l.at.toIso8601String()} ${storedLabel(l.level)} ${l.source}: ${l.message}',
    ].join('\n');
    // System share sheet, with the .txt (copy in Downloads/Shoko).
    final ok = await saveToDownloads(
      'shoko-diagnostics.txt',
      utf8.encode(text),
      mime: 'text/plain',
      share: true,
    );
    if (!ok) _say(t("Couldn't prepare the file"));
  }

  Future<void> _resetSettings() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(t('Reset settings?')),
        content: Text(
          t(
            'Theme, reader, downloads and notifications go back to their defaults. Library, progress, categories and PIN stay as they are.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(t('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(t('Reset')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final platform = MediaQuery.platformBrightnessOf(context);
    await db.resetSettings();
    applyAppearance(theme: 'dark', accentLabel: 'Coral', platform: platform);
    applyTextSize(null);
    await scheduleDaily(db, changed: true);
    libraryChanged.value++;
    _say(t('Settings reset'));
  }

  Future<void> _wipe() async {
    final platform = MediaQuery.platformBrightnessOf(context);
    await db.wipe();
    // The deleted sources leave Search and Explore now, not on the next start;
    // the sites' cookies and the manga pages they sent go too.
    await loadSources(db);
    await WebViewCookieManager().clearCookies();
    await pageImages.sweep(now: DateTime(9999));
    await clearPin();
    await WebDavConfig.forget();
    await writeAiKey('');
    anonymous.value = false;
    hiddenUnlocked.value = false;
    applyAppearance(theme: 'dark', accentLabel: 'Coral', platform: platform);
    applyTextSize(null);
    await scheduleDaily(db, changed: true);
    libraryChanged.value++;
    shellTab.value = 0;
    if (!mounted) return;
    // Back to the start: the intro on top of the empty home screen.
    final nav = Navigator.of(context)..popUntil((r) => r.isFirst);
    await nav.push(
      MaterialPageRoute<void>(builder: (_) => const OnboardingPage()),
    );
  }

  /// Confirmation sheet for "Delete all data".
  Future<void> _askWipe() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      sheetAnimationStyle: shokoSheetMotion,
      backgroundColor: palette.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Icon(
                  Symbols.warning_rounded,
                  size: 30,
                  color: shokoDanger,
                ),
              ),
              Text(
                t('Delete everything from this device?'),
                style: GoogleFonts.instrumentSerif(fontSize: 28, height: 1.05),
              ),
              Text(
                t(
                  "This can't be undone. If you want to keep anything, make a backup first.",
                ),
                style: TextStyle(
                  fontSize: 14,
                  height: 1.5,
                  color: palette.muted,
                ),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                  backgroundColor: shokoDanger,
                  foregroundColor: palette.light ? Colors.white : shokoOnAccent,
                  textStyle: uiText(fontSize: 15, fontWeight: FontWeight.w600),
                ),
                onPressed: () => Navigator.pop(ctx, 'wipe'),
                child: Text(t('Delete everything')),
              ),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                  foregroundColor: palette.fg,
                  side: BorderSide(color: palette.ink(.22)),
                  textStyle: uiText(fontSize: 15, fontWeight: FontWeight.w600),
                ),
                onPressed: () => Navigator.pop(ctx, 'backup'),
                child: Text(t('Back up first')),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (choice == 'wipe') {
      await _wipe();
    } else if (choice == 'backup') {
      await Navigator.push(
        context,
        MaterialPageRoute<void>(builder: (_) => const BackupPage()),
      );
    }
  }

  Widget _row(
    IconData icon,
    String label,
    String sub, {
    VoidCallback? onTap,
    Widget? trailing,
    bool danger = false,
    bool strong = false,
  }) => InkWell(
    onTap: onTap,
    child: Container(
      constraints: const BoxConstraints(minHeight: 56),
      padding: const EdgeInsets.fromLTRB(16, 8, 14, 8),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: palette.ink(.05))),
      ),
      child: Row(
        children: [
          Icon(icon, color: danger ? shokoDanger : shokoSoft),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 15,
                    color: strong ? shokoDanger : null,
                    fontWeight: strong ? FontWeight.w600 : null,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  sub,
                  style: TextStyle(fontSize: 12.5, color: palette.muted),
                ),
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.only(bottom: 44),
        children: [
          PageHeader(t('Advanced'), size: 32),
          GroupTitle(t('TOOLS')),
          GroupCard(
            children: [
              _row(
                Symbols.manage_search_rounded,
                t('Look for gaps in everything'),
                _novels == 1 ? t('1 novel') : t('{n} novels', {'n': _novels}),
                onTap: _scanGaps,
                trailing: Container(
                  height: 34,
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(17),
                    border: Border.all(color: palette.ink(.2)),
                  ),
                  child: Text(
                    _scanning ? t('Running…') : t('Run'),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: accentText,
                    ),
                  ),
                ),
              ),
              _row(
                Symbols.cloud_sync_rounded,
                t('Test the background check'),
                t('Runs now, like the daily one; the result goes to the logs'),
                onTap: () async {
                  await runBackgroundCheckNow();
                  _say(t('Check requested — see the logs in a minute'));
                },
              ),
              SettingRow(
                Symbols.public_rounded,
                t('Announced browser'),
                subtitle: _userAgent.isEmpty
                    ? (_defaultUa.isEmpty ? null : _defaultUa)
                    : _userAgent,
                value: _userAgent.isEmpty ? t('Default') : t('Custom'),
                onTap: _editUserAgent,
              ),
              SettingRow(
                Symbols.receipt_long_rounded,
                t('Error logs'),
                value: t('{n} today', {'n': _errorsToday}),
                onTap: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute<void>(builder: (_) => const LogsPage()),
                  );
                  await _load();
                },
              ),
              _row(
                Symbols.waving_hand_rounded,
                t('See the introduction again'),
                t("The welcome screens; doesn't change any setting"),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const OnboardingPage(preview: true),
                  ),
                ),
              ),
              _row(
                Symbols.ios_share_rounded,
                t('Export diagnostics'),
                t('Opens the system share sheet'),
                onTap: _exportDiagnostic,
              ),
            ],
          ),
          GroupTitle(t('DANGER ZONE')),
          GroupCard(
            children: [
              _row(
                Symbols.settings_backup_restore_rounded,
                t('Reset settings'),
                t('Keeps library and progress'),
                danger: true,
                onTap: _resetSettings,
              ),
              _row(
                Symbols.delete_forever_rounded,
                t('Delete all data'),
                t('Library, progress, downloads and settings'),
                danger: true,
                strong: true,
                onTap: _askWipe,
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

/// Screen 50: error logs, with a filter by level.
class LogsPage extends StatefulWidget {
  const LogsPage({super.key});

  @override
  State<LogsPage> createState() => _LogsState();
}

class _LogsState extends State<LogsPage> {
  List<LogRow> _logs = [];
  int _filter = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final logs = await db.logs(
      level: const [null, logError, logWarning][_filter],
    );
    if (mounted) setState(() => _logs = logs);
  }

  String _time(DateTime at) {
    String two(int n) => n.toString().padLeft(2, '0');
    final clock = '${two(at.hour)}:${two(at.minute)}';
    final now = DateTime.now();
    final days = DateTime(
      now.year,
      now.month,
      now.day,
    ).difference(DateTime(at.year, at.month, at.day)).inDays;
    return days == 0
        ? clock
        : days == 1
        ? t('yesterday {clock}', {'clock': clock})
        : '${two(at.day)}/${two(at.month)} $clock';
  }

  String get _text => _logs
      .map(
        (l) =>
            '${_time(l.at)} ${storedLabel(l.level)} ${l.source}: ${l.message}',
      )
      .join('\n');

  void _say(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  (Color, Color) _colors(String level) => switch (level) {
    logError => (shokoDanger.withValues(alpha: .14), shokoDanger),
    logWarning => (
      const Color(0xFFE8AA4E).withValues(alpha: .14),
      palette.light ? const Color(0xFF8A5A00) : const Color(0xFFE8AA4E),
    ),
    _ => (palette.ink(.08), palette.muted),
  };

  @override
  Widget build(BuildContext context) {
    const mono = TextStyle(fontFamily: 'monospace');
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            PageHeader(
              t('Error logs'),
              size: 32,
              actions: [
                IconButton(
                  icon: const Icon(Symbols.delete_sweep_rounded),
                  tooltip: t('Clear logs'),
                  onPressed: () async {
                    await db.clearLogs();
                    await _load();
                  },
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: SegBar(
                [t('Everything'), t('Errors'), t('Warnings')],
                _filter,
                (i) {
                  _filter = i;
                  _load();
                },
                track: palette.surface,
              ),
            ),
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(
                    child: _logs.isEmpty
                        ? Center(
                            child: Text(
                              t('No logs here.'),
                              style: TextStyle(
                                fontSize: 13.5,
                                color: palette.muted,
                              ),
                            ),
                          )
                        : ListView.builder(
                            padding: const EdgeInsets.only(top: 8, bottom: 130),
                            itemCount: _logs.length,
                            itemBuilder: (_, i) {
                              final l = _logs[i];
                              final (bg, fg) = _colors(l.level);
                              return Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 22,
                                  vertical: 12,
                                ),
                                decoration: BoxDecoration(
                                  border: Border(
                                    bottom: BorderSide(color: palette.ink(.06)),
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  spacing: 5,
                                  children: [
                                    Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 3,
                                          ),
                                          decoration: BoxDecoration(
                                            color: bg,
                                            borderRadius: BorderRadius.circular(
                                              5,
                                            ),
                                          ),
                                          child: Text(
                                            storedLabel(l.level),
                                            style: mono.copyWith(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w700,
                                              letterSpacing: .6,
                                              color: fg,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            l.source,
                                            style: const TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                        Text(
                                          _time(l.at),
                                          style: mono.copyWith(
                                            fontSize: 11.5,
                                            color: shokoDim,
                                          ),
                                        ),
                                      ],
                                    ),
                                    Text(
                                      l.message,
                                      style: mono.copyWith(
                                        fontSize: 12.5,
                                        height: 1.5,
                                        color: shokoSoft,
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(18, 24, 18, 14),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          colors: [
                            palette.bg,
                            palette.bg,
                            palette.bg.withValues(alpha: 0),
                          ],
                          stops: const [0, .72, 1],
                        ),
                      ),
                      child: Row(
                        spacing: 10,
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size.fromHeight(52),
                                foregroundColor: palette.fg,
                                side: BorderSide(color: palette.ink(.22)),
                                textStyle: uiText(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              icon: const Icon(
                                Symbols.content_copy_rounded,
                                size: 19,
                              ),
                              label: Text(t('Copy')),
                              onPressed: _logs.isEmpty
                                  ? null
                                  : () async {
                                      await Clipboard.setData(
                                        ClipboardData(text: _text),
                                      );
                                      _say(t('Logs copied'));
                                    },
                            ),
                          ),
                          Expanded(
                            child: FilledButton.icon(
                              style: FilledButton.styleFrom(
                                minimumSize: const Size.fromHeight(52),
                                backgroundColor: accent,
                                foregroundColor: shokoOnAccent,
                                textStyle: uiText(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              icon: const Icon(
                                Symbols.ios_share_rounded,
                                size: 19,
                              ),
                              label: Text(t('Share')),
                              onPressed: _logs.isEmpty
                                  ? null
                                  : () async {
                                      final ok = await saveToDownloads(
                                        'shoko-logs.txt',
                                        utf8.encode(_text),
                                        mime: 'text/plain',
                                        share: true,
                                      );
                                      if (!ok) {
                                        _say(t("Couldn't prepare the file"));
                                      }
                                    },
                            ),
                          ),
                        ],
                      ),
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

/// Screen 51: change the PIN in three steps (current, new, confirmation).
class ChangePinPage extends StatefulWidget {
  const ChangePinPage({super.key});

  @override
  State<ChangePinPage> createState() => _ChangePinState();
}

class _ChangePinState extends State<ChangePinPage> {
  static const _titles = [
    'Enter the current PIN',
    'Choose the new PIN',
    'Confirm the new PIN',
    'PIN changed',
  ];
  static const _subs = [
    "To confirm it's you",
    '4 numbers',
    'Enter it again',
    'In effect from now on',
  ];
  int _step = 0;
  String _input = '', _new = '';
  String? _error;

  Future<void> _press(String digit) async {
    if (_step > 2 || _input.length >= 4) return;
    setState(() {
      _input += digit;
      _error = null;
    });
    if (_input.length < 4) return;
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (!mounted) return;
    final typed = _input;
    String? error;
    var step = _step;
    if (step == 0) {
      typed == await readPin() ? step = 1 : error = t('Wrong PIN');
    } else if (step == 1) {
      _new = typed;
      step = 2;
    } else if (typed == _new) {
      await writePin(typed);
      step = 3;
    } else {
      step = 1;
      error = t("The PINs don't match — choose again");
    }
    if (error != null) HapticFeedback.vibrate();
    if (!mounted) return;
    setState(() {
      _step = step;
      _input = '';
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final done = _step == 3;
    final tone = done ? shokoSuccess : accent;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            PageHeader(t('Change PIN'), size: 32),
            const SizedBox(height: 34),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: 6,
              children: [
                for (var i = 0; i < 3; i++)
                  Container(
                    width: 34,
                    height: 4,
                    decoration: BoxDecoration(
                      color: i <= (_step > 2 ? 2 : _step)
                          ? accent
                          : palette.ink(.15),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 26),
            Semantics(
              liveRegion: true,
              child: Text(
                t(_titles[_step]),
                style: GoogleFonts.instrumentSerif(
                  fontSize: 30,
                  height: 1.1,
                  color: done ? shokoSuccess : null,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _error ?? t(_subs[_step]),
              style: TextStyle(
                fontSize: 13.5,
                color: _error != null ? shokoDanger : palette.muted,
              ),
            ),
            const SizedBox(height: 22),
            Semantics(
              label: t('{n} of 4 digits', {'n': _input.length}),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                spacing: 18,
                children: [
                  for (var i = 0; i < 4; i++)
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      width: 14,
                      height: 14,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: done || i < _input.length
                            ? tone
                            : Colors.transparent,
                        border: Border.all(
                          width: 1.5,
                          color: done || i < _input.length
                              ? tone
                              : palette.ink(.35),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (!done) ...[
              const SizedBox(height: 40),
              SizedBox(
                width: 76 * 3 + 26 * 2,
                child: Wrap(
                  spacing: 26,
                  runSpacing: 16,
                  children: [
                    for (final k in const [
                      '1',
                      '2',
                      '3',
                      '4',
                      '5',
                      '6',
                      '7',
                      '8',
                      '9',
                      '',
                      '0',
                      'del',
                    ])
                      SizedBox(
                        width: 76,
                        height: 76,
                        child: k.isEmpty
                            ? null
                            : Material(
                                color: k == 'del'
                                    ? Colors.transparent
                                    : palette.surface,
                                shape: const CircleBorder(),
                                clipBehavior: Clip.antiAlias,
                                child: InkWell(
                                  onTap: k == 'del'
                                      ? () => setState(
                                          () => _input = _input.isEmpty
                                              ? ''
                                              : _input.substring(
                                                  0,
                                                  _input.length - 1,
                                                ),
                                        )
                                      : () => _press(k),
                                  child: Center(
                                    child: k == 'del'
                                        ? Icon(
                                            Symbols.backspace_rounded,
                                            size: 26,
                                            color: shokoSoft,
                                            semanticLabel: t('Delete'),
                                          )
                                        : Text(
                                            k,
                                            style: const TextStyle(
                                              fontSize: 30,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                  ),
                                ),
                              ),
                      ),
                  ],
                ),
              ),
            ] else ...[
              const SizedBox(height: 50),
              Icon(
                Symbols.check_circle_rounded,
                size: 56,
                fill: 1,
                color: shokoSuccess,
              ),
              const SizedBox(height: 18),
              FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 26),
                  backgroundColor: accent,
                  foregroundColor: shokoOnAccent,
                  textStyle: uiText(fontSize: 15, fontWeight: FontWeight.w600),
                ),
                onPressed: () => Navigator.pop(context),
                child: Text(t('Done')),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Screen 52: a legal document; the same template serves Terms and Privacy.
class LegalPage extends StatelessWidget {
  final String title;
  final List<(String, String)> sections;
  const LegalPage(this.title, this.sections, {super.key});

  static const terms = [
    (
      '1. What Shoko is',
      'A reader for novels (and, in the future, manga and webtoons). It shows novels from sources you add yourself.',
    ),
    (
      '2. Third-party content',
      'Shoko does not host or distribute works from external sources. Whoever adds a source is responsible for it and for the use they make of the content.',
    ),
    (
      '3. Your data',
      'For now everything stays on this device. We do not collect your library or your history.',
    ),
    (
      '4. Changes',
      'We will let you know inside the app when these terms change.',
    ),
  ];

  static const privacy = [
    (
      '1. What stays on the device',
      "Library, progress, history, downloaded chapters and settings stay in a local database. The PIN and the AI key stay in the system's secure storage.",
    ),
    (
      '2. What leaves the device',
      'Requests to the sources you added, to fetch novels and chapters. With AI translation on, the chapter text goes to the server you configured. Shoko contacts GitHub to check for app updates. You can turn off automatic checks in About.',
    ),
    (
      "3. What doesn't exist",
      'Accounts, ads, usage analytics and automatic error reports.',
    ),
    (
      '4. Deleting everything',
      'Profile → Advanced → Delete all data removes everything from this device.',
    ),
  ];

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Column(
        children: [
          PageHeader(title, size: 32),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(22, 6, 22, 40),
              children: [
                Text(
                  t('Version 1.0 · updated on Nov 22, 2026'),
                  style: TextStyle(fontSize: 12.5, color: palette.muted),
                ),
                Container(
                  margin: const EdgeInsets.only(top: 12),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: .12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    t(
                      'Sample draft — the final text needs to be reviewed by a lawyer.',
                    ),
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.45,
                      color: accentText,
                    ),
                  ),
                ),
                for (final (heading, body) in sections) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 22, bottom: 6),
                    child: Semantics(
                      header: true,
                      child: Text(
                        t(heading),
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  Text(
                    t(body),
                    style: TextStyle(
                      fontSize: 14.5,
                      height: 1.6,
                      color: shokoSoft,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

/// Setting with the last version whose release notes the user has seen.
const seenVersionKey = 'seen_version';

/// Screen 53: what's new in the version; opened from About, shown once after updating.
class WhatsNewPage extends StatelessWidget {
  const WhatsNewPage({super.key});

  /// (version, date, items), from newest to oldest.
  static const releases = [
    (
      '1.6.6',
      'Dec 28, 2026',
      [
        'Open a .shoko file from your file manager and review the backup before restoring it',
        'Shoko downloads updates over Wi-Fi and asks before installing',
      ],
    ),
    (
      '1.6.5',
      'Dec 27, 2026',
      [
        'Choose the size of the app text in Appearance; the text of the chapters keeps its own size, in the reader',
        'Restoring a backup applies its theme and text size right away',
      ],
    ),
    (
      '1.6.4',
      'Dec 27, 2026',
      [
        'Removing a title from the library keeps its page open, so you can go on reading, check for chapters or add it back',
        'A title removed during a check or a download gets no more notifications or downloads',
      ],
    ),
    (
      '1.6.3',
      'Dec 27, 2026',
      [
        'Manga strips wait for a page that is still loading and no longer jump to another part of the chapter',
        'Sort the library by "Recently updated" to see new chapters first',
      ],
    ),
    (
      '1.6.2',
      'Dec 15, 2026',
      ['Popular and Latest load more titles as you scroll'],
    ),
    (
      '1.6.1',
      'Dec 15, 2026',
      ['Early access chapters show as unavailable until the site releases them'],
    ),
    (
      '1.6.0',
      'Dec 12, 2026',
      [
        'Explore your weekly reading rhythm, monthly calendar and most read books',
      ],
    ),
    (
      '1.5.4',
      'Dec 12, 2026',
      ['Explore finds site icons listed on the home page, including MangaNato'],
    ),
    (
      '1.5.3',
      'Dec 12, 2026',
      ['Covers now load on MangaNato and other sites that require a referrer'],
    ),
    (
      '1.5.2',
      'Dec 12, 2026',
      ['See which sources need verification and open their sites from Explore'],
    ),
    (
      '1.5.1',
      'Dec 12, 2026',
      ['Tap a source in Explore to browse its catalog or search just that site'],
    ),
    (
      '1.5.0',
      'Dec 12, 2026',
      [
        'Listen in the background, set a sleep timer or search within a chapter',
        'Compare translations and keep a glossary for each book',
        'Import EPUB, TXT and CBZ files and see your reading statistics',
        'Back up your library and sync progress with an optional WebDAV folder',
        'Read manga in two-page spreads, adjust images and try text recognition',
      ],
    ),
    (
      '1.1.3',
      'Nov 29, 2026',
      [
        'The app lock can no longer be skipped by a notification or a shortcut, and wrong PINs make you wait',
        'Background checks reach the whole library, oldest checked first',
        'Reading aloud carries on into the next chapter',
        'Backups keep categories, read marks, bells, chapter progress and bookmarks',
        'The manga picture cache stays under 300 MB',
        'A source that hangs is stopped instead of draining the battery',
      ],
    ),
    (
      '1.1.2',
      'Nov 29, 2026',
      [
        'Chapters go by the number the site gives them: no more "Ch. 445 · Chapter 449"',
        'Webtoons in page mode fill the width instead of a thin strip',
        'Large system fonts no longer cut the Library and the Home cards',
        'Latest chapters shows what just came out, not everything unread',
        'One notice when checks stop, instead of one on every cover',
        'Clearer words: manga is called manga, unread is called unread',
      ],
    ),
    (
      '1.1.1',
      'Nov 29, 2026',
      ['Fixed: a novel page stayed black with missing-chapter detection on'],
    ),
    (
      '1.1.0',
      'Nov 29, 2026',
      [
        'Manga: chapters made of pictures, a reader in strip or pages, and downloads',
        'Sources are scripts you install; the app ships with none',
        'Reading progress per chapter, with the percentage in the list',
        'Novels with thousands of chapters open and scroll smoothly',
        'Read aloud: pick the voice and the speed',
        'Swipe the bottom bar to change tabs; a button back to the top of long lists',
        'Smoother scrolling everywhere',
      ],
    ),
    (
      '1.0.0',
      'Nov 22, 2026',
      [
        'All settings gathered on one screen, with search',
        'Novel reader defaults with a live preview',
        'Categories: create, reorder, rename and delete',
        'Alternative icons in Appearance',
        'Pausable download queue and “Download only on Wi-Fi”',
        'Error logs and tools in Advanced',
      ],
    ),
  ];

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Column(
        children: [
          PageHeader(t("What's new"), size: 32),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 40),
              children: [
                for (final (i, (version, date, items)) in releases.indexed)
                  Opacity(
                    opacity: i == 0 ? 1 : .75,
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: palette.surface,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Column(
                        spacing: 10,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.baseline,
                            textBaseline: TextBaseline.alphabetic,
                            children: [
                              Text(
                                version,
                                style: GoogleFonts.instrumentSerif(
                                  fontSize: 28,
                                  height: 1,
                                ),
                              ),
                              const SizedBox(width: 10),
                              if (i == 0)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: accent,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    t('CURRENT'),
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: .8,
                                      color: shokoOnAccent,
                                    ),
                                  ),
                                ),
                              const Spacer(),
                              Text(
                                t(date),
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: palette.muted,
                                ),
                              ),
                            ],
                          ),
                          for (final item in items)
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(
                                  Symbols.add_rounded,
                                  size: 18,
                                  color: i == 0 ? accentText : palette.muted,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    t(item),
                                    style: TextStyle(
                                      fontSize: 14,
                                      height: 1.45,
                                      color: palette.light
                                          ? palette.fg
                                          : const Color(0xFFE6DFD3),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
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

/// Open-source licenses in the screen 52 template: the LicenseRegistry list,
/// one package per row; tapping opens the text.
class LicensesPage extends StatefulWidget {
  const LicensesPage({super.key});

  @override
  State<LicensesPage> createState() => _LicensesState();
}

class _LicensesState extends State<LicensesPage> {
  Map<String, List<String>>? _byPackage; // package -> license texts

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final map = <String, List<String>>{};
    await for (final entry in LicenseRegistry.licenses) {
      final text = entry.paragraphs.map((p) => p.text).join('\n\n');
      for (final package in entry.packages) {
        map.putIfAbsent(package, () => []).add(text);
      }
    }
    if (mounted) {
      setState(
        () => _byPackage = Map.fromEntries(
          map.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final packages = _byPackage;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            PageHeader(t('Licenses'), size: 32),
            Expanded(
              child: packages == null
                  ? const Padding(
                      padding: EdgeInsets.fromLTRB(22, 18, 22, 0),
                      child: Column(children: [SkeletonRow(), SkeletonRow()]),
                    )
                  : ListView(
                      padding: const EdgeInsets.only(top: 6, bottom: 40),
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(22, 0, 22, 12),
                          child: Text(
                            t('{n} open-source packages are part of Shoko.', {
                              'n': packages.length,
                            }),
                            style: TextStyle(
                              fontSize: 12.5,
                              color: palette.muted,
                            ),
                          ),
                        ),
                        GroupCard(
                          children: [
                            for (final e in packages.entries)
                              SettingRow(
                                Symbols.code_rounded,
                                e.key,
                                subtitle: e.value.length == 1
                                    ? t('1 license')
                                    : t('{n} licenses', {'n': e.value.length}),
                                onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute<void>(
                                    builder: (_) =>
                                        _LicenseText(e.key, e.value),
                                  ),
                                ),
                              ),
                          ],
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

class _LicenseText extends StatelessWidget {
  final String package;
  final List<String> texts;
  const _LicenseText(this.package, this.texts);

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Column(
        children: [
          PageHeader(package, size: 32),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(22, 6, 22, 40),
              itemCount: texts.length,
              separatorBuilder: (_, _) =>
                  Divider(height: 36, color: palette.ink(.08)),
              itemBuilder: (_, i) => Text(
                texts[i],
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.5,
                  fontFamily: 'monospace',
                  color: shokoSoft,
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
