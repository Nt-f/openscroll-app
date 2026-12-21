import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:openscroll/core/daily_learning.dart';
import 'package:openscroll/core/reminders.dart';
import 'package:openscroll/core/rest_days.dart';
import 'package:openscroll/core/schedules.dart';
import 'package:openscroll/core/seder.dart';
import 'package:openscroll/core/widget_payload.dart';

/// 2026-11-19 is a Thursday; the 20th a Friday, the 21st Shabbos.
final thursday = DateTime(2026, 11, 19);
DateTime day(int offset, [int hour = 0, int minute = 0]) => DateTime(thursday.year, thursday.month, thursday.day + offset, hour, minute);

const words = ReminderWords(tapToOpen: 'Tap to open it.', notYetLearned: 'Not learned yet today');

const daf = DueReading(calendar: 'dafyomi', name: 'Daf Yomi', reference: 'Sanhedrin 19');
const kitzur = DueReading(calendar: 'kitzurshulchanaruch', name: 'Kitzur', reference: 'Kitzur 3:1-4');

/// The planner with the parts a test rarely varies filled in: both readings
/// every day, nothing ticked, no Yom Tov (only Shabbos).
List<PlannedReminder> plan({
  required DateTime now,
  Map<String, int> times = const {},
  int? catchAll,
  bool quiet = true,
  Set<String> done = const {},
  Map<String, String> hebrew = const {},
  int days = reminderDays,
  int cap = reminderCap,
}) =>
    planReminders(
      now: now,
      times: times,
      catchAll: catchAll,
      quietOnRestDays: quiet,
      readingsOn: (_) => const [daf, kitzur],
      isDone: (cal, d) => done.contains('${dayKey(d)}|$cal'),
      hebrewDate: (d) => hebrew[dayKey(d)] ?? '',
      words: words,
      days: days,
      cap: cap,
    );

