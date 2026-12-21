import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:openscroll/core/ics.dart';
import 'package:openscroll/core/schedules.dart';

/// 2026-11-15 is a Sunday.
final sunday = DateTime(2026, 11, 15);
DateTime day(int offset) => DateTime(sunday.year, sunday.month, sunday.day + offset);

LearningSchedule make({String name = 'Shabbos', int units = 10, Set<String>? daysOff, Set<int>? weekdays}) => LearningSchedule(
      id: 'abc123',
      name: name,
      bookId: 'shabbos',
      bookTitle: 'Shabbos',
      category: 'talmud-bavli',
      kind: UnitKind.daf,
      units: [for (var i = 0; i < units; i++) ScheduleUnit(sku: 'V', files: ['f$i'], label: '${i + 2}')],
      start: sunday,
      daysOff: daysOff,
      weekdays: weekdays,
    );

ScheduleEngine engine(LearningSchedule s) => ScheduleEngine(s, isDoneOn: (_) => false, today: sunday);

/// The calendar's lines as a reader unfolds them (RFC 5545 §3.1).
List<String> unfold(String ics) => ics.replaceAll('\r\n ', '').split('\r\n')..removeLast();

void main() {
  group('escaping', () {
    test('commas, semicolons, backslashes and newlines', () {
      expect(icsEscape(r'a,b;c\d'), r'a\,b\;c\\d');
      expect(icsEscape('one\ntwo\r\nthree'), r'one\ntwo\nthree');
      // The backslash is escaped first, so the others are not doubled.
      expect(icsEscape(r'\,'), r'\\\,');
    });

    test('a summary is escaped in the file', () {
      final ics = icsCalendar([IcsEvent(uid: 'u', date: sunday, summary: 'Daf Yomi: Sanhedrin 19, 20; review')], name: 'X', now: sunday);
      expect(unfold(ics), contains(r'SUMMARY:Daf Yomi: Sanhedrin 19\, 20\; review'));
    });
  });

  group('folding', () {
    test('short lines are left alone', () {
      expect(icsFold('SUMMARY:short'), ['SUMMARY:short']);
    });

    test('at 75 octets, the continuation space counting toward the next 75', () {
      final line = 'SUMMARY:${'x' * 200}';
      final parts = icsFold(line);
      expect(utf8.encode(parts.first).length, 75);
      for (final p in parts.skip(1)) {
        expect(p, startsWith(' '));
        expect(utf8.encode(p).length, lessThanOrEqualTo(75));
      }
      expect(parts.first + parts.skip(1).map((p) => p.substring(1)).join(), line);
    });

    test('never inside a UTF-8 sequence: Hebrew and dashes survive', () {
      final line = 'SUMMARY:${'שבת קודש – דף ' * 12}';
      final parts = icsFold(line);
      expect(parts.length, greaterThan(1));
      for (final p in parts) {
        final bytes = utf8.encode(p);
        expect(bytes.length, lessThanOrEqualTo(75));
        // Each physical line decodes on its own.
        expect(utf8.decode(bytes), p);
      }
      expect(parts.first + parts.skip(1).map((p) => p.substring(1)).join(), line);
    });

    test('a whole file: every physical line within 75 octets, CRLF throughout', () {
      final ics = icsCalendar(
        [IcsEvent(uid: 'u', date: sunday, summary: 'לימוד ${'ארוך מאוד ' * 20}')],
        name: 'שבת',
        now: sunday,
      );
      expect(ics, endsWith('END:VCALENDAR\r\n'));
      expect(ics.replaceAll('\r\n', ''), isNot(contains('\n')), reason: 'no bare LF');
      for (final line in ics.split('\r\n')) {
        expect(utf8.encode(line).length, lessThanOrEqualTo(75));
      }
    });
  });

  group('calendar', () {
    test('all-day events with a UTC stamp and an exclusive end', () {
      final lines = unfold(icsCalendar(
        [IcsEvent(uid: 'abc123-20261231@openscroll', date: DateTime(2026, 12, 31), summary: 'S')],
        name: 'N',
        now: DateTime.utc(2026, 11, 19, 8, 5, 9),
      ));
      expect(lines.first, 'BEGIN:VCALENDAR');
      expect(lines, containsAll(['VERSION:2.0', 'BEGIN:VEVENT', 'END:VEVENT', 'UID:abc123-20261231@openscroll']));
      expect(lines, contains('DTSTAMP:20261119T080509Z'));
      expect(lines, contains('DTSTART;VALUE=DATE:20261231'));
      expect(lines, contains('DTEND;VALUE=DATE:20270101'));
      expect(lines.last, 'END:VCALENDAR');
    });
  });

  group('schedule events', () {
    test('one a day, the reading as the summary, a UID from the schedule and date', () {
      final events = scheduleEvents(engine(make()), from: sunday);
      expect(events, hasLength(10), reason: 'ten dafim, one a day, all within 30 days');
      expect(events.first.summary, 'Shabbos: Shabbos 2');
      expect(events.first.uid, 'abc123-20261115@openscroll');
      expect(events[1].date, day(1));
    });

    test('the UID is the same in a later export', () {
      final first = scheduleEvents(engine(make()), from: sunday);
      final later = scheduleEvents(engine(make()), from: day(3));
      expect(later.first.uid, first[3].uid);
    });

    test('days off and non-learning weekdays have no event', () {
      final s = make(daysOff: {dayKey(day(1))}, weekdays: {1, 2, 3, 4, 5, 7}); // no Shabbos
      final dates = scheduleEvents(engine(s), from: sunday).map((e) => e.date).toList();
      expect(dates, isNot(contains(day(1))));
      expect(dates, isNot(contains(day(6))));
      expect(dates.first, day(0));
      expect(dates[1], day(2), reason: 'the next learning day carries on');
    });

    test('30 days, or until the finish', () {
      final long = make(units: 100);
      final thirty = scheduleEvents(engine(long), from: sunday);
      expect(thirty, hasLength(30));
      expect(thirty.last.date, day(29));
      final all = scheduleEvents(engine(long), from: sunday, span: IcsSpan.untilFinish);
      expect(all, hasLength(100));
      expect(all.last.summary, 'Shabbos: Shabbos 101');
    });

    test('an unnamed schedule shows just the reading', () {
      expect(scheduleEvents(engine(make(name: '')), from: sunday).first.summary, 'Shabbos 2');
    });
  });

  test('file names are safe', () {
    expect(icsFileName('Shabbos: a/b'), 'Shabbos ab.ics');
    expect(icsFileName('  '), 'schedule.ics');
  });
}
