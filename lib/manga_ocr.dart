import 'dart:io';
import 'dart:typed_data';

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:material_ui/material_ui.dart';

import 'l10n.dart';
import 'manga_image.dart';
import 'theme.dart';
import 'translator.dart' show TranslateException;

/// Recognizes Latin-script dialogue on the device. Only text goes to the
/// selected translator. The recognizer gets a bounded PNG it can read from
/// either a downloaded chapter or an online image cache.
Future<String> recognizeMangaPage(Uint8List bytes) async {
  final picture = await prepareMangaImage(bytes, width: 1800, forOcr: true);
  if (picture == null) throw FormatException(t('Could not read this picture'));

  final directory = await Directory.systemTemp.createTemp('shoko-ocr-');
  TextRecognizer? recognizer;
  try {
    final file = await File('${directory.path}/page.png').writeAsBytes(picture);
    recognizer = TextRecognizer();
    final recognized = await recognizer.processImage(InputImage.fromFile(file));
    if (recognized.blocks.isEmpty) return recognized.text.trim();
    return recognized.blocks
        .map((block) => block.text.replaceAll(RegExp(r'\s+'), ' ').trim())
        .where((text) => text.isNotEmpty)
        .join('\n\n');
  } finally {
    try {
      await recognizer?.close();
    } finally {
      await directory.delete(recursive: true);
    }
  }
}

class MangaOcrSheet extends StatefulWidget {
  final int pageNumber;
  final Uint8List bytes;
  final Future<Future<String> Function(String)?> Function() translator;

  const MangaOcrSheet({
    super.key,
    required this.pageNumber,
    required this.bytes,
    required this.translator,
  });

  @override
  State<MangaOcrSheet> createState() => _MangaOcrSheetState();
}

class _MangaOcrSheetState extends State<MangaOcrSheet> {
  late Future<(String, String)> _result = _translate();

  Future<(String, String)> _translate() async {
    final translator = await widget.translator();
    if (translator == null) {
      throw TranslateException(
        t('Choose a translator in Profile → Translation first.'),
      );
    }
    if (!mounted) return ('', '');
    final original = await recognizeMangaPage(widget.bytes);
    if (!mounted || original.isEmpty) return (original, '');
    return (original, await translator(original));
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(22, 10, 22, 26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            t('Page {n} translation', {'n': widget.pageNumber}),
            style: sectionTitle(),
          ),
          const SizedBox(height: 6),
          Text(
            t('Experimental · Latin-script text'),
            style: TextStyle(color: shokoDim),
          ),
          const SizedBox(height: 18),
          FutureBuilder<(String, String)>(
            future: _result,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Center(
                    child: CircularProgressIndicator(
                      semanticsLabel: t('Translating page…'),
                    ),
                  ),
                );
              }
              final (original, translated) = snapshot.data ?? ('', '');
              if (snapshot.hasError) {
                final error = snapshot.error;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      error is TranslateException
                          ? error.message
                          : t('Could not recognize text on this page.'),
                    ),
                    TextButton(
                      onPressed: () => setState(() => _result = _translate()),
                      child: Text(t('Try again')),
                    ),
                  ],
                );
              }
              if (original.isEmpty) {
                return Text(t('No Latin-script text found on this page.'));
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SelectableText(translated),
                  const SizedBox(height: 12),
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: Text(t('Recognized text')),
                    children: [
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: SelectableText(original),
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
        ],
      ),
    ),
  );
}
