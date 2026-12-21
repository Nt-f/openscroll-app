import 'package:flutter_test/flutter_test.dart';
import 'package:openscroll/core/schedules.dart';
import 'package:openscroll/core/toc.dart';

/// 2026-11-15 is a Sunday.
final sunday = DateTime(2026, 11, 15);
DateTime day(int offset) => DateTime(sunday.year, sunday.month, sunday.day + offset);

List<ScheduleUnit> amudim(int n) => [
      for (var i = 0; i < n; i++) ScheduleUnit(sku: 'V1', files: ['f$i.xml'], label: '${2 + i ~/ 2}${i.isEven ? 'a' : 'b'}'),
    ];

LearningSchedule make({int units = 20, int perDay = 1, DateTime? finishBy, Set<int>? weekdays, Set<String>? daysOff, CatchUp catchUp = CatchUp.fixed}) =>
    LearningSchedule(
      id: 't',
      name: 'Test',
      bookId: 'b',
      bookTitle: 'Shabbos',
      category: 'talmud-bavli',
      kind: UnitKind.amud,
      units: amudim(units),
      start: sunday,
      perDay: perDay,
      finishBy: finishBy,
      weekdays: weekdays,
      daysOff: daysOff,
      catchUp: catchUp,
    );

ScheduleEngine engine(LearningSchedule s, {Set<int> done = const {}, int today = 0}) =>
    ScheduleEngine(s, isDoneOn: (d) => done.contains(d.difference(sunday).inDays), today: day(today));

