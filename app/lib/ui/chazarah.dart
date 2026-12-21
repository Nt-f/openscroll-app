import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../eink/eink_theme.dart';
import '../core/catalog.dart';
import '../core/chazarah.dart';
import '../core/daily_learning.dart';
import '../core/schedules.dart';
import '../state/learning_log.dart';
import '../state/library.dart';
import '../state/schedules.dart';
import '../state/session.dart';
import '../state/settings.dart';
import 'learning.dart';
import 'schedule_pages.dart' show openAssignment;
import 'native_chrome.dart';
import 'theme.dart';
import 'widgets/bookshelf.dart' show clothFor, displayReference;
import '../l10n/strings.dart';

/// The shelf a daily programme belongs to.
Category? programmeShelf(String type) {
  for (final c in categories) {
    if (c.yomi.any((p) => p.type == type)) return c;
  }
  return null;
}

DailyReading? programmeReading(LearningTable table, Category c, String type, DateTime day) {
  for (final r in table.readingsFor(c, day)) {
    if (r.calendar == type) return r;
  }
  return null;
}

/// The days each calendar was ticked, read once from the library's
/// 'yyyy-mm-dd|calendar' keys.
Map<String, List<DateTime>> doneDaysByCalendar(LibraryState library, {Set<String>? only}) {
  final out = <String, List<DateTime>>{};
  for (final key in library.doneKeys) {
    final bar = key.indexOf('|');
    if (bar < 0) continue;
    final cal = key.substring(bar + 1);
    if (only != null && !only.contains(cal)) continue;
    final day = DateTime.tryParse(key.substring(0, bar));
    if (day != null) out.putIfAbsent(cal, () => []).add(day);
  }
  return out;
}

/// What each ticked day of [calendar] covered, as far back as its plan can
/// still owe a review.
List<LearnedUnit> learnedUnits({
  required String calendar,
  required ReviewPlan plan,
  required List<DateTime> days,
  required LearningLog log,
  required LearningTable table,
  required ScheduleStore schedules,
  required DateTime today,
}) {
  final from = DateTime(today.year, today.month, today.day - lookbackDays(plan));
  final out = <LearnedUnit>[];
  if (calendar.startsWith('custom:')) {
    final s = schedules.byId(calendar.substring('custom:'.length));
    if (s == null) return out;
    final done = {for (final d in days) dayKey(d)};
    final e = ScheduleEngine(s, isDoneOn: (d) => done.contains(dayKey(d)), today: today);
    for (final d in days) {
      final on = log.learnedOn(calendar, d) ?? d;
      if (on.isBefore(from) || on.isBefore(plan.since)) continue;
      final a = e.assignmentFor(d);
      if (a == null) continue;
      out.add(LearnedUnit(calendar: calendar, day: d, on: on, label: a.label, book: s.bookTitle, endsBook: a.to >= e.total, source: (s, a)));
    }
    return out;
  }
  final c = programmeShelf(calendar);
  if (c == null) return out;
  for (final d in days) {
    final on = log.learnedOn(calendar, d) ?? d;
    if (on.isBefore(from) || on.isBefore(plan.since)) continue;
    final r = programmeReading(table, c, calendar, d);
    if (r == null) continue;
    var ends = false;
    if (plan.whole) {
      final next = programmeReading(table, c, calendar, DateTime(d.year, d.month, d.day + 1));
      // A single-book programme (Kitzur) ends where it starts over; not the
      // Talmud, where Oraysa's Friday review steps back within the masechta.
      ends = next == null ||
          !sameBook(next.book, r.book) ||
          (!c.tractates && next.position != null && r.position != null && next.position! < r.position!);
    }
    out.add(LearnedUnit(calendar: calendar, day: d, on: on, label: r.reference, book: r.book, endsBook: ends, source: (c, r)));
  }
  return out;
}

