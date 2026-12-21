import 'schedules.dart' show dateOnly, dayKey;

/// Chazarah: going back over what was learned.
///
/// Pure, like the schedule engine: what was learned and the day come in, the
/// reviews owed go out. Reviews are derived from ticks (the days a programme
/// or schedule was actually marked learned), never from the calendar alone,
/// so a day not learned is never reviewed and unticking a day takes its
/// reviews with it. Only what a review became (done or skipped) is stored.

/// How a programme or schedule is reviewed.
class ReviewPlan {
  ReviewPlan({List<int>? spacing, this.spaced = true, this.whole = false, required DateTime since})
      : spacing = normaliseSpacing(spacing ?? defaultSpacing),
        since = dateOnly(since);

  factory ReviewPlan.fromJson(Map<String, dynamic> j) => ReviewPlan(
        spacing: (j['sp'] as List?)?.map((e) => (e as num).toInt()).toList(),
        spaced: (j['s'] ?? true) as bool,
        whole: (j['w'] ?? false) as bool,
        since: DateTime.tryParse((j['from'] ?? '') as String) ?? DateTime.now(),
      );

  /// The day after, a week after, a month after: the classic first three
  /// steps of spaced review, and few enough to keep up with.
  static const defaultSpacing = [1, 7, 30];

  /// Days after learning each review falls on, ascending.
  List<int> spacing;

  /// Review each unit along [spacing].
  bool spaced;

  /// Review a whole masechta (or book) once its last unit is learned.
  bool whole;

  /// Learning before this day is not reviewed: turning chazarah on should
  /// not open with a year of reviews owed.
  DateTime since;

  bool get active => (spaced && spacing.isNotEmpty) || whole;

  Map<String, dynamic> toJson() => {'sp': spacing, 's': spaced, 'w': whole, 'from': dayKey(since)};

  /// Sorted, distinct, between a day and a year.
  static List<int> normaliseSpacing(Iterable<int> days) => (days.where((d) => d >= 1 && d <= 365).toSet().toList()..sort());
}

/// What one tick covered: the unit a programme or schedule assigned to [day],
/// marked learned on [on].
class LearnedUnit {
  LearnedUnit({required this.calendar, required DateTime day, DateTime? on, required this.label, this.book = '', this.endsBook = false, this.source})
      : day = dateOnly(day),
        on = dateOnly(on ?? day);

  final String calendar;

  /// The day whose portion this was, which is the day the tick is stored
  /// under. A review's identity hangs on it.
  final DateTime day;

  /// When it was actually learned: later than [day] for an owed day caught
  /// up. The spacing counts from here, so catching up on a fortnight does
  /// not make every one-day review a fortnight late.
  final DateTime on;

  /// "Berachos 12", "Kitzur 3:1-4".
  final String label;

  /// The masechta or book it belongs to.
  final String book;

  /// Whether this was the book's last unit, so learning it finished the book.
  final bool endsBook;

  /// Whatever opens it again (a DailyReading, an Assignment); the UI's.
  final Object? source;
}

enum ReviewKind { spaced, whole }

/// One review owed.
class ReviewItem {
  ReviewItem({required this.unit, required this.kind, required this.step, required this.interval, required this.due});

  final LearnedUnit unit;
  final ReviewKind kind;

  /// Index into the plan's spacing; -1 for a whole-book review.
  final int step;

  /// Days after learning (for a spaced review).
  final int interval;
  final DateTime due;

  /// Stable across rebuilds and edits of the plan's other steps:
  /// `calendar|yyyy-mm-dd|7`, or `…|w` for the whole book.
  String get id => reviewId(unit.calendar, unit.day, kind == ReviewKind.whole ? 'w' : '$interval');

  /// What the reader tracks the review under, so finishing it in the reader
  /// ticks the review and not the day's own learning.
  String get learnCalendar => '$reviewPrefix$id';

  int lateBy(DateTime today) => daysBetween(due, today);
}

const reviewPrefix = 'review:';

String reviewId(String calendar, DateTime day, String step) => '$calendar|${dayKey(day)}|$step';

