import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:html/parser.dart' as html;
import 'package:image/image.dart' as img;
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'l10n.dart';
import 'script_source.dart';
import 'shell.dart' show shellTab;
import 'source.dart';
import 'sources.dart';
import 'theme.dart';

Uint8List? _decodeIcon(Uint8List bytes) {
  final icon = img.IcoDecoder(maxPixels: 512 * 512).decode(bytes, frame: 0);
  return icon == null ? null : img.encodePng(icon);
}

// Keep the lookup within the source's approved sites. Only the start of
// the document is needed for the icon links, even on a large home page.
Future<Uint8List?> _declaredIcon(Source source, List<String> origins) async {
  final base = Uri.parse('${origins.first}/');
  final page = await source.cover(base.toString());
  if (page == null || page.isEmpty) return null;
  final prefix = utf8.decode(
    Uint8List.sublistView(page, 0, page.length.clamp(0, 32768)),
    allowMalformed: true,
  );
  final head = html.parse(prefix.split('</head>').first).head;
  if (head == null) return null;
  for (final link in head.querySelectorAll('link[rel][href]')) {
    final rel = link.attributes['rel']!.toLowerCase().split(RegExp(r'\s+'));
    if (!rel.contains('icon') && !rel.contains('apple-touch-icon')) continue;
    final url = base.resolve(link.attributes['href']!.trim());
    if (url.scheme != 'https' ||
        url.host.isEmpty ||
        url.userInfo.isNotEmpty ||
        !origins.contains(url.origin) ||
        url == base ||
        url.path.endsWith('.svg')) {
      continue;
    }
    return source.cover(url.toString());
  }
  return null;
}

Future<Uint8List?> _favicon(Source source) async {
  if (source is! LinkSource) return null;
  final origins = (source as LinkSource).origins;
  if (origins.isEmpty) return null;
  try {
    var bytes = await source.cover('${origins.first}/favicon.ico');
    if (bytes == null || bytes.length < 4 || bytes.first == 0x3c) {
      bytes = await _declaredIcon(source, origins);
    }
    if (bytes == null || bytes.length < 4 || bytes.length > 512 * 1024) {
      return null;
    }
    if (bytes[0] == 0 && bytes[1] == 0 && bytes[2] == 1 && bytes[3] == 0) {
      return await compute(_decodeIcon, bytes);
    }
    return bytes;
  } on Object {
    // A missing or malformed icon should never block browsing.
    return null;
  }
}

String _initials(String name) {
  final words = name
      .replaceAllMapped(RegExp(r'([a-z])([A-Z])'), (m) => '${m[1]} ${m[2]}')
      .split(RegExp(r'[\s._-]+'))
      .where((s) => s.isNotEmpty);
  return words
      .take(2)
      .map((word) => word.characters.first)
      .join()
      .toUpperCase();
}

class SourceTile extends StatefulWidget {
  final Source source;
  final VoidCallback onTap;
  const SourceTile({super.key, required this.source, required this.onTap});

  @override
  State<SourceTile> createState() => _SourceTileState();
}

class _SourceTileState extends State<SourceTile> {
  Future<Uint8List?>? _icon;

  @override
  Widget build(BuildContext context) {
    final source = widget.source;
    final language = source.lang.toUpperCase();
    final name = source.name.replaceFirst(
      RegExp(' · ${RegExp.escape(language)}\$'),
      '',
    );
    final type = readsPages(source.id) ? t('Manga') : t('Novel');
    final color = HSLColor.fromAHSL(
      1,
      (source.id.hashCode % 360).toDouble(),
      .62,
      palette.light ? .36 : .76,
    ).toColor();
    final fallback = Text(
      _initials(name),
      style: TextStyle(color: color, fontSize: 18, fontWeight: FontWeight.w700),
    );
    final metadata = Text(
      '$type · $language',
      style: TextStyle(color: shokoSoft),
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(18, 0, 18, 10),
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: palette.ink(.06)),
        ),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          onTap: widget.onTap,
          contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          leading: ExcludeSemantics(
            child: Container(
              width: 50,
              height: 50,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: color.withValues(alpha: .13),
                borderRadius: BorderRadius.circular(14),
              ),
              child: ValueListenableBuilder<int>(
                valueListenable: shellTab,
                builder: (_, tab, child) {
                  // Shell builds the hidden tabs at startup too.
                  if (tab == 2) _icon ??= _favicon(source);
                  return FutureBuilder<Uint8List?>(
                    future: _icon,
                    builder: (_, snapshot) {
                      final data = snapshot.data;
                      if (data == null) return fallback;
                      return Image.memory(
                        data,
                        width: 32,
                        height: 32,
                        cacheWidth: 96,
                        errorBuilder: (_, _, _) => fallback,
                      );
                    },
                  );
                },
              ),
            ),
          ),
          title: Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          subtitle: source is ScriptSource
              ? ValueListenableBuilder<bool>(
                  valueListenable: source.needsVerification,
                  builder: (_, blocked, child) => !blocked
                      ? metadata
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            metadata,
                            Row(
                              children: [
                                Icon(
                                  Symbols.warning_rounded,
                                  size: 16,
                                  color: accentText,
                                ),
                                const SizedBox(width: 5),
                                Flexible(
                                  child: Text(
                                    t('Verification required'),
                                    style: TextStyle(
                                      color: accentText,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                )
              : metadata,
          trailing: Icon(Symbols.chevron_right_rounded, color: shokoDim),
        ),
      ),
    );
  }
}