/// Every review owed today across all plans, and those done today (which
/// stay on the list, ticked, until tomorrow).
List<ReviewItem> reviewsToday(BuildContext context, DateTime today) {
  final log = context.watch<LearningLog>();
  if (log.plans.isEmpty) return const [];
  return reviewsOn(
    log: log,
    library: context.watch<LibraryState>(),
    schedules: context.watch<ScheduleStore>(),
    table: context.read<Session>().learning,
    today: today,
  );
}

/// [reviewsToday] without a page: for the home-screen widget's count.
List<ReviewItem> reviewsOn({
  required LearningLog log,
  required LibraryState library,
  required ScheduleStore schedules,
  required LearningTable table,
  required DateTime today,
}) {
  if (log.plans.isEmpty) return const [];
  final byCal = doneDaysByCalendar(library, only: log.plans.keys.toSet());
  final out = <ReviewItem>[];
  for (final MapEntry(key: cal, value: plan) in log.plans.entries) {
    final units = learnedUnits(calendar: cal, plan: plan, days: byCal[cal] ?? const [], log: log, table: table, schedules: schedules, today: today);
    out.addAll(dueReviews(plan: plan, learned: units, settled: (id) => log.isSettled(id) && log.doneOn(id) != today, today: today));
  }
  out.sort((a, b) => a.due.compareTo(b.due));
  return out;
}

/// Opens a review in the reader. A spaced review is tracked under its own
/// id, so reaching its end ticks the review (not the day's learning); a
/// whole masechta opens at its start, untracked, and is ticked by hand.
void openReview(BuildContext context, ReviewItem item) {
  final t = context.t;
  final whole = item.kind == ReviewKind.whole;
  switch (item.unit.source) {
    case (final Category c, final DailyReading r):
      if (whole) {
        openReading(context, c, DailyReading(calendar: r.calendar, label: r.label, reference: r.book, book: r.book, position: null), track: false);
      } else {
        openReading(context, c, r, learn: item.learnCalendar, label: '${t.chazarah}: ${r.reference}');
      }
    case (final LearningSchedule s, final Assignment a):
      if (whole) {
        final first = s.units.first;
        GoRouter.of(context).push(Uri(path: '/read/${first.sku}', queryParameters: {'file': first.files.first, if (s.category.isNotEmpty) 'cat': s.category}).toString());
      } else {
        openAssignment(context, s, a, learn: item.learnCalendar, label: '${t.chazarah}: ${a.label}');
      }
  }
}

String programName(BuildContext context, String calendar) {
  if (calendar.startsWith('custom:')) return context.read<ScheduleStore>().byId(calendar.substring(7))?.displayName ?? '';
  final c = programmeShelf(calendar);
  final p = c?.yomi.firstWhere((p) => p.type == calendar);
  return p == null ? calendar : context.t.program(p.type, p.label);
}

Color calendarColor(BuildContext context, String calendar) {
  if (calendar.startsWith('custom:')) {
    final s = context.read<ScheduleStore>().byId(calendar.substring(7));
    return s == null ? Paper.of(context).muted : clothFor(s.category, s.bookId);
  }
  final c = programmeShelf(calendar);
  return c == null ? Paper.of(context).muted : clothFor(c.id);
}

// ── Today ───────────────────────────────────────────────────────────────────

