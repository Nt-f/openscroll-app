import 'chazarah.dart' show daysBetween;
import 'schedules.dart' show dateOnly, dayKey;

/// Learning statistics: engaged time, streaks and pace. Pure — every clock
/// reading comes in as an argument — so the tests can walk through time.

/// Counts engaged reading time from activity timestamps.
///
/// The reader is engaged while it is on screen and something has happened
/// lately: each gap between two signs of life (a scroll, a tap, a key, the
/// page coming into view) counts in full up to [idle], and no further. A
/// page left open on the table stops counting [idle] after the last touch,
/// rather than running up hours — the same rule the web app's siyum log used.
/// No timer: nothing is counted between events, so a test can drive it with
/// plain timestamps and a widget test leaves no timer pending.
class EngagementClock {
  EngagementClock({this.idle = const Duration(minutes: 2)});

  final Duration idle;
  DateTime? _last;
  Duration _pending = Duration.zero;

  bool get running => _last != null;

  /// Counted and not yet taken.
  Duration get pending => _pending;

  /// The reader came into view (or the app to the foreground): that is
  /// itself a sign of life.
  void start(DateTime now) => _last ??= now;

  void activity(DateTime now) {
    final last = _last;
    if (last == null) return;
    _credit(last, now);
    _last = now;
  }

  /// The reader left the screen: count up to now, then stop.
  void stop(DateTime now) {
    final last = _last;
    if (last == null) return;
    _credit(last, now);
    _last = null;
  }

  void _credit(DateTime from, DateTime to) {
    final gap = to.difference(from);
    if (gap.isNegative) return; // a clock set back
    _pending += gap > idle ? idle : gap;
  }

  /// Hands over what has been counted.
  Duration take() {
    final out = _pending;
    _pending = Duration.zero;
    return out;
  }
}

/// The current and longest runs of consecutive days in [days]. The current
/// run ends today, or yesterday while today is not yet done.
({int current, int longest}) streaks(Iterable<DateTime> days, DateTime today) {
  final keys = {for (final d in days) dayKey(d)};
  if (keys.isEmpty) return (current: 0, longest: 0);
  final sorted = {for (final d in days) dateOnly(d)}.toList()..sort();
  var longest = 0, run = 0;
  DateTime? prev;
  for (final d in sorted) {
    run = prev != null && DateTime(prev.year, prev.month, prev.day + 1) == d ? run + 1 : 1;
    if (run > longest) longest = run;
    prev = d;
  }
  var d = dateOnly(today);
  if (!keys.contains(dayKey(d))) d = DateTime(d.year, d.month, d.day - 1);
  var current = 0;
  while (keys.contains(dayKey(d))) {
    current++;
    d = DateTime(d.year, d.month, d.day - 1);
  }
  return (current: current, longest: longest);
}

/// When [remaining] units will be done at the pace of the last stretch:
/// [done] units over [windowDays] days. Null when nothing was done in the
/// window (no pace, no promise); today when nothing remains.
///
/// This is the reader's pace, not the plan's: a schedule's own projected
/// finish assumes every day is kept, which is the question this answers.
DateTime? projectFinish({required int remaining, required int done, required int windowDays, required DateTime today}) {
  final day = dateOnly(today);
  if (remaining <= 0) return day;
  if (done <= 0 || windowDays <= 0) return null;
  // Days needed, rounded up: 10 units at 3 a day take 4 days, and the first
  // of them is today.
  final days = (remaining * windowDays / done).ceil();
  return DateTime(day.year, day.month, day.day + days - 1);
}

/// The window a pace is measured over: the last [days] days, or fewer if the
/// learning began more recently, ending today. At least one day.
int paceWindow(DateTime began, DateTime today, {int days = 28}) {
  final since = daysBetween(began, today) + 1;
  return since < 1 ? 1 : (since < days ? since : days);
}

/// Where a daily programme's current stretch ends, scanning its calendar
/// forward from [today]: the last day of the current book (a masechta, a
/// sefer), and — for programmes whose cycle opens with [cycleFirst]
/// (Berachos, for the Talmud and Mishnah) — the last day of the cycle.
///
/// [readingOn] gives the day's book and position, or null past the end of the
/// table. A book "ends" when the next day reads another book or, with
/// [restarts], the same book from an earlier place (a single-book programme
/// starting over). Not for the Talmud: Oraysa's Friday review goes back to
/// the week's first daf without the masechta ending.
({DateTime? bookEnd, DateTime? cycleEnd, String book}) programmeEnds({
  required ({String book, int? position})? Function(DateTime day) readingOn,
  required DateTime today,
  required bool Function(String a, String b) same,
  String? cycleFirst,
  bool restarts = true,
  int horizonDays = 365 * 9,
}) {
  final start = dateOnly(today);
  final first = readingOn(start);
  if (first == null) return (bookEnd: null, cycleEnd: null, book: '');
  DateTime? bookEnd, cycleEnd;
  var prev = first;
  for (var i = 1; i <= horizonDays; i++) {
    final d = DateTime(start.year, start.month, start.day + i);
    final r = readingOn(d);
    if (r == null) break;
    final yesterday = DateTime(d.year, d.month, d.day - 1);
    final newBook = !same(r.book, prev.book) || (restarts && r.position != null && prev.position != null && r.position! < prev.position!);
    if (bookEnd == null && newBook) bookEnd = yesterday;
    if (cycleFirst != null && same(r.book, cycleFirst) && !same(prev.book, cycleFirst)) {
      cycleEnd = yesterday;
      break;
    }
    if (bookEnd != null && cycleFirst == null) break;
    prev = r;
  }
  return (bookEnd: bookEnd, cycleEnd: cycleEnd, book: first.book);
}

/// Learning days (for a daily programme, every calendar day) between today
/// and [end], inclusive. Zero once [end] has passed.
int daysThrough(DateTime today, DateTime end) {
  final n = daysBetween(today, end) + 1;
  return n < 0 ? 0 : n;
}
