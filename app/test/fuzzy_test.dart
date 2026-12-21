import 'package:flutter_test/flutter_test.dart';
import 'package:openscroll/core/fuzzy.dart';

void main() {
  test('spellings of one title meet', () {
    expect(fuzzyScore('Shabbat', ['Shabbos']), greaterThan(80));
    expect(fuzzyScore('sukkah', ['Succah']), greaterThan(80));
    expect(fuzzyScore('ketubot', ['Kesubos']), greaterThan(80));
    expect(fuzzyScore("ta'anit", ['Taanis']), greaterThan(80));
  });
  test('prefixes, typos and Hebrew', () {
    expect(fuzzyScore('bera', ['Berachos']), greaterThan(80));
    expect(fuzzyScore('brachos', ['Berachos']), greaterThan(0));
    expect(fuzzyScore('bava m', ['Bava Metzia']), greaterThan(60));
    expect(fuzzyScore('ברכות', ['Berachos', 'ברכות']), 100);
    expect(fuzzyScore('xyzzy', ['Berachos']), 0);
  });
}