/// The Chazarah part of the day's checklist: reviews owed, apart from the
/// day's own learning and drawn lighter (an outline, not a filled card), at
/// most a handful shown; the rest can be skipped at once.
class ChazarahSection extends StatelessWidget {
  const ChazarahSection({super.key, required this.items, required this.today});
  final List<ReviewItem> items;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final log = context.watch<LearningLog>();
    // Only what is still owed counts against the cap: ticking reviews off
    // brings the held ones up, and today's ticked rows stay below, ticked.
    final ticked = [for (final r in items) if (log.doneOn(r.id) == today) r];
    final board = capBacklog([for (final r in items) if (log.doneOn(r.id) != today) r], today: today);
    final done = ticked.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(4, 14, 4, 8),
          child: Row(
            children: [
              Icon(Icons.replay, size: 16, color: paper.accent2),
              const SizedBox(width: 6),
              Expanded(
                child: Text(context.t.chazarahCaps, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1.2, color: paper.accent2)),
              ),
              Text('$done/${items.length}', style: TextStyle(color: paper.muted, fontSize: 12.5, fontWeight: FontWeight.w700)),
            ],
          ),
        ),
        for (final r in board.shown) _ReviewRow(item: r, today: today),
        for (final r in ticked) _ReviewRow(item: r, today: today),
        if (board.held.isNotEmpty)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: () => log.settle(board.held.map((r) => r.id), done: false),
              child: Text(context.t.skipHeld(board.held.length)),
            ),
          ),
      ],
    );
  }
}

