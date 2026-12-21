import 'dart:math' as math;

import 'toc.dart';

/// What one step of a schedule is.
enum UnitKind {
  amud('Amud', 'Amudim'),
  daf('Daf', 'Dafim'),
  chapter('Chapter', 'Chapters'),
  section('Section', 'Sections'),
  siman('Siman', 'Simanim');

  const UnitKind(this.one, this.many);
  final String one, many;

  String count(int n) => '$n ${n == 1 ? one.toLowerCase() : many.toLowerCase()}';
}

/// The unit kinds that make sense for a shelf.
List<UnitKind> unitKindsFor(String categoryId) => switch (categoryId) {
      'talmud-bavli' || 'talmud-yerushalmi' => const [UnitKind.amud, UnitKind.daf, UnitKind.chapter],
      'halachah' => const [UnitKind.siman, UnitKind.chapter],
      _ => const [UnitKind.section, UnitKind.chapter],
    };

/// When a day is missed.
enum CatchUp {
  /// Every day keeps its own assignment; a missed day is owed.
  fixed,

  /// The schedule waits: a missed day's assignment moves to the next day.
  pushForward,
}

/// One step of a schedule: the files it covers in one volume, and its name.
class ScheduleUnit {
  const ScheduleUnit({required this.sku, required this.files, required this.label});

  factory ScheduleUnit.fromJson(Map<String, dynamic> j) =>
      ScheduleUnit(sku: j['s'] as String, files: (j['f'] as List).cast<String>(), label: (j['l'] ?? '') as String);

  final String sku;
  final List<String> files;

  /// "12a", "12", "Chapter Two", "Siman 3".
  final String label;

  Map<String, dynamic> toJson() => {'s': sku, 'f': files, 'l': label};
}

DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);
String dayKey(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// A reader's own learning plan through one book.
class LearningSchedule {
  LearningSchedule({
    required this.id,
    required this.name,
    this.nameHe = '',
    required this.bookId,
    required this.bookTitle,
    required this.category,
    required this.kind,
    required this.units,
    required this.start,
    this.perDay = 1,
    this.finishBy,
    Set<int>? weekdays,
    Set<String>? daysOff,
    this.catchUp = CatchUp.fixed,
    this.paused = false,
  })  : weekdays = weekdays ?? {1, 2, 3, 4, 5, 6, 7},
        daysOff = daysOff ?? {};

  factory LearningSchedule.fromJson(Map<String, dynamic> j) => LearningSchedule(
        id: j['id'] as String,
        name: (j['name'] ?? '') as String,
        nameHe: (j['nameHe'] ?? '') as String,
        bookId: (j['bookId'] ?? '') as String,
        bookTitle: (j['bookTitle'] ?? '') as String,
        category: (j['category'] ?? '') as String,
        kind: UnitKind.values.firstWhere((k) => k.name == j['kind'], orElse: () => UnitKind.section),
        units: (j['units'] as List).map((u) => ScheduleUnit.fromJson(u as Map<String, dynamic>)).toList(),
        start: DateTime.parse(j['start'] as String),
        perDay: (j['perDay'] as num?)?.toInt() ?? 1,
        finishBy: j['finishBy'] == null ? null : DateTime.parse(j['finishBy'] as String),
        weekdays: (j['weekdays'] as List?)?.map((e) => (e as num).toInt()).toSet(),
        daysOff: (j['daysOff'] as List?)?.cast<String>().toSet(),
        catchUp: CatchUp.values.firstWhere((c) => c.name == j['catchUp'], orElse: () => CatchUp.fixed),
        paused: (j['paused'] ?? false) as bool,
      );

  final String id;
  String name;
  String nameHe;
  String bookId;
  String bookTitle;
  String category;
  UnitKind kind;
  List<ScheduleUnit> units;
  DateTime start;

  /// Units per learning day; ignored when [finishBy] is set.
  int perDay;

  /// Spread the units evenly so the last falls on or before this day.
  DateTime? finishBy;

  /// Learning weekdays, as `DateTime.weekday` (1 Monday … 7 Sunday).
  Set<int> weekdays;

  /// Days off, as yyyy-mm-dd.
  Set<String> daysOff;
  CatchUp catchUp;
  bool paused;

  /// The calendar id completion is stored under.
  String get calendar => 'custom:$id';

  String get displayName => name.isNotEmpty ? name : bookTitle;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'nameHe': nameHe,
        'bookId': bookId,
        'bookTitle': bookTitle,
        'category': category,
        'kind': kind.name,
        'units': [for (final u in units) u.toJson()],
        'start': dayKey(start),
        'perDay': perDay,
        'finishBy': finishBy == null ? null : dayKey(finishBy!),
        'weekdays': weekdays.toList()..sort(),
        'daysOff': daysOff.toList()..sort(),
        'catchUp': catchUp.name,
        'paused': paused,
      };
}

