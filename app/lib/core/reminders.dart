import 'rest_days.dart';
import 'schedules.dart' show dateOnly, dayKey;

/// Daily reminders, planned.
///
/// Pure, like the schedule engine: the clock, the day's learning and what is
/// ticked come in, the notifications to schedule go out, so the rules are
/// tested with a fixed `now` and nothing here touches a plugin
/// (state/reminder_service.dart does).
///
/// Each reminder names that day's reading ("Daf Yomi: Sanhedrin 19"), so it
/// cannot be one repeating notification: each day is scheduled on its own, a
/// short way ahead, and the plan is made again whenever something it depends
/// on changes (a tick, a setting, a schedule, the day).

/// One reading of a day, as a reminder names it.
class DueReading {
  const DueReading({required this.calendar, required this.name, required this.reference});

  /// The id ticks are stored under.
  final String calendar;

  /// The programme or schedule, as the interface names it: "Daf Yomi".
  final String name;

  /// "Sanhedrin 19".
  final String reference;

  /// "Daf Yomi: Sanhedrin 19".
  String get line => '$name: $reference';
}

/// A notification to schedule.
class PlannedReminder {
  const PlannedReminder({required this.at, required this.title, required this.body, required this.link});

  /// Wall-clock time on the device: the service places it in the local zone.
  final DateTime at;
  final String title, body;

  /// What a tap opens (see [learnLink], [todayLink]).
  final String link;

  @override
  String toString() => '$at $title — $body ($link)';
}

/// The words of a reminder, in the interface's language.
class ReminderWords {
  const ReminderWords({required this.tapToOpen, required this.notYetLearned});

  /// Under a reading's own reminder: "Tap to open it."
  final String tapToOpen;

  /// The catch-all reminder's title: "Not learned yet today".
  final String notYetLearned;
}

/// Opens Today.
const todayLink = 'openscroll://today';

/// Opens [calendar]'s learning of [day] in the reader. The reading is found
/// again when tapped, as the Today page finds it: a programme's reading only
/// resolves to a volume against the catalog and the account.
String learnLink(String calendar, DateTime day) =>
    Uri(scheme: 'openscroll', host: 'learn', queryParameters: {'cal': calendar, 'day': dayKey(day)}).toString();

/// A link from [learnLink] or [todayLink]; null for anything else.
({String? calendar, DateTime? day})? parseLink(String? link) {
  final uri = link == null ? null : Uri.tryParse(link);
  if (uri == null || uri.scheme != 'openscroll') return null;
  if (uri.host == 'today') return (calendar: null, day: null);
  if (uri.host != 'learn') return null;
  final cal = uri.queryParameters['cal'];
  final day = DateTime.tryParse(uri.queryParameters['day'] ?? '');
  if (cal == null || cal.isEmpty || day == null) return (calendar: null, day: null);
  return (calendar: cal, day: dateOnly(day));
}

/// The latest a reminder fires on the day before Shabbos or Yom Tov, in
/// minutes after midnight.
///
/// The day begins at nightfall, so a 21:00 reminder on Friday is a
/// reminder on Shabbos. The app knows no location and so no candle-lighting
/// time; candles are lit before 15:00 in a northern winter, and noon leaves
/// room everywhere people live. A later reminder is brought forward to noon
/// rather than dropped: Friday's learning still wants its reminder.
const erevCutoff = 12 * 60;

/// How many days ahead are scheduled. The plan is remade each time the app
/// opens, so this only has to outlast a few days of not opening it.
const reminderDays = 7;

/// At most this many are pending: iOS keeps only the last 64 scheduled, and
/// a few are left for anything else.
const reminderCap = 60;

/// The reminders from [now] for [days] days.
///
/// [times] is the calendar → minutes-after-midnight of each reading's own
/// reminder; [catchAll], if set, is "remind me if I haven't learned by…",
/// which names what is still unticked then and is not sent once all is. A
/// reading already ticked for its day is not reminded of, so a tick (or
/// learning ahead) silences it once the plan is remade. With [quietOnRestDays],
/// nothing is sent on Shabbos or Yom Tov, and the day before stops at
/// [erevCutoff].
List<PlannedReminder> planReminders({
  required DateTime now,
  required Map<String, int> times,
  int? catchAll,
  required bool quietOnRestDays,
  required List<DueReading> Function(DateTime day) readingsOn,
  required bool Function(String calendar, DateTime day) isDone,
  required String Function(DateTime day) hebrewDate,
  required ReminderWords words,
  int days = reminderDays,
  int cap = reminderCap,
}) {
  if (times.isEmpty && catchAll == null) return const [];
  final out = <PlannedReminder>[];
  final today = dateOnly(now);
  for (var i = 0; i < days; i++) {
    final day = DateTime(today.year, today.month, today.day + i);
    if (quietOnRestDays && isRestDay(day, hebrewDate)) continue;
    final erev = quietOnRestDays && isErevRestDay(day, hebrewDate);
    DateTime? at(int minutes) {
      final m = erev && minutes > erevCutoff ? erevCutoff : minutes;
      final t = DateTime(day.year, day.month, day.day, m ~/ 60, m % 60);
      return t.isAfter(now) ? t : null;
    }

    final due = readingsOn(day).where((r) => !isDone(r.calendar, day)).toList();
    if (due.isEmpty) continue;
    for (final r in due) {
      final minutes = times[r.calendar];
      if (minutes == null) continue;
      final t = at(minutes);
      if (t == null) continue;
      out.add(PlannedReminder(at: t, title: r.line, body: words.tapToOpen, link: learnLink(r.calendar, day)));
    }
    if (catchAll != null) {
      final t = at(catchAll);
      if (t != null) {
        out.add(PlannedReminder(
          at: t,
          title: words.notYetLearned,
          body: due.map((r) => r.line).join(' · '),
          // One reading left opens it; several open Today, where they all are.
          link: due.length == 1 ? learnLink(due.single.calendar, day) : todayLink,
        ));
      }
    }
  }
  out.sort((a, b) => a.at.compareTo(b.at));
  return out.length > cap ? out.sublist(0, cap) : out;
}
