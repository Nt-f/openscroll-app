import 'package:flutter_test/flutter_test.dart';
import 'package:openscroll/core/chazarah.dart';
import 'package:openscroll/state/learning_log.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 2026-11-15 is a Sunday.
final sunday = DateTime(2026, 11, 15);
DateTime day(int offset) => DateTime(sunday.year, sunday.month, sunday.day + offset);

LearnedUnit unit(int learned, {int? on, bool ends = false, String cal = 'dafyomi'}) =>
    LearnedUnit(calendar: cal, day: day(learned), on: on == null ? null : day(on), label: 'Berachos ${learned + 2}', book: 'Berachos', endsBook: ends);

List<ReviewItem> due(ReviewPlan plan, List<LearnedUnit> learned, int today, {Set<String> settled = const {}}) =>
    dueReviews(plan: plan, learned: learned, settled: settled.contains, today: day(today));

void main() {
  final plan = ReviewPlan(since: day(0));

  group('spacing', () {
    test('defaults to a day, a week and a month', () {
      expect(plan.spacing, [1, 7, 30]);
    });

    test('a unit is reviewed the day after, a week after, a month after', () {
      final learned = [unit(0)];
      expect(due(plan, learned, 0), isEmpty, reason: 'nothing on the day itself');
      expect(due(plan, learned, 1).single.interval, 1);
      expect(due(plan, learned, 7).single.interval, 7);
      expect(due(plan, learned, 30).single.interval, 30);
      expect(due(plan, learned, 30).single.due, day(30));
    });

    test('the spacing is edited, sorted and kept sensible', () {
      final p = ReviewPlan(spacing: [14, 3, 3, 0, 400], since: day(0));
      expect(p.spacing, [3, 14]);
      expect(due(p, [unit(0)], 2), isEmpty);
      expect(due(p, [unit(0)], 3).single.interval, 3);
    });

    test('nothing learned before the plan began is reviewed', () {
      final later = ReviewPlan(since: day(5));
      expect(due(later, [unit(3)], 4), isEmpty);
      expect(due(later, [unit(5)], 6).single.unit.day, day(5));
    });

    test('spacing counts from when a caught-up day was really learned', () {
      // Day 0's portion, learned on day 10: its first review is day 11.
      final learned = [unit(0, on: 10)];
      expect(due(plan, learned, 10), isEmpty);
      final r = due(plan, learned, 11).single;
      expect(r.interval, 1);
      expect(r.id, 'dafyomi|2026-11-15|1', reason: 'still known by the day it was assigned');
    });

    test('a review survives a clock change', () {
      // 2027-03-14 is the start of daylight saving time in the US: a local
      // day that is 23 hours long.
      final p = ReviewPlan(spacing: [7], since: DateTime(2027, 3, 1));
      final u = LearnedUnit(calendar: 'c', day: DateTime(2027, 3, 10), label: 'x');
      final r = dueReviews(plan: p, learned: [u], settled: (_) => false, today: DateTime(2027, 3, 17)).single;
      expect(r.due, DateTime(2027, 3, 17));
      expect(r.lateBy(DateTime(2027, 3, 17)), 0);
    });
  });

  group('roll-forward', () {
    test('a missed review stays, later each day', () {
      final r = due(plan, [unit(0)], 4).single;
      expect(r.interval, 1);
      expect(r.lateBy(day(4)), 3);
    });

    test('a later step supersedes a missed earlier one', () {
      // The day-after review was never done; a week on, only the week's is owed.
      expect(due(plan, [unit(0)], 7).map((r) => r.interval), [7]);
    });

    test('done or skipped, a review is gone until its next step', () {
      final learned = [unit(0)];
      final settled = {'dafyomi|2026-11-15|1'};
      expect(due(plan, learned, 2, settled: settled), isEmpty);
      expect(due(plan, learned, 7, settled: settled).single.interval, 7);
    });

    test('a review too long missed lapses quietly', () {
      final p = ReviewPlan(spacing: [1], since: day(0));
      expect(due(p, [unit(0)], 1 + spacedLapse), hasLength(1));
      expect(due(p, [unit(0)], 2 + spacedLapse), isEmpty);
    });

    test('oldest due first', () {
      final r = due(plan, [unit(5), unit(0), unit(3)], 6);
      expect(r.map((r) => r.unit.day), [day(0), day(3), day(5)]);
    });
  });

  group('whole masechta', () {
    final whole = ReviewPlan(spaced: false, whole: true, since: day(0));

    test('only once the last unit is learned, the day after', () {
      expect(due(whole, [unit(0), unit(1)], 5), isEmpty);
      final r = due(whole, [unit(0), unit(1, ends: true)], 2).single;
      expect(r.kind, ReviewKind.whole);
      expect(r.id, 'dafyomi|2026-11-16|w');
      expect(due(whole, [unit(1, ends: true)], 1), isEmpty);
    });

    test('spaced and whole together', () {
      final both = ReviewPlan(whole: true, since: day(0));
      expect(due(both, [unit(0, ends: true)], 1).map((r) => r.kind), [ReviewKind.spaced, ReviewKind.whole]);
    });

    test('lapses later than a single portion does', () {
      expect(due(whole, [unit(0, ends: true)], 1 + wholeLapse), hasLength(1));
      expect(due(whole, [unit(0, ends: true)], 2 + wholeLapse), isEmpty);
    });
  });

  group('backlog', () {
    test('at most a handful shown, the freshest, the rest held to skip', () {
      final learned = [for (var i = 0; i < 7; i++) unit(i)];
      final all = due(plan, learned, 7);
      // Day 0's week-review and days 1–6's day-after reviews.
      expect(all, hasLength(7));
      final board = capBacklog(all, cap: 3, today: day(7));
      expect(board.shown.map((r) => r.lateBy(day(7))), [1, 0, 0]);
      expect(board.held, hasLength(4));
      expect(board.held.map((r) => r.unit.day), [day(1), day(2), day(3), day(4)]);
    });

    test('nothing held when the list is short', () {
      final board = capBacklog(due(plan, [unit(0)], 1), today: day(1));
      expect(board.shown, hasLength(1));
      expect(board.held, isEmpty);
    });

    test('skipping the held reviews clears them, and the next step still comes', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      var now = day(7);
      final log = LearningLog(prefs, clock: () => now);
      final learned = [for (var i = 0; i < 7; i++) unit(i)];
      bool settled(String id) => log.isSettled(id);
      final board = capBacklog(dueReviews(plan: plan, learned: learned, settled: settled, today: now), cap: 3, today: now);
      log.settle(board.held.map((r) => r.id), done: false);
      expect(dueReviews(plan: plan, learned: learned, settled: settled, today: now), hasLength(3));
      expect(log.isSkipped(board.held.first.id), isTrue);
      // A week later, day 1's week-review is owed all the same.
      now = day(8);
      expect(dueReviews(plan: plan, learned: learned, settled: settled, today: now).map((r) => (r.unit.day, r.interval)), contains((day(1), 7)));
    });
  });

  group('the log', () {
    late SharedPreferences prefs;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
    });

    test('a review ticked in the reader is done, and stays so after a restart', () {
      final log = LearningLog(prefs, clock: () => day(3));
      log.noteDone('${reviewPrefix}dafyomi|2026-11-15|1', day(3), true);
      expect(log.doneOn('dafyomi|2026-11-15|1'), day(3));
      expect(LearningLog(prefs, clock: () => day(3)).doneOn('dafyomi|2026-11-15|1'), day(3));
    });

    test('remembers the day a past day was really ticked', () {
      final log = LearningLog(prefs, clock: () => day(4));
      log.noteDone('dafyomi', day(1), true);
      log.noteDone('dafyomi', day(4), true);
      expect(log.learnedOn('dafyomi', day(1)), day(4));
      expect(log.learnedOn('dafyomi', day(4)), isNull, reason: 'ticked on its own day');
      log.noteDone('dafyomi', day(1), false);
      expect(log.learnedOn('dafyomi', day(1)), isNull);
    });

    test('plans persist; an empty one is no plan', () {
      final log = LearningLog(prefs, clock: () => day(0));
      log.setPlan('dafyomi', ReviewPlan(spacing: [2, 9], whole: true, since: day(0)));
      final again = LearningLog(prefs, clock: () => day(0)).planFor('dafyomi')!;
      expect(again.spacing, [2, 9]);
      expect(again.whole, isTrue);
      expect(again.since, day(0));
      log.setPlan('dafyomi', ReviewPlan(spaced: false, since: day(0)));
      expect(log.planFor('dafyomi'), isNull);
    });
  });
}