/// One day's share of a schedule.
class Assignment {
  Assignment({required this.date, required this.from, required this.to, required this.units, required this.label});
  final DateTime date;

  /// Indices into the schedule's units, [from, to).
  final int from, to;
  final List<ScheduleUnit> units;

  /// "Shabbos 12a–13b".
  final String label;

  ScheduleUnit get first => units.first;
  ScheduleUnit get last => units.last;
}

/// Answers every question about a schedule for a given set of completed days.
///
/// Pure: the dates come in, nothing is read from a clock, so it is tested by
/// passing [today]. [isDone] says whether the schedule was marked learned on
/// a day.
class ScheduleEngine {
  ScheduleEngine(this.schedule, {required this.isDoneOn, required DateTime today}) : today = dateOnly(today);

  final LearningSchedule schedule;

  /// Whether the schedule was marked learned on a day.
  final bool Function(DateTime day) isDoneOn;
  final DateTime today;

  DateTime get start => dateOnly(schedule.start);
  int get total => schedule.units.length;

  bool isLearningDay(DateTime d) {
    final day = dateOnly(d);
    return !day.isBefore(start) && schedule.weekdays.contains(day.weekday) && !schedule.daysOff.contains(dayKey(day));
  }

  bool isDone(DateTime d) => isDoneOn(dateOnly(d));

  /// Learning days in [from, to).
  int learningDaysBetween(DateTime from, DateTime to) {
    var n = 0;
    for (var d = dateOnly(from); d.isBefore(dateOnly(to)); d = _next(d)) {
      if (isLearningDay(d)) n++;
    }
    return n;
  }

  static DateTime _next(DateTime d) => DateTime(d.year, d.month, d.day + 1);

  /// Units per learning day: fixed, or what reaches the end by [finishBy].
  int get pace {
    final by = schedule.finishBy;
    if (by == null) return math.max(1, schedule.perDay);
    final days = learningDaysBetween(start, _next(by));
    if (days <= 0) return math.max(1, total);
    return math.max(1, (total / days).ceil());
  }

  /// Learning days marked done in [from, to).
  int doneBetween(DateTime from, DateTime to) {
    var n = 0;
    for (var d = dateOnly(from); d.isBefore(dateOnly(to)); d = _next(d)) {
      if (isLearningDay(d) && isDone(d)) n++;
    }
    return n;
  }

  /// Where in the units a learning day begins.
  int cursorFor(DateTime day) {
    final d = dateOnly(day);
    switch (schedule.catchUp) {
      case CatchUp.fixed:
        return learningDaysBetween(start, d) * pace;
      case CatchUp.pushForward:
        if (!d.isAfter(today)) return doneBetween(start, d) * pace;
        // Ahead of today: assume every learning day from today on is kept.
        final kept = doneBetween(start, today) + (isLearningDay(today) ? 1 : 0);
        return (kept + learningDaysBetween(_next(today), d)) * pace;
    }
  }

  /// The day's assignment, or null on a day off, before the start, or once
  /// the book is finished.
  Assignment? assignmentFor(DateTime day) {
    final d = dateOnly(day);
    if (!isLearningDay(d)) return null;
    final from = cursorFor(d);
    if (from >= total) return null;
    final to = math.min(total, from + pace);
    final units = schedule.units.sublist(from, to);
    return Assignment(date: d, from: from, to: to, units: units, label: rangeLabel(schedule.bookTitle, units));
  }

  /// Units covered by days marked learned.
  int get completedUnits {
    switch (schedule.catchUp) {
      case CatchUp.pushForward:
        return math.min(total, doneBetween(start, _next(today)) * pace);
      case CatchUp.fixed:
        var n = 0;
        for (var d = start; !d.isAfter(today); d = _next(d)) {
          if (!isLearningDay(d) || !isDone(d)) continue;
          final a = assignmentFor(d);
          if (a != null) n += a.to - a.from;
        }
        return math.min(total, n);
    }
  }

  double get progress => total == 0 ? 0 : completedUnits / total;

