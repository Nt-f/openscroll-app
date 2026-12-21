import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/reminders.dart' show parseLink;
import '../core/schedules.dart';
import '../state/library.dart';
import '../state/schedules.dart';
import '../state/session.dart';
import 'chazarah.dart' show programmeReading, programmeShelf;
import 'learning.dart';
import 'schedule_pages.dart' show openAssignment;

/// Opens what a home-screen widget row or a reminder links to
/// (core/reminders.dart): Today, and over it the day's reading, found again
/// now as the Today page would find it. Tracked as from Today, so reaching
/// its end ticks the day.
///
/// [context] must sit under the router and the app's providers (the root
/// navigator's will do). A reading that no longer exists (a schedule
/// deleted, a programme past the luach's range) leaves Today showing.
void openLearningLink(BuildContext context, String link) {
  final parsed = parseLink(link);
  if (parsed == null) return;
  GoRouter.of(context).go('/');
  final calendar = parsed.calendar, day = parsed.day;
  if (calendar == null || day == null) return;
  if (calendar.startsWith('custom:')) {
    final s = context.read<ScheduleStore>().byId(calendar.substring('custom:'.length));
    if (s == null) return;
    final library = context.read<LibraryState>();
    final a = ScheduleEngine(s, isDoneOn: (d) => library.isDone(s.calendar, d), today: DateTime.now()).assignmentFor(day);
    if (a != null) openAssignment(context, s, a);
    return;
  }
  final c = programmeShelf(calendar);
  final r = c == null ? null : programmeReading(context.read<Session>().learning, c, calendar, day);
  if (c != null && r != null) openReading(context, c, r);
}