void main() {
  group('rest days', () {
    test('Yom Tov is read from the Hebrew date', () {
      for (final d in ['1st of Tishrei, 5787', '2nd of Tishrei, 5787', '10th of Tishrei, 5787', '15th of Tishrei, 5787', '23rd of Tishrei, 5787', '15th of Nisan, 5787', '22nd of Nisan, 5787', '6th of Sivan, 5787', '7th of Sivan, 5787']) {
        expect(isYomTov(d), isTrue, reason: d);
      }
      // Chol hamoed, Purim, Chanukah, Tisha b'Av: weekdays for this purpose.
      for (final d in ['17th of Tishrei, 5787', '18th of Nisan, 5787', '14th of Adar, 5787', '25th of Kislev, 5787', '9th of Av, 5787', '', 'nonsense']) {
        expect(isYomTov(d), isFalse, reason: d);
      }
    });

    test('Shabbos with no Hebrew date at all, and the day before it', () {
      String none(DateTime _) => '';
      expect(isRestDay(day(2), none), isTrue);
      expect(isRestDay(day(1), none), isFalse);
      expect(isErevRestDay(day(1), none), isTrue);
      expect(isErevRestDay(day(0), none), isFalse);
    });
  });

  group('a reading\'s own reminder', () {
    test('names the day\'s reading and opens it', () {
      final r = plan(now: day(0, 7), times: {'dafyomi': 8 * 60}, days: 1);
      expect(r, hasLength(1));
      expect(r.single.at, day(0, 8));
      expect(r.single.title, 'Daf Yomi: Sanhedrin 19');
      expect(r.single.body, 'Tap to open it.');
      expect(parseLink(r.single.link), (calendar: 'dafyomi', day: day(0)));
    });

    test('a time already past today starts tomorrow', () {
      final r = plan(now: day(0, 9), times: {'dafyomi': 8 * 60}, days: 2);
      expect(r.map((e) => e.at), [day(1, 8)]);
    });

    test('not sent once ticked; learning ahead silences that day too', () {
      final r = plan(now: day(0, 7), times: {'dafyomi': 8 * 60}, done: {'${dayKey(day(0))}|dafyomi', '${dayKey(day(3))}|dafyomi'}, days: 5);
      expect(r.map((e) => e.at), [day(1, 8), day(4, 8)], reason: 'Thursday ticked, Shabbos quiet, Sunday learned ahead');
    });

    test('only the readings with a time', () {
      final r = plan(now: day(0, 7), times: {'kitzurshulchanaruch': 20 * 60}, days: 1);
      expect(r.single.title, 'Kitzur: Kitzur 3:1-4');
    });
  });

  group('Shabbos and Yom Tov', () {
    test('none on Shabbos, and Friday\'s evening reminder is brought to noon', () {
      final r = plan(now: day(0, 7), times: {'dafyomi': 21 * 60}, days: 4);
      expect(r.map((e) => e.at), [day(0, 21), day(1, 12), day(3, 21)]);
    });

    test('a morning reminder on Friday stays where it is', () {
      final r = plan(now: day(0, 8), times: {'dafyomi': 7 * 60 + 30}, days: 2);
      expect(r.map((e) => e.at), [day(1, 7, 30)], reason: 'Thursday 7:30 is already past');
    });

    test('Yom Tov on a weekday is quiet, and the day before it stops at noon', () {
      // As if the coming Monday and Tuesday were the first days of Pesach.
      final hebrew = {dayKey(day(4)): '15th of Nisan, 5787', dayKey(day(5)): '16th of Nisan, 5787'};
      final r = plan(now: day(0, 7), times: {'dafyomi': 21 * 60}, hebrew: hebrew, days: 7);
      expect(r.map((e) => e.at), [day(0, 21), day(1, 12), day(3, 12), day(6, 21)]);
    });

    test('turned off, Shabbos is an ordinary day', () {
      final r = plan(now: day(0, 7), times: {'dafyomi': 21 * 60}, quiet: false, days: 3);
      expect(r.map((e) => e.at), [day(0, 21), day(1, 21), day(2, 21)]);
    });
  });

  group('remind me if I haven\'t learned by', () {
    test('lists what is still unticked, and opens Today for several', () {
      final r = plan(now: day(0, 7), catchAll: 21 * 60, days: 1);
      expect(r.single.title, 'Not learned yet today');
      expect(r.single.body, 'Daf Yomi: Sanhedrin 19 · Kitzur: Kitzur 3:1-4');
      expect(r.single.link, todayLink);
    });

    test('one left opens that one', () {
      final r = plan(now: day(0, 7), catchAll: 21 * 60, done: {'${dayKey(day(0))}|dafyomi'}, days: 1);
      expect(r.single.body, 'Kitzur: Kitzur 3:1-4');
      expect(parseLink(r.single.link)?.calendar, 'kitzurshulchanaruch');
    });

    test('nothing once all is learned', () {
      final r = plan(now: day(0, 7), catchAll: 21 * 60, done: {'${dayKey(day(0))}|dafyomi', '${dayKey(day(0))}|kitzurshulchanaruch'}, days: 1);
      expect(r, isEmpty);
    });
  });

  test('soonest first, and no more than the cap', () {
    final r = plan(now: day(0, 7), times: {'dafyomi': 20 * 60, 'kitzurshulchanaruch': 8 * 60}, catchAll: 22 * 60, quiet: false, days: 30, cap: 10);
    expect(r, hasLength(10));
    expect(r.first.at, day(0, 8));
    for (var i = 1; i < r.length; i++) {
      expect(r[i].at.isBefore(r[i - 1].at), isFalse);
    }
  });

  test('nothing turned on, nothing planned', () {
    expect(plan(now: day(0, 7)), isEmpty);
  });

  test('links survive a schedule id and garbage', () {
    expect(parseLink(learnLink('custom:abc12', day(3))), (calendar: 'custom:abc12', day: day(3)));
    expect(parseLink(todayLink), (calendar: null, day: null));
    expect(parseLink('https://example.com'), isNull);
    expect(parseLink(null), isNull);
  });

  group('the luach', () {
    late LearningTable table;
    setUpAll(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      table = await LearningTable.load();
    });

    test('Yom Tov falls where the Today page\'s Hebrew date says', () {
      expect(isRestDay(DateTime(2027, 4, 22), table.hebrewDate), isTrue, reason: '15 Nisan 5787, a Thursday');
      expect(isRestDay(DateTime(2026, 9, 21), table.hebrewDate), isTrue, reason: 'Yom Kippur 5787, a Monday');
      expect(isErevRestDay(DateTime(2027, 4, 21), table.hebrewDate), isTrue);
      expect(isRestDay(DateTime(2027, 4, 25), table.hebrewDate), isFalse, reason: 'chol hamoed, a Sunday');
    });

    test('the seder: followed programmes in the order followed, then schedules', () {
      final s = LearningSchedule(
        id: 'x',
        name: 'Mine',
        bookId: 'b',
        bookTitle: 'Shabbos',
        category: 'talmud-bavli',
        kind: UnitKind.amud,
        units: [for (var i = 0; i < 4; i++) ScheduleUnit(sku: 'V', files: ['f$i'], label: '${2 + i ~/ 2}${i.isEven ? 'a' : 'b'}')],
        start: thursday,
        weekdays: {1, 2, 3, 4, 5, 7},
      );
      List<SederEntry> on(DateTime d) =>
          sederFor(table: table, followed: const ['mishnayomi', 'dafyomi'], schedules: [s], isDone: (_, _) => false, day: d, today: thursday);
      final today = on(thursday);
      expect(today.map((e) => e.calendar), ['mishnayomi', 'dafyomi', 'custom:x']);
      expect(today.last.reference, 'Shabbos 2a');
      expect(on(day(2)).map((e) => e.calendar), ['mishnayomi', 'dafyomi'], reason: 'the schedule keeps Shabbos off');
    });
  });

  group('widget payload', () {
    const widgetWords = WidgetWords(
      heading: 'Daily learning',
      learnedOf: _learnedOf,
      allLearned: 'All learned today',
      nothingScheduled: 'Nothing scheduled for this day.',
      reviews: _reviews,
      openApp: 'Open OpenScroll',
    );

    WidgetItem item(String name, String ref, bool done, int d) =>
        WidgetItem(name: name, reference: ref, done: done, link: learnLink(name, day(d)));

    test('keyed by day, counted, the next reading picked out', () {
      final p = buildWidgetPayload(
        rtl: false,
        words: widgetWords,
        days: [
          WidgetDay(day: day(0), hebrew: 'כ״ח חשון תשפ״ז', civil: 'THURSDAY · 19 NOVEMBER', reviews: 3, items: [
            item('Daf Yomi', 'Sanhedrin 19', true, 0),
            item('Kitzur', 'Kitzur 3:1-4', false, 0),
          ]),
          WidgetDay(day: day(1), hebrew: 'כ״ט חשון תשפ״ז', civil: 'FRIDAY · 20 NOVEMBER', items: [item('Daf Yomi', 'Sanhedrin 20', false, 1)]),
          WidgetDay(day: day(2), hebrew: 'ל׳ חשון תשפ״ז', civil: 'SATURDAY · 21 NOVEMBER', items: const []),
        ],
      );
      // What the widget reads is JSON: it must survive the trip.
      final json = jsonDecode(encodeWidgetPayload(p)) as Map<String, dynamic>;
      expect(json['v'], widgetPayloadVersion);
      final days = json['days'] as Map<String, dynamic>;
      expect(days.keys, ['2026-11-19', '2026-11-20', '2026-11-21']);
      final today = days['2026-11-19'] as Map<String, dynamic>;
      expect(today['hebrew'], 'כ״ח חשון תשפ״ז');
      expect(today['count'], '1 of 2 learned');
      expect(today['done'], 1);
      expect((today['next'] as Map)['ref'], 'Kitzur 3:1-4');
      expect(parseLink((today['next'] as Map)['link'] as String)?.calendar, 'Kitzur');
      expect(today['status'], '');
      expect(today['reviews'], 'Chazarah · 3');
      expect((today['items'] as List).map((i) => (i as Map)['done']), [true, false]);
      expect((days['2026-11-20'] as Map)['reviews'], '');
      final empty = days['2026-11-21'] as Map<String, dynamic>;
      expect(empty['status'], 'Nothing scheduled for this day.');
      expect(empty['next'], isNull);
      expect(empty['count'], '');
    });

    test('all learned says so, with nothing left to open', () {
      final p = buildWidgetPayload(rtl: true, words: widgetWords, days: [
        WidgetDay(day: day(0), hebrew: '', civil: '', items: [item('Daf Yomi', 'Sanhedrin 19', true, 0)]),
      ]);
      final today = (p['days'] as Map)['2026-11-19'] as Map;
      expect(p['rtl'], isTrue);
      expect(today['status'], 'All learned today');
      expect(today['next'], isNull);
    });
  });
}

String _learnedOf(int total) => ' of $total learned';
String _reviews(int n) => 'Chazarah · $n';
