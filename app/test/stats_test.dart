import 'package:flutter_test/flutter_test.dart';
import 'package:openscroll/core/daily_learning.dart' show oraysaReading, sameBook;
import 'package:openscroll/core/stats.dart';
import 'package:openscroll/state/learning_log.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 2026-11-15 is a Sunday.
final sunday = DateTime(2026, 11, 15);
DateTime day(int offset) => DateTime(sunday.year, sunday.month, sunday.day + offset);
DateTime at(int seconds) => DateTime(2026, 11, 15, 9).add(Duration(seconds: seconds));

void main() {
  group('engaged time', () {
    test('counts the time between signs of life', () {
      final c = EngagementClock()..start(at(0));
      c.activity(at(30));
      c.activity(at(70));
      c.stop(at(100));
      expect(c.take(), const Duration(seconds: 100));
      expect(c.take(), Duration.zero, reason: 'taken once');
    });

    test('a gap counts only up to the idle cutoff', () {
      final c = EngagementClock()..start(at(0));
      c.activity(at(10));
      // Walked away for half an hour, then scrolled again.
      c.activity(at(10 + 1800));
      c.activity(at(10 + 1800 + 20));
      expect(c.take(), const Duration(seconds: 10 + 120 + 20));
    });

    test('a page left open stops counting two minutes after the last touch', () {
      final c = EngagementClock()..start(at(0));
      c.activity(at(60));
      c.stop(at(60 + 3600));
      expect(c.take(), const Duration(seconds: 60 + 120));
    });

    test('nothing counts while hidden or in the background', () {
      final c = EngagementClock()..start(at(0));
      c.stop(at(40));
      // Activity while stopped (the app in the background) is ignored…
      c.activity(at(100));
      c.activity(at(160));
      expect(c.running, isFalse);
      // …and counting starts again from coming back, not from going away.
      c.start(at(1000));
      c.stop(at(1030));
      expect(c.take(), const Duration(seconds: 70));
    });

    test('a clock set back counts nothing', () {
      final c = EngagementClock()..start(at(100));
      c.activity(at(50));
      c.stop(at(60));
      expect(c.take(), const Duration(seconds: 10));
    });

    test('the cutoff is adjustable', () {
      final c = EngagementClock(idle: const Duration(seconds: 30))..start(at(0));
      c.stop(at(90));
      expect(c.take(), const Duration(seconds: 30));
    });
  });

  group('time log', () {
    late SharedPreferences prefs;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
    });

    test('sums per day per book', () {
      final log = LearningLog(prefs, clock: () => day(2));
      log.addTime('talmud-bavli:berachos', 'Berachos', const Duration(minutes: 5), at: day(0));
      log.addTime('talmud-bavli:berachos', 'Berachos', const Duration(minutes: 7), at: day(0));
      log.addTime('talmud-bavli:shabbos', 'Shabbos', const Duration(minutes: 3), at: day(2));
      expect(log.secondsOn(day(0)), 12 * 60);
      expect(log.secondsBetween(day(0), day(2)), 15 * 60);
      expect(log.secondsBetween(day(1), day(2)), 3 * 60);
      expect(log.secondsByBook(from: day(0), to: day(0)), {'talmud-bavli:berachos': 12 * 60});
      expect(log.titleOf('talmud-bavli:shabbos'), 'Shabbos');
    });

    test('old days fold into the book total and are pruned', () {
      final log = LearningLog(prefs, clock: () => day(0));
      log.addTime('talmud-bavli:berachos', 'Berachos', const Duration(minutes: 10), at: day(0));
      log.addTime('talmud-bavli:berachos', 'Berachos', const Duration(minutes: 4), at: day(LearningLog.keepDays));
      // A year and more on, the first day is folded away.
      final later = LearningLog(prefs, clock: () => day(LearningLog.keepDays + 5));
      expect(later.secondsOn(day(0)), 0);
      expect(later.secondsOn(day(LearningLog.keepDays)), 4 * 60);
      expect(later.secondsByBook(), {'talmud-bavli:berachos': 14 * 60});
      expect(later.books['talmud-bavli:berachos']!.folded, 10 * 60);
      expect(prefs.getString('openscroll.learning-log.v1'), isNot(contains('2026-11-15')));
    });

    test('under a second is nothing', () {
      final log = LearningLog(prefs, clock: () => day(0));
      log.addTime('a:b', 'B', const Duration(milliseconds: 900));
      expect(log.secondsOn(day(0)), 0);
    });
  });

  group('streaks', () {
    test('current runs to today, or yesterday while today is not done', () {
      final days = [day(0), day(1), day(2), day(4), day(5)];
      expect(streaks(days, day(5)), (current: 2, longest: 3));
      expect(streaks(days, day(6)), (current: 2, longest: 3), reason: 'today not yet done');
      expect(streaks(days, day(7)), (current: 0, longest: 3));
      expect(streaks(const [], day(0)), (current: 0, longest: 0));
    });

    test('duplicates and order do not matter', () {
      expect(streaks([day(2), day(0), day(1), day(1)], day(2)), (current: 3, longest: 3));
    });
  });

  group('projection', () {
    test('remaining units at the recent pace', () {
      // 10 left, 14 done in 7 days (2 a day): 5 days, today the first.
      expect(projectFinish(remaining: 10, done: 14, windowDays: 7, today: day(0)), day(4));
      // Half the days kept: twice as long.
      expect(projectFinish(remaining: 10, done: 7, windowDays: 14, today: day(0)), day(19));
    });

    test('a fraction of a day is a whole day', () {
      expect(projectFinish(remaining: 10, done: 3, windowDays: 1, today: day(0)), day(3));
    });

    test('no pace, no promise; nothing left, done today', () {
      expect(projectFinish(remaining: 10, done: 0, windowDays: 28, today: day(0)), isNull);
      expect(projectFinish(remaining: 0, done: 0, windowDays: 28, today: day(0)), day(0));
    });

    test('a programme kept every day finishes on its own last day', () {
      final end = day(100);
      final remaining = daysThrough(day(0), end);
      expect(projectFinish(remaining: remaining, done: 28, windowDays: 28, today: day(0)), end);
    });

    test('with today already learned, what is left starts tomorrow', () {
      final end = day(100);
      final tomorrow = day(1);
      expect(projectFinish(remaining: daysThrough(tomorrow, end), done: 28, windowDays: 28, today: tomorrow), end);
    });

    test('Oraysa’s Friday review does not end the masechta', () {
      // Its Friday and Shabbos readings go back to the week's first amud.
      final start = DateTime(2026, 11, 15);
      final ends = programmeEnds(
        readingOn: (d) {
          final r = oraysaReading(d);
          return r == null ? null : (book: r.masechta, position: r.daf);
        },
        today: start,
        same: sameBook,
        restarts: false,
      );
      final book = oraysaReading(start)!.masechta;
      expect(sameBook(oraysaReading(ends.bookEnd!)!.masechta, book), isTrue);
      final next = DateTime(ends.bookEnd!.year, ends.bookEnd!.month, ends.bookEnd!.day + 1);
      expect(sameBook(oraysaReading(next)!.masechta, book), isFalse, reason: 'the day after is another masechta');
    });

    test('the window is the last four weeks, or since the start', () {
      expect(paceWindow(day(0), day(0)), 1);
      expect(paceWindow(day(0), day(9)), 10);
      expect(paceWindow(day(0), day(90)), 28);
    });

    test('where a programme’s book and cycle end', () {
      // Berachos for days 0–3, Shabbos 4–6, then Berachos again from day 7.
      ({String book, int? position}) reading(DateTime d) {
        final i = d.difference(day(0)).inDays % 7;
        return i < 4 ? (book: 'Berachos', position: i + 2) : (book: 'Shabbos', position: i - 2);
      }

      final ends = programmeEnds(readingOn: reading, today: day(1), same: (a, b) => a == b, cycleFirst: 'Berachos');
      expect(ends.book, 'Berachos');
      expect(ends.bookEnd, day(3));
      expect(ends.cycleEnd, day(6));
      final single = programmeEnds(readingOn: reading, today: day(4), same: (a, b) => a == b);
      expect(single.bookEnd, day(6));
      expect(single.cycleEnd, isNull);
    });

    test('a single-book programme ends where it starts over', () {
      ({String book, int? position}) reading(DateTime d) => (book: 'Kitzur', position: d.difference(day(0)).inDays % 5 + 1);
      expect(programmeEnds(readingOn: reading, today: day(1), same: (a, b) => a == b).bookEnd, day(4));
    });
  });
}
