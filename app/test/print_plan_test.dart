import 'package:flutter_test/flutter_test.dart';
import 'package:openscroll/core/print_plan.dart';
import 'package:openscroll/ui/print/sheets.dart' show splitReading;

void main() {
  // No Yom Tov unless a test says so.
  String plain(DateTime _) => '';

  test('the coming Shabbos, from midweek', () {
    // Wednesday 9 December 2026.
    expect(nextRestDays(DateTime(2026, 12, 9), plain), [DateTime(2026, 12, 12)]);
  });

  test('on Shabbos itself, that Shabbos', () {
    expect(nextRestDays(DateTime(2026, 12, 12, 15), plain), [DateTime(2026, 12, 12)]);
  });

  test('Yom Tov beside Shabbos is one run of three days', () {
    // Pesach 5787: 15 Nisan is Thursday 22 April 2027.
    String hebrew(DateTime d) => switch ((d.month, d.day)) {
          (4, 22) => '15th of Nisan, 5787',
          (4, 23) => '16th of Nisan, 5787',
          (4, 24) => '17th of Nisan, 5787',
          _ => '',
        };
    expect(nextRestDays(DateTime(2027, 4, 20), hebrew), [DateTime(2027, 4, 22), DateTime(2027, 4, 23), DateTime(2027, 4, 24)]);
  });

  test('a year of rows, cut into whole weeks', () {
    final rows = scheduleRows(from: DateTime(2026, 12, 6), days: 365, readingOn: (d) => 'r${d.day}', hebrewDate: plain);
    expect(rows.length, 365);
    expect(rows.where((r) => r.rest).length, 52);
    final pages = pagesOf(rows, 30);
    expect(pages.expand((p) => p).length, 365);
    for (final p in pages.take(pages.length - 1)) {
      expect(p.length, lessThanOrEqualTo(30));
      // Each starts a week: Sunday 6 December 2026 began it.
      expect(p.first.day.weekday, DateTime.sunday);
    }
    // 4 weeks of 7 fit in 30.
    expect(pages.first.length, 28);
  });

  test('a reading as its book and its place', () {
    expect(splitReading('Arachin 19'), ('Arachin', '19'));
    expect(splitReading('Bava Kamma 2a'), ('Bava Kamma', '2a'));
    expect(splitReading('Negaim 11:1-2'), ('Negaim', '11:1-2'));
    expect(splitReading('40:14-40:20'), ('40:14-40:20', ''));
    expect(splitReading('Introduction'), ('Introduction', ''));
  });
}
