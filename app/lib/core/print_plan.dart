import 'rest_days.dart';
import 'schedules.dart' show dateOnly;

/// The coming days on which no device is used, to print their learning
/// before: the first run of Shabbos and Yom Tov days from [today] on (today
/// itself if it is one), every day of the run (a Yom Tov beside Shabbos
/// makes two or three). Empty if none comes within [lookAhead] days, which
/// never happens: there is a Shabbos every week.
List<DateTime> nextRestDays(DateTime today, String Function(DateTime day) hebrewDate, {int lookAhead = 14}) {
  final start = dateOnly(today);
  for (var i = 0; i <= lookAhead; i++) {
    final day = DateTime(start.year, start.month, start.day + i);
    if (!isRestDay(day, hebrewDate)) continue;
    final run = [day];
    while (true) {
      final next = DateTime(run.last.year, run.last.month, run.last.day + 1);
      if (!isRestDay(next, hebrewDate)) break;
      run.add(next);
    }
    return run;
  }
  return const [];
}

/// One day of a printed schedule.
class ScheduleRow {
  ScheduleRow(this.day, this.reading, {required this.rest});
  final DateTime day;

  /// What is learned that day; null on a day the schedule has none.
  final String? reading;

  /// Shabbos or Yom Tov: set apart on the page, as a luach sets them.
  final bool rest;
}

/// The schedule's days from [from] for [days] days, in order, each with
/// what [readingOn] says is learned on it.
List<ScheduleRow> scheduleRows({
  required DateTime from,
  required int days,
  required String? Function(DateTime day) readingOn,
  required String Function(DateTime day) hebrewDate,
}) {
  final start = dateOnly(from);
  return [
    for (var i = 0; i < days; i++)
      if (DateTime(start.year, start.month, start.day + i) case final day) ScheduleRow(day, readingOn(day), rest: isRestDay(day, hebrewDate)),
  ];
}

/// [rows] cut into runs of at most [size], each run starting a new week
/// where it can: a bookmark's face or a booklet's page shows whole weeks, so
/// a week is never split across two unless it alone is longer than [size].
List<List<ScheduleRow>> pagesOf(List<ScheduleRow> rows, int size) {
  final out = <List<ScheduleRow>>[];
  var page = <ScheduleRow>[];
  var week = <ScheduleRow>[];
  void closeWeek() {
    if (week.isEmpty) return;
    if (page.length + week.length > size && page.isNotEmpty) {
      out.add(page);
      page = [];
    }
    for (final r in week) {
      if (page.length == size) {
        out.add(page);
        page = [];
      }
      page.add(r);
    }
    week = [];
  }

  for (final r in rows) {
    // A week begins on Sunday.
    if (r.day.weekday == DateTime.sunday) closeWeek();
    week.add(r);
  }
  closeWeek();
  if (page.isNotEmpty) out.add(page);
  return out;
}
