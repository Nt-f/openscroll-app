import 'dart:math' as math;

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/daily_learning.dart';
import '../core/schedules.dart';
import '../core/stats.dart';
import '../state/learning_log.dart';
import '../state/library.dart';
import '../state/schedules.dart';
import '../state/session.dart';
import '../state/settings.dart';
import 'chazarah.dart';
import 'native_chrome.dart';
import 'theme.dart';
import '../l10n/strings.dart';

const _ink = Color(0xFF1D1A16);
const _cream = Color(0xFFF4ECDC);
const _gold = Color(0xFFE6C983);

/// Where a programme's current book and cycle end, by calendar and day:
/// finding them walks the calendar forward (years, for Shas), so once a day
/// is enough.
final _endsCache = <String, ({DateTime? bookEnd, DateTime? cycleEnd, String book})>{};

/// Learning stats: time read, units learned, streaks, pace and siyumim.
class StatsPage extends StatelessWidget {
  const StatsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final paper = Paper.of(context);
    final log = context.watch<LearningLog>();
    final library = context.watch<LibraryState>();
    final settings = context.watch<Settings>();
    final store = context.watch<ScheduleStore>();
    final session = context.read<Session>();
    final today = dateOnly(DateTime.now());
    final phone = MediaQuery.sizeOf(context).width < 600;

    // Days learned: by calendar, and any at all (reviews are kept apart and
    // do not count as a day's learning).
    final byCal = doneDaysByCalendar(library);
    final anyDay = {for (final days in byCal.values) ...days};
    final runs = streaks(anyDay, today);

    final sunday = DateTime(today.year, today.month, today.day - today.weekday % 7);
    final week = log.secondsBetween(sunday, today);
    final month = log.secondsBetween(DateTime(today.year, today.month), today);

    // ── Completed, per programme and schedule ──
    final completed = <({String label, Color color, int value, String text})>[];
    final programmes = [
      ...settings.followed.where((c) => programmeShelf(c) != null),
      ...byCal.keys.where((c) => !c.startsWith('custom:') && !settings.followed.contains(c) && programmeShelf(c) != null),
    ];
    for (final cal in programmes) {
      final n = byCal[cal]?.length ?? 0;
      completed.add((label: programName(context, cal), color: calendarColor(context, cal), value: n, text: t.portions(n)));
    }
    final engines = [
      for (final s in store.schedules)
        ScheduleEngine(s, isDoneOn: (d) => library.isDone(s.calendar, d), today: today),
    ];
    for (final e in engines) {
      final s = e.schedule;
      completed.add((label: s.displayName, color: calendarColor(context, s.calendar), value: e.completedUnits, text: '${e.completedUnits} / ${t.unitCount(s.kind, e.total)}'));
    }

    // ── Pace ──
    final pace = <Widget>[];
    for (final cal in settings.followed) {
      final c = programmeShelf(cal);
      if (c == null) continue;
      final ends = _endsCache.putIfAbsent('$cal|${dayKey(today)}', () {
        return programmeEnds(
          readingOn: (d) {
            final r = programmeReading(session.learning, c, cal, d);
            return r == null ? null : (book: r.book, position: r.position);
          },
          today: today,
          same: sameBook,
          // The Talmud and Mishnah cycles open with Berachos, so the day
          // before it comes round again is the siyum of the whole.
          cycleFirst: c.tractates ? 'Berachos' : null,
          restarts: !c.tractates,
        );
      });
      final end = ends.cycleEnd ?? ends.bookEnd;
      if (end == null) continue;
      final what = ends.cycleEnd != null ? t.shelfTitle(c) : ends.book;
      final days = byCal[cal] ?? const <DateTime>[];
      final began = days.isEmpty ? today : days.reduce((a, b) => a.isBefore(b) ? a : b);
      final window = paceWindow(began, today);
      final from = DateTime(today.year, today.month, today.day - window + 1);
      final done = days.where((d) => !d.isBefore(from) && !d.isAfter(today)).length;
      // Today done, what is left starts tomorrow.
      final from0 = library.isDone(cal, today) ? DateTime(today.year, today.month, today.day + 1) : today;
      final at = projectFinish(remaining: daysThrough(from0, end), done: done, windowDays: window, today: from0);
      pace.add(_PaceRow(
        title: programName(context, cal),
        color: calendarColor(context, cal),
        line: at == null ? t.noPace : t.paceLine(what, t.longDate(at)),
        detail: '${t.daysOf(done, window)} · ${t.onPlan(t.longDate(end))}',
      ));
    }
    for (final e in engines) {
      final s = e.schedule;
      if (e.finished || s.paused) continue;
      final window = paceWindow(e.start, today);
      final from = DateTime(today.year, today.month, today.day - window + 1);
      var done = 0;
      for (var d = from; !d.isAfter(today); d = DateTime(d.year, d.month, d.day + 1)) {
        if (!e.isLearningDay(d) || !e.isDone(d)) continue;
        final a = e.assignmentFor(d);
        if (a != null) done += a.to - a.from;
      }
      final from0 = e.isDone(today) ? DateTime(today.year, today.month, today.day + 1) : today;
      final at = projectFinish(remaining: e.total - e.completedUnits, done: done, windowDays: window, today: from0);
      final planned = e.projectedFinish;
      pace.add(_PaceRow(
        title: s.displayName,
        color: calendarColor(context, s.calendar),
        line: at == null ? t.noPace : t.paceLine(s.bookTitle, t.longDate(at)),
        detail: [
          t.perWeek((done * 7 / window).toStringAsFixed(1), t.unitMany(s.kind).toLowerCase()),
          if (planned != null) t.onPlan(t.longDate(planned)),
        ].join(' · '),
      ));
    }

