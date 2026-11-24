import 'package:flutter_test/flutter_test.dart';
import 'package:shoko/l10n.dart';

void main() {
  tearDown(() => applyLanguage('en'));

  test('t: table of the applied language, itself when unknown, English', () {
    applyLanguage('pt');
    expect(t('{n} new chapters', {'n': 3}), '3 capítulos novos');
    expect(t('text in no table {n}', {'n': 3}), 'text in no table 3');
    applyLanguage('en');
    expect(t('{n} new chapters', {'n': 3}), '3 new chapters');
  });
}
