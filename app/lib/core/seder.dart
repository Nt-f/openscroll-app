import 'catalog.dart';
import 'daily_learning.dart';
import 'schedules.dart';

/// One item of a day's learning: a followed programme's reading, or a
/// schedule's portion.
///
/// The Today page, the home-screen widget and the reminders all ask "what is
/// the seder on this day", and must agree: one function answers, with no
/// BuildContext, so the parts that run outside a page can use it too.
sealed class SederEntry {
  /// The id ticks are stored under: 'dafyomi', 'custom:…'.
  String get calendar;

  /// As printed: "Sanhedrin 19", "Shabbos 12a–13b".
  String get reference;
}

class ProgrammeEntry extends SederEntry {
  ProgrammeEntry(this.category, this.reading);
  final Category category;
  final DailyReading reading;

  @override
  String get calendar => reading.calendar;
  @override
  String get reference => reading.reference;
}

class ScheduleEntry extends SederEntry {
  ScheduleEntry(this.schedule, this.engine, this.assignment);
  final LearningSchedule schedule;
  final ScheduleEngine engine;
  final Assignment assignment;

  @override
  String get calendar => schedule.calendar;
  @override
  String get reference => assignment.label;
}

/// The learning of [day]: the [followed] programmes in the order followed,
/// then each active schedule that has a portion that day (none on its days
/// off, before its start or once finished). [isDone] is the library's tick
/// for a calendar on a day; [today] anchors the schedules' catch-up rules.
List<SederEntry> sederFor({
  required LearningTable table,
  required List<String> followed,
  required List<LearningSchedule> schedules,
  required bool Function(String calendar, DateTime day) isDone,
  required DateTime day,
  required DateTime today,
}) {
  final programs = todaysReadings(table, day).where((r) => followed.contains(r.$2.calendar)).toList()
    ..sort((a, b) => followed.indexOf(a.$2.calendar).compareTo(followed.indexOf(b.$2.calendar)));
  return [
    for (final (c, r) in programs) ProgrammeEntry(c, r),
    for (final s in schedules)
      if (ScheduleEngine(s, isDoneOn: (x) => isDone(s.calendar, x), today: today) case final e)
        if (e.assignmentFor(day) case final a?) ScheduleEntry(s, e, a),
  ];
}
