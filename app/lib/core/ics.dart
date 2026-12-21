import 'dart:convert';

import 'schedules.dart';

/// One all-day entry in a calendar file.
class IcsEvent {
  const IcsEvent({required this.uid, required this.date, required this.summary, this.description = ''});

  /// Stable across exports, so a calendar that imports the file twice
  /// updates its entries instead of doubling them.
  final String uid;
  final DateTime date;
  final String summary;
  final String description;
}

String _date(DateTime d) => '${d.year.toString().padLeft(4, '0')}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}';

String _stamp(DateTime t) {
  final u = t.toUtc();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${_date(u)}T${two(u.hour)}${two(u.minute)}${two(u.second)}Z';
}

/// A TEXT value as RFC 5545 §3.3.11 writes it: backslash first, so the
/// escapes that follow are not themselves escaped.
String icsEscape(String text) => text
    .replaceAll(r'\', r'\\')
    .replaceAll(';', r'\;')
    .replaceAll(',', r'\,')
    .replaceAll(RegExp(r'\r\n|\r|\n'), r'\n');

/// Folds one content line at 75 octets (RFC 5545 §3.1): each continuation
/// starts with a space, which counts toward its 75. Cuts fall between
/// characters, never inside a UTF-8 sequence, so a Hebrew name or an en dash
/// survives a calendar that decodes line by line.
List<String> icsFold(String line) {
  final out = <String>[];
  final current = StringBuffer();
  var octets = 0;
  for (final rune in line.runes) {
    final char = String.fromCharCode(rune);
    final size = utf8.encode(char).length;
    if (octets + size > 75) {
      out.add(current.toString());
      current
        ..clear()
        ..write(' ');
      octets = 1;
    }
    current.write(char);
    octets += size;
  }
  out.add(current.toString());
  return out;
}

/// A whole calendar: CRLF after every line, the last included.
String icsCalendar(List<IcsEvent> events, {required String name, required DateTime now}) {
  final lines = <String>[
    'BEGIN:VCALENDAR',
    'VERSION:2.0',
    'PRODID:-//OpenScroll//Learning schedule//EN',
    'CALSCALE:GREGORIAN',
    'METHOD:PUBLISH',
    'X-WR-CALNAME:${icsEscape(name)}',
    for (final e in events) ...[
      'BEGIN:VEVENT',
      'UID:${e.uid}',
      'DTSTAMP:${_stamp(now)}',
      'DTSTART;VALUE=DATE:${_date(e.date)}',
      // All-day: the end is exclusive, the next day.
      'DTEND;VALUE=DATE:${_date(DateTime(e.date.year, e.date.month, e.date.day + 1))}',
      'SUMMARY:${icsEscape(e.summary)}',
      if (e.description.isNotEmpty) 'DESCRIPTION:${icsEscape(e.description)}',
      'TRANSP:TRANSPARENT',
      'END:VEVENT',
    ],
    'END:VCALENDAR',
  ];
  final out = StringBuffer();
  for (final line in lines) {
    for (final part in icsFold(line)) {
      out
        ..write(part)
        ..write('\r\n');
    }
  }
  return out.toString();
}

/// How far ahead a schedule is exported.
enum IcsSpan { days30, untilFinish }

/// A schedule's assignments from [from] on, one event per learning day; days
/// off and non-learning weekdays have none, as they have no assignment.
///
/// [IcsSpan.untilFinish] runs to the projected last day, capped at
/// [maxDays] so a schedule that never ends cannot run forever.
List<IcsEvent> scheduleEvents(ScheduleEngine engine, {required DateTime from, IcsSpan span = IcsSpan.days30, int maxDays = 365 * 5}) {
  final s = engine.schedule;
  final start = dateOnly(from);
  final DateTime last;
  switch (span) {
    case IcsSpan.days30:
      last = DateTime(start.year, start.month, start.day + 29);
    case IcsSpan.untilFinish:
      final finish = engine.projectedFinish;
      final cap = DateTime(start.year, start.month, start.day + maxDays - 1);
      last = finish == null || finish.isAfter(cap) ? cap : finish;
  }
  return [
    for (var d = start; !d.isAfter(last); d = DateTime(d.year, d.month, d.day + 1))
      if (engine.assignmentFor(d) case final a?)
        IcsEvent(
          uid: '${s.id}-${_date(d)}@openscroll',
          date: d,
          summary: s.name.isEmpty ? a.label : '${s.displayName}: ${a.label}',
        ),
  ];
}

/// A file name for the export: the schedule's name, safe on every system.
String icsFileName(String name) {
  final safe = name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '').replaceAll(RegExp(r'\s+'), ' ').trim();
  return '${safe.isEmpty ? 'schedule' : safe}.ics';
}
