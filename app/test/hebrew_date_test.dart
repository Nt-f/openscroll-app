import 'package:flutter_test/flutter_test.dart';
import 'package:openscroll/core/daily_learning.dart';
import 'package:openscroll/ui/widgets/contents_view.dart' show headingNumber;

void main() {
  test('gematria writes luach numerals', () {
    expect(gematria(9), 'ט׳');
    expect(gematria(15), 'ט״ו');
    expect(gematria(16), 'ט״ז');
    expect(gematria(30), 'ל׳');
    expect(gematria(787), 'תשפ״ז');
  });

  test('hebrewParts reads the calendar table strings', () {
    final p = hebrewParts('9th of Kislev, 5787')!;
    expect('${p.day} ${p.month} ${p.year}', 'ט׳ כסלו תשפ״ז');
    expect(hebrewParts('1st of Adar II, 5787')!.month, 'אדר ב׳');
  });

  test('chapter headings in English and Hebrew', () {
    expect(headingNumber('Chapter Two'), 2);
    expect(headingNumber('פרק ראשון'), 1);
    expect(headingNumber('פרק יא'), 11);
    expect(headingNumber('Introduction'), isNull);
  });
}
