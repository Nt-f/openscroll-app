import 'package:flutter_test/flutter_test.dart';
import 'package:openscroll/core/daily_learning.dart';
import 'package:openscroll/core/catalog.dart';
import 'package:openscroll/core/toc.dart';

TocEntry _side(String label, String file) => TocEntry({'toc_name2': label, 'filename': file, 'page_type': 'page'});

void main() {
  test('a contents entry knows its daf', () {
    expect(dafOf(_side('pg2a', 'x-002a.xml')), 2);
    expect(dafOf(_side('PG 064b ', 'x-064b.xml')), isNull, reason: 'not the publisher\'s shape');
    expect(dafOf(_side('pg064b', 'x-064b.xml')), 64);
    expect(dafOf(_side('Introduction', 'x-intro.xml')), isNull);
  });

  test('a schedule\'s spelling of a tractate finds the book in hand', () {
    expect(bookIs('Shabbos', 'Shabbat'), isTrue);
    expect(bookIs('Kesubos', 'Ketubot'), isTrue);
    expect(bookIs('Succah', 'Sukkah'), isTrue);
    expect(bookIs('Berachos', 'Shabbat'), isFalse);
  });

  test('the day\'s daf is found among the contents, both sides', () {
    final toc = [_side('pg2a', 'b-002a.xml'), _side('pg2b', 'b-002b.xml'), _side('pg3a', 'b-003a.xml')];
    final reading = DailyReading(calendar: 'dafyomi', label: 'Daf Yomi', reference: 'Berachos 2', book: 'Berachos', position: 2);
    expect(findEntries(toc, reading).map((e) => e.filename), ['b-002a.xml', 'b-002b.xml']);
  });

  test('the day\'s reading is taken up only on its own shelf', () {
    final bavli = categoryById('talmud-bavli')!;
    final mishnah = categories.firstWhere((c) => c.id.contains('mishn'));
    final toc = [_side('pg2a', 'b-002a.xml'), _side('pg2b', 'b-002b.xml')];
    final files = ['b-002a.xml', 'b-002b.xml'];
    final mishnahYomi = DailyReading(calendar: 'mishnayomi', label: 'Mishnah Yomi', reference: 'Berachos 2:3-4', book: 'Berachos', position: 2);
    final dafYomi = DailyReading(calendar: 'dafyomi', label: 'Daf Yomi', reference: 'Berachos 2', book: 'Berachos', position: 2);
    ({DailyReading reading, List<TocEntry> entries})? at(List<(Category, DailyReading)> readings, String file) =>
        dailyReadingAt(readings: readings, categoryId: bavli.id, bookTitle: 'Berachos', toc: toc, files: files, file: file);

    expect(at([(mishnah, mishnahYomi)], 'b-002b.xml'), isNull, reason: 'a chapter of the Mishnah is not a daf of the Bavli');
    final found = at([(mishnah, mishnahYomi), (bavli, dafYomi)], 'b-002b.xml');
    expect(found?.reading.calendar, 'dafyomi');
    expect(found?.entries.map((e) => e.filename), files);
    expect(at([(bavli, dafYomi)], 'b-003a.xml'), isNull);
  });
}