  /// Learning days before today whose assignment was not marked learned.
  List<Assignment> get missed {
    if (schedule.catchUp == CatchUp.pushForward) return const [];
    return [
      for (var d = start; d.isBefore(today); d = _next(d))
        if (isLearningDay(d) && !isDone(d)) ?assignmentFor(d),
    ];
  }

  /// The day the last unit falls on, as things stand.
  DateTime? get projectedFinish {
    if (total == 0) return null;
    var d = schedule.catchUp == CatchUp.fixed ? start : today;
    for (var guard = 0; guard < 365 * 40; guard++, d = _next(d)) {
      final a = assignmentFor(d);
      if (a != null && a.to >= total) return d;
    }
    return null;
  }

  bool get finished => completedUnits >= total && total > 0;

  /// Consecutive learning days marked learned, ending today (or the last
  /// learning day before it, if today is not yet done); days off do not
  /// break it.
  int get streak {
    var d = today;
    if (!isDone(d)) d = DateTime(d.year, d.month, d.day - 1);
    var n = 0;
    for (var guard = 0; guard < 3650 && !d.isBefore(start); guard++, d = DateTime(d.year, d.month, d.day - 1)) {
      if (!isLearningDay(d)) continue;
      if (!isDone(d)) break;
      n++;
    }
    return n;
  }
}

/// "Shabbos 12a–13b", "Kitzur Shulchan Aruch Siman 3–4".
String rangeLabel(String book, List<ScheduleUnit> units) {
  if (units.isEmpty) return book;
  final a = units.first.label, b = units.last.label;
  final range = units.length == 1 || a == b ? a : '$a–$b';
  if (RegExp(r'^\d').hasMatch(range)) return '$book $range';
  return '$book · $range';
}

/// Builds a schedule's units from the contents of the volumes in reading
/// order, at the granularity of [kind].
List<ScheduleUnit> buildUnits(List<(String sku, List<TocEntry> toc)> volumes, UnitKind kind, {String? categoryId}) {
  final out = <ScheduleUnit>[];
  for (final (sku, raw) in volumes) {
    final toc = raw.where((e) => e.filename.isNotEmpty && e.readable).toList();
    switch (kind) {
      case UnitKind.amud:
        for (final e in toc) {
          final cell = toCell(e, categoryId: categoryId);
          if (RegExp(r'^\d+[ab]$').hasMatch(cell.index) && !out.any((u) => u.sku == sku && u.files.contains(e.filename))) {
            out.add(ScheduleUnit(sku: sku, files: [e.filename], label: cell.index));
          }
        }
      case UnitKind.daf:
        final byDaf = <int, List<String>>{};
        final order = <int>[];
        for (final e in toc) {
          final m = RegExp(r'^(\d+)[ab]$').firstMatch(toCell(e, categoryId: categoryId).index);
          if (m == null) continue;
          final n = int.parse(m[1]!);
          final files = byDaf.putIfAbsent(n, () {
            order.add(n);
            return [];
          });
          if (!files.contains(e.filename)) files.add(e.filename);
        }
        for (final n in order) {
          out.add(ScheduleUnit(sku: sku, files: byDaf[n]!, label: '$n'));
        }
      case UnitKind.chapter:
        for (final s in groupToc(toc)) {
          switch (s) {
            case TocGroup(:final name1, :final intro, :final entries):
              final files = [?intro?.filename, ...entries.map((e) => e.filename)];
              if (files.isEmpty) continue;
              out.add(ScheduleUnit(sku: sku, files: files, label: shortenTitle(tocHeading(name1), categoryId)));
            case TocDense(:final entries):
              for (final e in entries) {
                final cell = toCell(e, preferName2: false, categoryId: categoryId);
                out.add(ScheduleUnit(sku: sku, files: [e.filename], label: cell.label.isNotEmpty ? cell.label : cell.full));
              }
          }
        }
      case UnitKind.section || UnitKind.siman:
        for (final e in toc) {
          final cell = toCell(e, categoryId: categoryId);
          final siman = kind == UnitKind.siman ? RegExp(r'(\d+)').firstMatch(tocHeading(e.name1)) : null;
          final label = siman != null
              ? 'Siman ${siman[1]}'
              : (cell.index.isNotEmpty && cell.index.length <= 6 ? cell.index : (cell.label.isNotEmpty ? cell.label : cell.full));
          // A siman spread over several files is one unit.
          if (out.isNotEmpty && out.last.sku == sku && out.last.label == label && siman != null) {
            out.last.files.add(e.filename);
          } else {
            out.add(ScheduleUnit(sku: sku, files: [e.filename], label: label));
          }
        }
    }
  }
  return out;
}