/// The day a review id's unit was learned under, for pruning.
DateTime? reviewDay(String id) {
  final parts = id.split('|');
  return parts.length < 3 ? null : DateTime.tryParse(parts[parts.length - 2]);
}

DateTime _plus(DateTime d, int days) => DateTime(d.year, d.month, d.day + days);

/// Whole days from [from] to [to], counted on the calendar: a local
/// difference across a clock change is 23 or 25 hours, and `inDays` of 23
/// hours is 0.
int daysBetween(DateTime from, DateTime to) =>
    DateTime.utc(to.year, to.month, to.day).difference(DateTime.utc(from.year, from.month, from.day)).inDays;

/// How long a missed review stays on the list before it quietly lapses.
/// Rolling forward is forgiving, but a review a month late is a new learning,
/// not a review, and an ever-growing list is what makes people stop.
const spacedLapse = 14;
const wholeLapse = 45;

/// How far back learning can still owe a review under [plan].
int lookbackDays(ReviewPlan plan) {
  final spaced = plan.spaced && plan.spacing.isNotEmpty ? plan.spacing.last + spacedLapse : 0;
  final whole = plan.whole ? 1 + wholeLapse : 0;
  return spaced > whole ? spaced : whole;
}

/// The reviews owed today under [plan] for what was [learned].
///
/// Missed reviews roll forward: one not done on its day stays until it is
/// done or skipped, or a later step of the same unit falls due (which
/// supersedes it — reviewing after a week covers the review after a day), or
/// it is [spacedLapse] days late. [settled] says whether a review id was done
/// or skipped. Oldest due first.
List<ReviewItem> dueReviews({required ReviewPlan plan, required Iterable<LearnedUnit> learned, required bool Function(String id) settled, required DateTime today}) {
  final now = dateOnly(today);
  final out = <ReviewItem>[];
  for (final u in learned) {
    if (u.on.isBefore(plan.since) || u.on.isAfter(now)) continue;
    if (plan.spaced) {
      // The latest step already due is the only one that can be owed.
      ReviewItem? latest;
      for (var i = 0; i < plan.spacing.length; i++) {
        final due = _plus(u.on, plan.spacing[i]);
        if (due.isAfter(now)) break;
        latest = ReviewItem(unit: u, kind: ReviewKind.spaced, step: i, interval: plan.spacing[i], due: due);
      }
      if (latest != null && !settled(latest.id) && latest.lateBy(now) <= spacedLapse) out.add(latest);
    }
    if (plan.whole && u.endsBook) {
      final item = ReviewItem(unit: u, kind: ReviewKind.whole, step: -1, interval: 1, due: _plus(u.on, 1));
      if (!item.due.isAfter(now) && !settled(item.id) && item.lateBy(now) <= wholeLapse) out.add(item);
    }
  }
  // Fully ordered (Dart's sort is not stable), so the list never shuffles.
  out.sort((a, b) {
    var c = a.due.compareTo(b.due);
    if (c == 0) c = a.unit.calendar.compareTo(b.unit.calendar);
    if (c == 0) c = a.unit.day.compareTo(b.unit.day);
    return c != 0 ? c : a.kind.index.compareTo(b.kind.index);
  });
  return out;
}

/// The reviews to show and the ones held back, at most [cap] shown. The
/// freshest are shown first: they are the ones a review still helps most,
/// and the held-back rest can be skipped in one go.
({List<ReviewItem> shown, List<ReviewItem> held}) capBacklog(List<ReviewItem> due, {int cap = 4, required DateTime today}) {
  if (due.length <= cap) return (shown: due, held: const []);
  final order = {for (var i = 0; i < due.length; i++) due[i]: i};
  final byFreshness = [...due]..sort((a, b) {
      final c = a.lateBy(today).compareTo(b.lateBy(today));
      return c != 0 ? c : order[b]!.compareTo(order[a]!);
    });
  final shown = byFreshness.take(cap).toSet();
  return (shown: [for (final r in due) if (shown.contains(r)) r], held: [for (final r in due) if (!shown.contains(r)) r]);
}