class _ReviewRow extends StatelessWidget {
  const _ReviewRow({required this.item, required this.today});
  final ReviewItem item;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final log = context.watch<LearningLog>();
    final t = context.t;
    final done = log.doneOn(item.id) == today;
    final late = item.lateBy(today);
    final whole = item.kind == ReviewKind.whole;
    final when = whole ? t.wholeReview : t.spacingLabel(item.interval);
    final reference = whole ? item.unit.book : displayReference(context, item.unit.label);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: paper.border, width: 1.2)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => openReview(context, item),
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(14, 8, 4, 8),
            child: Row(
              children: [
                Container(width: 4, height: 34, decoration: BoxDecoration(color: calendarColor(context, item.unit.calendar).withValues(alpha: 0.7), borderRadius: BorderRadius.circular(2))),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${programName(context, item.unit.calendar)} · $when'.toUpperCase(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: paper.muted, fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: 1),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        reference,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: serif,
                          fontFamilyFallback: serifFallback,
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: done ? paper.muted : paper.fg,
                          decoration: done ? TextDecoration.lineThrough : null,
                          decorationColor: paper.muted,
                        ),
                      ),
                      if (late > 0 && !done) Text(t.lateBy(late), style: TextStyle(color: paper.muted, fontSize: 12)),
                    ],
                  ),
                ),
                if (!done)
                  IconButton(
                    tooltip: t.skip,
                    visualDensity: VisualDensity.compact,
                    onPressed: () => log.settle([item.id], done: false),
                    icon: Icon(Icons.redo, size: 20, color: paper.muted),
                  ),
                Tooltip(
                  message: done ? t.markNotLearned : t.markLearned,
                  child: InkResponse(
                    onTap: () => done ? log.unsettle(item.id) : log.settle([item.id], done: true),
                    radius: 22,
                    child: Container(
                      width: 36,
                      height: 36,
                      margin: const EdgeInsetsDirectional.only(end: 6),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: done ? paper.accent2 : Colors.transparent,
                        border: Border.all(color: done ? paper.accent2 : paper.muted.withValues(alpha: 0.5), width: 2),
                      ),
                      child: done ? Icon(Icons.check_rounded, color: paper.accentContrast, size: 20) : null,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ── Plans ───────────────────────────────────────────────────────────────────

/// Every programme followed and schedule kept, with its chazarah plan.
class ChazarahPlansPage extends StatelessWidget {
  const ChazarahPlansPage({super.key});

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final settings = context.watch<Settings>();
    final schedules = context.watch<ScheduleStore>().schedules;
    final log = context.watch<LearningLog>();
    final calendars = [
      ...settings.followed.where((c) => programmeShelf(c) != null),
      for (final s in schedules) s.calendar,
      // A plan for a programme no longer followed still owes its reviews.
      ...log.plans.keys.where((c) => !c.startsWith('custom:') && !settings.followed.contains(c) && programmeShelf(c) != null),
    ];
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 48,
        leading: ChromeBackButton(onPressed: () => context.canPop() ? context.pop() : context.go('/')),
        title: Text(context.t.chazarahPlans),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Text(context.t.chazarahHelp, style: TextStyle(color: paper.muted, fontSize: 13.5)),
          const SizedBox(height: 12),
          if (calendars.isEmpty) Text(context.t.noProgrammes, style: TextStyle(color: paper.muted)),
          for (final cal in calendars)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Material(
                color: paper.panel,
                borderRadius: BorderRadius.circular(14),
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  leading: Container(width: 6, height: 30, decoration: BoxDecoration(color: calendarColor(context, cal), borderRadius: BorderRadius.circular(2))),
                  title: Text(programName(context, cal)),
                  subtitle: Text(planSummary(context, log.planFor(cal))),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => showPlanEditor(context, cal),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

String planSummary(BuildContext context, ReviewPlan? plan) {
  final t = context.t;
  if (plan == null || !plan.active) return t.chazarahOff;
  return [
    if (plan.spaced) ...plan.spacing.map(t.spacingLabel),
    if (plan.whole) t.wholeReview,
  ].join(' · ');
}

/// Edits a calendar's plan in a sheet; every change is kept at once.
Future<void> showPlanEditor(BuildContext context, String calendar) => showModalBottomSheet<void>(
      context: context,
      sheetAnimationStyle: einkNoAnimation,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _PlanEditor(calendar: calendar),
    );

class _PlanEditor extends StatelessWidget {
  const _PlanEditor({required this.calendar});
  final String calendar;

  static const _choices = [1, 2, 3, 7, 14, 30, 60, 90, 180, 365];

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final t = context.t;
    final log = context.watch<LearningLog>();
    final current = log.planFor(calendar);
    // Off means no plan; switching anything on starts one from today, so the
    // first reviews come from what is learned from now on.
    final plan = current ?? ReviewPlan(spaced: false, since: DateTime.now());
    void put(void Function(ReviewPlan p) change) {
      final next = ReviewPlan(spacing: [...plan.spacing], spaced: plan.spaced, whole: plan.whole, since: plan.since);
      change(next);
      next.spacing = ReviewPlan.normaliseSpacing(next.spacing);
      log.setPlan(calendar, next);
    }

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('${t.chazarah} · ${programName(context, calendar)}', style: TextStyle(fontFamily: serif, fontFamilyFallback: serifFallback, fontSize: 20, fontWeight: FontWeight.w800, color: paper.fg)),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(t.reviewEachPortion),
              subtitle: Text(t.reviewEachHelp),
              value: current != null && plan.spaced,
              onChanged: (v) => put((p) {
                p.spaced = v;
                if (v && p.spacing.isEmpty) p.spacing = [...ReviewPlan.defaultSpacing];
              }),
            ),
            if (current != null && plan.spaced) ...[
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final d in plan.spacing)
                    InputChip(
                      label: Text(t.spacingLabel(d)),
                      onDeleted: plan.spacing.length > 1 ? () => put((p) => p.spacing.remove(d)) : null,
                      deleteButtonTooltipMessage: t.delete,
                    ),
                  MenuAnchor(
                    menuChildren: [
                      for (final d in _choices)
                        if (!plan.spacing.contains(d)) MenuItemButton(onPressed: () => put((p) => p.spacing.add(d)), child: Text(t.spacingLabel(d))),
                    ],
                    builder: (context, menu, _) => ActionChip(
                      avatar: const Icon(Icons.add, size: 18),
                      label: Text(t.addInterval),
                      onPressed: () => menu.isOpen ? menu.close() : menu.open(),
                    ),
                  ),
                ],
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(onPressed: () => put((p) => p.spacing = [...ReviewPlan.defaultSpacing]), child: Text(t.resetDefault)),
              ),
            ],
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(t.reviewWhole),
              subtitle: Text(t.reviewWholeHelp),
              value: current != null && plan.whole,
              onChanged: (v) => put((p) => p.whole = v),
            ),
          ],
        ),
      ),
    );
  }
}
