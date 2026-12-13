import 'package:flutter_test/flutter_test.dart';
import 'package:shoko/db.dart';
import 'package:shoko/models.dart';
import 'package:shoko/translation_glossary.dart';
import 'package:shoko/translator.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test('matches longest whole terms without changing larger words', () {
    final glossary = TranslationGlossary({
      'art': 'arte',
      'Dark Art': 'Arte Sombria',
      'Yún': 'Mestre Yún',
    });
    expect(glossary.termsIn('Dark ART, YÚN! éart art2 art.'), {
      'Dark Art': 'Arte Sombria',
      'Yún': 'Mestre Yún',
      'art': 'arte',
    });
    expect(glossary.termsIn('éart art2'), isEmpty);
  });

  test(
    'device glossary preserves replacements even if markers are lost',
    () async {
      final glossary = TranslationGlossary({'Red Gate': 'Portão Rubro'});
      expect(
        await glossary.translateWithDevice('The Red Gate opens.', (text) async {
          if (text.contains('⟦SHOKO')) return 'O portão abre.';
          return switch (text) {
            'The' => 'O',
            'opens.' => 'abre.',
            _ => throw StateError('Unexpected span: $text'),
          };
        }),
        'O Portão Rubro abre.',
      );
      expect(
        await glossary.translateWithDevice('Red Gate!', (text) async => text),
        'Portão Rubro!',
      );
    },
  );

  sqfliteFfiInit();
  Future<Db> open() =>
      Db.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi);

  test(
    'novel glossaries keep language, stored text, and backup identity',
    () async {
      final db = await open();
      addTearDown(db.close);
      final other = await open();
      addTearDown(other.close);
      final now = DateTime(2026);
      const info = NovelInfo('book', 'Book', '', 'chapter');
      const chapters = [ChapterRef('Chapter 1', 'chapter')];
      final novel = await db.addNovel(info, chapters, now, source: 'first');
      final unrelated = await db.addNovel(
        info,
        chapters,
        now,
        source: 'second',
      );
      final row = (await db.chapter(novel, 1))!;
      await db.saveContent(row.id, 'Red Gate');
      await db.saveTranslation(row.id, 'Portão Vermelho');
      await db.saveGlossaryTerm(novel, 'pt', 'Red Gate', 'Portão Rubro');
      await db.saveGlossaryTerm(novel, 'es', 'Red Gate', 'Puerta Roja');
      await db.saveGlossaryTerm(
        novel,
        'pt',
        'City Gate',
        'Portão Rubro',
        previousTerm: 'Red Gate',
      );
      expect(await db.translationGlossary(novel, 'pt'), {
        'City Gate': 'Portão Rubro',
      });
      expect(await db.translationGlossary(novel, 'es'), {
        'Red Gate': 'Puerta Roja',
      });
      expect(await db.translationGlossary(unrelated, 'pt'), isEmpty);
      expect((await db.chapter(novel, 1))?.translated, 'Portão Vermelho');

      final otherFirst = await other.addNovel(
        info,
        chapters,
        now,
        source: 'second',
      );
      final otherNovel = await other.addNovel(
        info,
        chapters,
        now,
        source: 'first',
      );
      await other.saveGlossaryTerm(
        otherNovel,
        'pt',
        'city gate',
        'Portão Local',
      );
      await other.importData(await db.exportData(settings: false), now);
      expect(await other.translationGlossary(otherNovel, 'pt'), {
        'city gate': 'Portão Local',
      });
      expect(await other.translationGlossary(otherNovel, 'es'), {
        'Red Gate': 'Puerta Roja',
      });
      expect(await other.translationGlossary(otherFirst, 'pt'), isEmpty);
      await other.removeGlossaryTerm(otherNovel, 'pt', 'CITY GATE');
      expect(await other.translationGlossary(otherNovel, 'pt'), isEmpty);
      await other.deleteNovel(otherNovel);
      expect(await other.translationGlossary(otherNovel, 'es'), isEmpty);
    },
  );

  test(
    'translation-ahead defaults to one and supports configured values',
    () async {
      final db = await open();
      addTearDown(db.close);
      expect(await translateAhead(db), 1);
      for (final count in [0, 1, 3, 5]) {
        await db.setSetting(translateAheadKey, '$count');
        expect(await translateAhead(db), count);
      }
      await db.setSetting(translateAheadKey, 'bad');
      expect(await translateAhead(db), 1);
    },
  );
}