void main() {
  group('pace', () {
    test('a fixed number of units a day', () {
      final e = engine(make(perDay: 2));
      expect(e.assignmentFor(day(0))!.label, 'Shabbos 2a–2b');
      expect(e.assignmentFor(day(1))!.label, 'Shabbos 3a–3b');
      expect(e.assignmentFor(day(9))!.label, 'Shabbos 11a–11b');
      expect(e.assignmentFor(day(10)), isNull, reason: '20 units at 2 a day end on day 9');
    });

    test('a single unit reads as one place', () {
      expect(engine(make()).assignmentFor(day(0))!.label, 'Shabbos 2a');
    });

    test('finish by a date spreads the units over the learning days', () {
      // 20 units, 7 days (Sun..Sat) → 3 a day, the last day gets the remainder.
      final e = engine(make(finishBy: day(6)));
      expect(e.pace, 3);
      expect(e.assignmentFor(day(6))!.units.length, 2);
      expect(e.projectedFinish, day(6));
    });

    test('nothing before the start', () {
      expect(engine(make()).assignmentFor(day(-1)), isNull);
    });
  });

  group('weekdays and days off', () {
    test('skipped weekdays carry no assignment and do not use up units', () {
      // No Shabbos (weekday 6).
      final e = engine(make(weekdays: {7, 1, 2, 3, 4, 5}));
      expect(e.assignmentFor(day(6)), isNull);
      expect(e.assignmentFor(day(7))!.label, 'Shabbos 5a', reason: 'Sunday after picks up after Friday (5th day → index 6)');
      expect(e.assignmentFor(day(5))!.label, 'Shabbos 4b');
    });

    test('days off are skipped like weekdays', () {
      final e = engine(make(daysOff: {dayKey(day(1))}));
      expect(e.assignmentFor(day(1)), isNull);
      expect(e.assignmentFor(day(2))!.label, 'Shabbos 2b');
    });

    test('finish-by counts only learning days', () {
      final e = engine(make(units: 12, finishBy: day(6), weekdays: {7, 1, 2, 3, 4, 5}));
      expect(e.pace, 2);
      expect(e.projectedFinish, day(5));
    });
  });

  group('catching up', () {
    test('fixed: a missed day is owed, later days keep their place', () {
      final e = engine(make(), done: {0, 2}, today: 3);
      expect(e.missed.map((a) => a.label), ['Shabbos 2b']);
      expect(e.assignmentFor(day(3))!.label, 'Shabbos 3b');
      expect(e.completedUnits, 2);
    });

    test('push forward: a missed day moves to the next', () {
      final e = engine(make(catchUp: CatchUp.pushForward), done: {0, 2}, today: 3);
      expect(e.missed, isEmpty);
      expect(e.assignmentFor(day(1))!.label, 'Shabbos 2b');
      expect(e.assignmentFor(day(3))!.label, 'Shabbos 3a', reason: 'two days done: today is the third unit');
      expect(e.assignmentFor(day(4))!.label, 'Shabbos 3b');
      expect(e.completedUnits, 2);
    });

    test('push forward projects the finish from today', () {
      final e = engine(make(units: 10, catchUp: CatchUp.pushForward), done: {0}, today: 5);
      // 1 done, 9 left from day 5 at 1 a day → last on day 13.
      expect(e.projectedFinish, day(13));
    });
  });

  group('progress and streak', () {
    test('progress counts the units of learned days', () {
      final e = engine(make(units: 10, perDay: 2), done: {0, 1}, today: 2);
      expect(e.progress, closeOf(0.4));
      expect(e.finished, isFalse);
    });

    test('finished once every unit is learned', () {
      final e = engine(make(units: 4, perDay: 2), done: {0, 1}, today: 1);
      expect(e.finished, isTrue);
    });

    test('streak skips days off and counts back from yesterday when today is open', () {
      final e = engine(make(weekdays: {7, 1, 2, 3, 4, 5}), done: {3, 4, 5, 7}, today: 8);
      // Day 6 is Shabbos (not a learning day): 7,5,4,3 → 4.
      expect(e.streak, 4);
    });

    test('a missed learning day ends the streak', () {
      final e = engine(make(), done: {0, 2, 3}, today: 3);
      expect(e.streak, 2);
    });
  });

  test('schedules round-trip through JSON', () {
    final s = make(perDay: 3, weekdays: {1, 2}, daysOff: {'2026-12-01'}, catchUp: CatchUp.pushForward)..nameHe = 'שבת';
    final back = LearningSchedule.fromJson(s.toJson());
    expect(back.toJson(), s.toJson());
    expect(back.units.length, 20);
    expect(back.calendar, 'custom:t');
  });

  group('units from contents', () {
    TocEntry e(String name1, String name2, String file) => TocEntry({'toc_name1': name1, 'toc_name2': name2, 'filename': file, 'page_type': 'xml'});
    final toc = [
      e('Introduction', 'General Introduction', 'intro.xml'),
      e('Chapter One', 'pg2a', 'x-002a.xml'),
      e('Chapter One', 'pg2b', 'x-002b.xml'),
      e('Chapter One', 'pg3a', 'x-003a.xml'),
      e('Chapter Two', 'pg3b', 'x-003b.xml'),
      e('Chapter Two', 'pg4a', 'x-004a.xml'),
    ];

    test('amudim', () {
      final u = buildUnits([('V', toc)], UnitKind.amud, categoryId: 'talmud-bavli');
      expect(u.map((x) => x.label), ['2a', '2b', '3a', '3b', '4a']);
    });

    test('dafim pair the amudim', () {
      final u = buildUnits([('V', toc)], UnitKind.daf, categoryId: 'talmud-bavli');
      expect(u.map((x) => x.label), ['2', '3', '4']);
      expect(u[1].files, ['x-003a.xml', 'x-003b.xml']);
    });

    test('chapters group their files', () {
      final u = buildUnits([('V', toc)], UnitKind.chapter, categoryId: 'talmud-bavli');
      expect(u.map((x) => x.label).toList(), containsAllInOrder(['Chapter One', 'Chapter Two']));
      expect(u.firstWhere((x) => x.label == 'Chapter Two').files, ['x-003b.xml', 'x-004a.xml']);
    });

    test('across volumes in order', () {
      final u = buildUnits([('V1', toc.sublist(1, 3)), ('V2', toc.sublist(3))], UnitKind.amud, categoryId: 'talmud-bavli');
      expect(u.map((x) => '${x.sku}:${x.label}'), ['V1:2a', 'V1:2b', 'V2:3a', 'V2:3b', 'V2:4a']);
    });
  });
}

Matcher closeOf(double v) => closeTo(v, 1e-9);