    // ── Siyumim ──
    final siyumim = <({String title, DateTime at})>[
      for (final MapEntry(key: id, value: at) in library.siyumim.entries)
        (title: session.catalog.books.where((b) => b.id == id).firstOrNull?.title ?? id, at: DateTime.fromMillisecondsSinceEpoch(at)),
      for (final e in engines)
        if (e.finished) ?_finishedOn(e),
    ]..sort((a, b) => b.at.compareTo(a.at));

    final books = log.secondsByBook(from: DateTime(today.year, today.month), to: today).entries.toList()..sort((a, b) => b.value.compareTo(a.value));

    Widget stat(String value, String label) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: _cream, fontSize: 20, fontWeight: FontWeight.w800)),
            Text(label.toUpperCase(), style: const TextStyle(color: _gold, fontSize: 10.5, fontWeight: FontWeight.w700, letterSpacing: 1.1)),
          ],
        );

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 48,
        leading: ChromeBackButton(onPressed: () => context.canPop() ? context.pop() : context.go('/')),
      ),
      body: ListView(
        padding: EdgeInsets.zero,
        children: [
          Container(
            color: _ink,
            padding: EdgeInsets.fromLTRB(phone ? 16 : 28, 18, phone ? 16 : 28, 20),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(t.stats, style: const TextStyle(fontFamily: serif, fontFamilyFallback: serifFallback, fontSize: 26, fontWeight: FontWeight.w800, color: _cream)),
                    const SizedBox(height: 16),
                    GridView.count(
                      crossAxisCount: phone ? 2 : 4,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      childAspectRatio: phone ? 3.2 : 2.6,
                      children: [
                        stat(t.duration(week), t.thisWeek),
                        stat(t.duration(month), t.thisMonth),
                        stat(t.daysCount(runs.current), t.currentStreak),
                        stat(t.daysCount(runs.longest), t.longestStreak),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Padding(
                padding: EdgeInsets.fromLTRB(phone ? 16 : 24, 8, phone ? 16 : 24, 32),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _Heading(t.readingTime),
                    _DayBars(today: today, seconds: log.secondsOn),
                    const SizedBox(height: 6),
                    Text(t.readingTimeHelp, style: TextStyle(color: paper.muted, fontSize: 12)),
                    if (books.isNotEmpty) ...[
                      _Heading(t.mostRead),
                      for (final b in books.take(6))
                        _HBar(label: log.titleOf(b.key), value: b.value, max: books.first.value, text: t.duration(b.value), color: paper.accent),
                    ],
                    _Heading(t.completed),
                    if (completed.isEmpty) Text(t.chooseToBuild, style: TextStyle(color: paper.muted)),
                    for (final c in completed)
                      _HBar(label: c.label, value: c.value, max: completed.map((c) => c.value).fold(1, math.max), text: c.text, color: c.color),
                    if (log.reviewsDone > 0) Padding(padding: const EdgeInsets.only(top: 4), child: Text(t.reviewsDoneCount(log.reviewsDone), style: TextStyle(color: paper.muted, fontSize: 13))),
                    if (pace.isNotEmpty) ...[_Heading(t.pace), ...pace],
                    _Heading(t.siyumim),
                    if (siyumim.isEmpty) Text(t.noSiyumim, style: TextStyle(color: paper.muted)),
                    for (final s in siyumim)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        leading: Icon(Icons.celebration_outlined, color: paper.accent),
                        title: Text(s.title, style: const TextStyle(fontFamily: serif, fontFamilyFallback: serifFallback, fontSize: 16, fontWeight: FontWeight.w700)),
                        trailing: Text(t.longDate(s.at), style: TextStyle(color: paper.muted, fontSize: 12.5)),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// A finished schedule's siyum: the last day it was marked learned.
  static ({String title, DateTime at})? _finishedOn(ScheduleEngine e) {
    for (var d = e.today, guard = 0; guard < 3650 && !d.isBefore(e.start); d = DateTime(d.year, d.month, d.day - 1), guard++) {
      if (e.isLearningDay(d) && e.isDone(d)) return (title: e.schedule.displayName, at: d);
    }
    return null;
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(0, 22, 0, 10),
        child: Text(text.toUpperCase(), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1.2, color: Paper.of(context).muted)),
      );
}

/// Grows from nothing to [value] once, unless motion is reduced.
class _Grow extends StatelessWidget {
  const _Grow({required this.value, required this.builder});
  final double value;
  final Widget Function(double v) builder;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return builder(value);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: value),
      duration: const Duration(milliseconds: 550),
      curve: Curves.easeOutCubic,
      builder: (_, v, _) => builder(v),
    );
  }
}

/// Minutes read on each of the last fortnight's days, as columns.
class _DayBars extends StatelessWidget {
  const _DayBars({required this.today, required this.seconds});
  final DateTime today;
  final int Function(DateTime day) seconds;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final t = context.t;
    final days = [for (var i = 13; i >= 0; i--) DateTime(today.year, today.month, today.day - i)];
    final values = [for (final d in days) seconds(d)];
    final top = values.fold(0, math.max);
    return Semantics(
      label: '${t.readingTime}: ${[for (var i = 0; i < days.length; i++) '${t.shortDate(days[i])} ${t.duration(values[i])}'].join(', ')}',
      child: ExcludeSemantics(
        child: SizedBox(
          height: 140,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var i = 0; i < days.length; i++)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Expanded(
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            child: _Grow(
                              value: top == 0 ? 0 : values[i] / top,
                              builder: (v) => FractionallySizedBox(
                                heightFactor: math.max(v, values[i] > 0 ? 0.03 : 0),
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: days[i] == today ? paper.accent : paper.accent.withValues(alpha: 0.55),
                                    borderRadius: const BorderRadius.vertical(top: Radius.circular(3)),
                                  ),
                                  child: const SizedBox(width: double.infinity),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Container(height: 1, color: paper.border),
                        const SizedBox(height: 4),
                        Text(
                          t.weekdayShort(days[i].weekday).characters.first,
                          style: TextStyle(fontSize: 10.5, color: days[i] == today ? paper.fg : paper.muted, fontWeight: days[i] == today ? FontWeight.w800 : FontWeight.w500),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A labelled horizontal bar.
class _HBar extends StatelessWidget {
  const _HBar({required this.label, required this.value, required this.max, required this.text, required this.color});
  final String label, text;
  final int value, max;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: paper.fg))),
              const SizedBox(width: 8),
              Text(text, style: TextStyle(fontSize: 12.5, color: paper.muted, fontFeatures: const [FontFeature.tabularFigures()])),
            ],
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: SizedBox(
              height: 8,
              child: Stack(
                children: [
                  Positioned.fill(child: ColoredBox(color: paper.panelStrong)),
                  _Grow(
                    value: max <= 0 ? 0 : value / max,
                    builder: (v) => FractionallySizedBox(
                      widthFactor: v.clamp(0.0, 1.0),
                      alignment: AlignmentDirectional.centerStart,
                      child: ColoredBox(color: color),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PaceRow extends StatelessWidget {
  const _PaceRow({required this.title, required this.color, required this.line, required this.detail});
  final String title, line, detail;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(width: 4, height: 44, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2))),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title.toUpperCase(), style: TextStyle(color: paper.muted, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1)),
                const SizedBox(height: 2),
                Text(line, style: TextStyle(fontFamily: serif, fontFamilyFallback: serifFallback, fontSize: 16, fontWeight: FontWeight.w700, color: paper.fg)),
                Text(detail, style: TextStyle(color: paper.muted, fontSize: 12.5)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
