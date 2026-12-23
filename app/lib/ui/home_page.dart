import 'package:go_router/go_router.dart';
import 'package:flutter/services.dart' show HapticFeedback, SystemNavigator;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../eink/eink.dart';
import '../eink/eink_theme.dart';
import '../core/catalog.dart';
import '../core/daily_learning.dart';
import '../state/library.dart';
import '../state/prefetch.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../core/chazarah.dart' show ReviewItem;
import 'chazarah.dart';
import 'learning.dart';
import 'schedule_pages.dart' show openAssignment;
import '../state/schedules.dart';
import '../core/seder.dart';
import 'theme.dart';
import 'widgets/book_cover.dart';
import 'widgets/bookshelf.dart' show ShelfLedge, clothFor, displayReference;
import 'widgets/common.dart';
import 'widgets/popover.dart';
import '../l10n/strings.dart';


/// The day's letter on a luach, Sunday first.
const _hebrewWeekdays = ['א׳', 'ב׳', 'ג׳', 'ד׳', 'ה׳', 'ו׳', 'ש״ק'];

/// The gilt on a cloth cover.
Color get _gilt => einkOr(const Color(0xFF000000), const Color(0xFFE6C983));

/// The title stamped beside it, paler, so it reads at a glance.
Color get _stamp => einkOr(const Color(0xFF000000), const Color(0xFFF8F0DC));

DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// Today: the date and the week, then the day's learning — only the programs
/// this reader follows — as a pile of books that goes down as it is learned.
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  DateTime _day = _dateOnly(DateTime.now());

  @override
  Widget build(BuildContext context) {
    final session = context.watch<Session>();
    final library = context.watch<LibraryState>();
    final settings = context.watch<Settings>();
    final paper = Paper.of(context);
    final today = _dateOnly(DateTime.now());
    final isToday = _day == today;
    final width = MediaQuery.sizeOf(context).width;
    final phone = width < 600;

    final schedules = context.watch<ScheduleStore>().active;
    final prefetched = context.watch<Prefetcher>().readyOffline;

    // The day's learning: the followed programs, then the reader's own
    // schedules that have a portion that day.
    List<_Item> seder(DateTime d) => [
          for (final entry in sederFor(
            table: session.learning,
            followed: settings.followed,
            schedules: schedules,
            isDone: library.isDone,
            day: d,
            today: today,
          ))
            switch (entry) {
              ProgrammeEntry(category: final c, reading: final r) => _Item(
                  calendar: r.calendar,
                  label: context.t.program(r.calendar, r.label),
                  reference: displayReference(context, r.reference),
                  color: clothFor(c.id),
                  streak: d == today ? library.streak(r.calendar) : 0,
                  open: (ctx) => openReading(ctx, c, r),
                ),
              ScheduleEntry(schedule: final sch, engine: final e, assignment: final a) => _Item(
                  calendar: sch.calendar,
                  label: sch.displayName,
                  reference: a.label,
                  color: clothFor(sch.category, sch.bookId),
                  streak: d == today ? e.streak : 0,
                  meta: d == today && e.missed.isNotEmpty ? context.t.owed(e.missed.length) : null,
                  open: (ctx) => openAssignment(ctx, sch, a),
                  details: (ctx) => ctx.push('/schedules/${sch.id}'),
                ),
            },
        ];

    final readings = seder(_day);
    // Chazarah is today's only: a review rolls forward until it is done, so
    // a past day has none of its own to show, and the future none yet. Kept
    // out of the day's count and the masthead's dots, which say whether the
    // day's own learning was done.
    final reviews = isToday ? reviewsToday(context, today) : const <ReviewItem>[];
    final done = readings.where((r) => library.isDone(r.calendar, _day)).length;
    final allPrograms = [for (final c in categories) ...c.yomi];

    return SafeArea(
      bottom: false,
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: _Masthead(
              day: _day,
              today: today,
              hebrew: session.learning.hebrewDate,
              status: (d) {
                final rs = seder(d);
                if (rs.isEmpty) return 0;
                final n = rs.where((r) => library.isDone(r.calendar, d)).length;
                return n == rs.length ? 2 : (n > 0 ? 1 : 0);
              },
              onDay: (d) => setState(() => _day = d),
            ),
          ),
          SliverToBoxAdapter(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(phone ? 16 : 28, 20, phone ? 16 : 28, 32),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Where the reader left off leads the page: the one
                      // thing most visits come to do.
                      if (isToday && library.recents.isNotEmpty) ...[
                        _ContinueCard(entry: library.recents.first),
                        const SizedBox(height: 30),
                      ],
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Text(
                            isToday ? context.t.dailyLearning : context.t.shortDate(_day),
                            style: TextStyle(fontFamily: serif, fontFamilyFallback: serifFallback, fontSize: 24, fontWeight: FontWeight.w700, color: paper.fg),
                          ),
                          const Spacer(),
                          if (readings.isNotEmpty)
                            Text.rich(
                              TextSpan(children: [
                                TextSpan(text: '$done', style: TextStyle(fontWeight: FontWeight.w700, color: paper.accent, fontSize: 15)),
                                TextSpan(text: context.t.learnedOf(readings.length), style: TextStyle(color: paper.muted, fontSize: 14)),
                              ]),
                            ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      if (readings.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 24),
                          child: Text(
                            settings.followed.isEmpty ? context.t.chooseToBuild : context.t.nothingScheduled,
                            style: TextStyle(color: paper.muted),
                          ),
                        )
                      else
                        _Pile(items: readings, day: _day),
                      if (reviews.isNotEmpty) ChazarahSection(items: reviews, today: today),
                      const SizedBox(height: 28),
                      Material(
                        color: paper.panel,
                        borderRadius: BorderRadius.circular(Corners.panel),
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          children: [
                            Builder(
                              builder: (b) => _LinkRow(
                                icon: Icons.tune,
                                label: schedules.isEmpty
                                    ? context.t.following(settings.followed.length, allPrograms.length)
                                    : context.t.followingWithSchedules(settings.followed.length, allPrograms.length, schedules.length),
                                onTap: () => showPopover<void>(context: context, anchor: rectOf(b), width: 380, builder: (_) => const _ProgramPicker()),
                              ),
                            ),
                            _LinkRow(icon: Icons.replay, label: context.t.chazarah, onTap: () => context.push('/chazarah')),
                            _LinkRow(icon: Icons.insights_outlined, label: context.t.statsShort, onTap: () => context.push('/stats'), last: Eink.enabled),
                            // Paper for the days without a device; nothing a
                            // Kindle can print.
                            if (!Eink.enabled) _LinkRow(icon: Icons.print_outlined, label: context.t.printTitle, onTap: () => context.push('/print'), last: true),
                          ],
                        ),
                      ),
                      // Said only once it is true, and only quietly.
                      if (prefetched)
                        Padding(
                          padding: const EdgeInsetsDirectional.only(start: 16, top: 12),
                          child: Row(
                            children: [
                              Icon(Icons.offline_pin_outlined, size: 15, color: paper.muted),
                              const SizedBox(width: 6),
                              Flexible(child: Text(context.t.readyOffline(settings.prefetchDays), style: TextStyle(color: paper.muted, fontSize: 12.5))),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          // Clear of the iOS tab bar the page scrolls under (app shell).
          SliverToBoxAdapter(child: SizedBox(height: MediaQuery.paddingOf(context).bottom)),
        ],
      ),
    );
  }

}

/// The luach strip: the day in Hebrew set large, and the week beneath it,
/// each day marked by how much of the seder was learned.
class _Masthead extends StatelessWidget {
  const _Masthead({required this.day, required this.today, required this.hebrew, required this.status, required this.onDay});
  final DateTime day, today;
  final String Function([DateTime?]) hebrew;

  /// 0 nothing, 1 some, 2 all of that day's seder.
  final int Function(DateTime) status;
  final ValueChanged<DateTime> onDay;

  @override
  Widget build(BuildContext context) {
    final sunday = day.subtract(Duration(days: day.weekday % 7));
    final week = [for (var i = 0; i < 7; i++) DateTime(sunday.year, sunday.month, sunday.day + i)];
    final phone = MediaQuery.sizeOf(context).width < 600;
    final parts = hebrewParts(hebrew(day));
    final heb = parts == null ? '' : '${parts.day} ${parts.month} ${parts.year}';
    final paper = Paper.of(context);
    return Container(
      decoration: BoxDecoration(border: Eink.enabled ? const Border(bottom: BorderSide(width: 2)) : null),
      padding: EdgeInsets.fromLTRB(phone ? 16 : 28, phone ? 12 : 28, phone ? 16 : 28, 4),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 704),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      heb.isEmpty ? context.t.today : heb,
                      textDirection: heb.isEmpty ? null : TextDirection.rtl,
                      // At the page's own edge, whichever that is.
                      textAlign: context.t.rtl ? TextAlign.right : TextAlign.left,
                      style: TextStyle(fontFamily: hebrewSerif, fontSize: phone ? 36 : 44, fontWeight: FontWeight.w700, color: paper.fg, height: 1.15),
                    ),
                  ),
                  // On a Kindle the device's own interface may be stopped: a
                  // way out, where it can be found.
                  if (Eink.enabled)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: 8),
                      child: OutlinedButton.icon(
                        onPressed: () => SystemNavigator.pop(),
                        icon: const Icon(Icons.logout, size: 18),
                        label: Text(context.t.exitApp),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 2),
              Text(context.t.mastheadDate(day), style: TextStyle(color: paper.muted, fontSize: 16)),
              const SizedBox(height: 16),
              Row(
                children: [
                  for (var i = 0; i < 7; i++)
                    Expanded(
                      child: _DayCell(
                        // An English interface names the days in English; the
                        // luach's own letters stay for Hebrew and Yiddish.
                        letter: context.t.rtl ? _hebrewWeekdays[i] : context.t.weekdayShort(week[i].weekday),
                        hebrewLetter: context.t.rtl,
                        date: hebrewParts(hebrew(week[i]))?.day ?? '${week[i].day}',
                        // The civil date under the Hebrew one, so the week reads
                        // against an ordinary calendar; the 1st names its month,
                        // which is where the month changes.
                        civil: week[i].day != 1
                            ? '${week[i].day}'
                            : context.t.rtl
                                ? '1 ${context.t.monthShort(week[i].month)}'
                                : '${context.t.monthShort(week[i].month)} 1',
                        selected: week[i] == day,
                        isToday: week[i] == today,
                        future: week[i].isAfter(today),
                        status: status(week[i]),
                        onTap: () => onDay(week[i]),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({required this.letter, required this.hebrewLetter, required this.date, required this.civil, required this.selected, required this.isToday, required this.future, required this.status, required this.onTap});
  final String letter, date, civil;
  final bool hebrewLetter, selected, isToday, future;
  final int status;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final fg = selected ? paper.bg : (future ? paper.muted : paper.fg);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Semantics(
        button: true,
        selected: selected,
        child: Material(
          color: selected ? paper.fg : Colors.transparent,
          borderRadius: BorderRadius.circular(Corners.control),
          child: InkWell(
            borderRadius: BorderRadius.circular(Corners.control),
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: 84),
              padding: const EdgeInsets.symmetric(vertical: 6),
              decoration: isToday && !selected
                  ? BoxDecoration(borderRadius: BorderRadius.circular(Corners.control), border: Border.all(color: paper.fg, width: 1.5))
                  : null,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  // "Shabbos" is the widest name: it shrinks rather than wraps.
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      letter,
                      maxLines: 1,
                      style: TextStyle(
                        fontFamily: hebrewLetter ? hebrewSerif : null,
                        fontSize: hebrewLetter ? 14 : 12,
                        fontWeight: hebrewLetter ? null : FontWeight.w500,
                        color: selected ? faded(paper.bg, 0.8) : paper.muted,
                      ),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(date, style: TextStyle(fontFamily: hebrewSerif, fontSize: 19, fontWeight: FontWeight.w700, color: fg, height: 1.1)),
                  Text(civil, maxLines: 1, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500, color: selected ? faded(paper.bg, 0.8) : paper.muted, height: 1.3)),
                  const SizedBox(height: 4),
                  _Dot(status: status, selected: selected),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot({required this.status, required this.selected});
  final int status;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final color = selected ? paper.bg : paper.accent;
    return Container(
      width: 7,
      height: 7,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: status == 2 ? color : Colors.transparent,
        border: Border.all(color: status == 0 ? color.withValues(alpha: 0.35) : color, width: 1.5),
      ),
    );
  }
}

/// One row of the day's learning: a program or one of the reader's own
/// schedules, whichever it is.
class _Item {
  _Item({required this.calendar, required this.label, required this.reference, required this.color, required this.streak, required this.open, this.meta, this.details});
  final String calendar, label, reference;
  final Color color;
  final int streak;
  final String? meta;
  final void Function(BuildContext context) open;

  /// The schedule's own page, for the reader's schedules.
  final void Function(BuildContext context)? details;
}

/// The day's learning as it lies on the table: a pile of books, spines out,
/// in the cloth their shelves show them in. Each has its tick beside it, and
/// a book that is learned is thinner, so the pile goes down through the day.
class _Pile extends StatelessWidget {
  const _Pile({required this.items, required this.day});
  final List<_Item> items;
  final DateTime day;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, item) in items.indexed) _PileBook(item: item, day: day, inset: const [0.0, 10.0, 4.0, 14.0, 7.0][i % 5]),
          const ShelfLedge(),
        ],
      );
}

/// One book of the pile: the program and the place stamped on its spine, and
/// a check big enough for a thumb.
class _PileBook extends StatelessWidget {
  const _PileBook({required this.item, required this.day, required this.inset});
  final _Item item;
  final DateTime day;

  /// How much shorter the book is than the longest: no two are bound alike.
  final double inset;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final library = context.watch<LibraryState>();
    final done = library.isDone(item.calendar, day);
    final streak = item.streak;
    final small = TextStyle(color: _stamp, fontSize: 13, fontWeight: FontWeight.w500);
    final program = Text(item.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: small);
    final reference = Text(
      item.reference,
      maxLines: done ? 1 : 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontFamily: serif, fontFamilyFallback: serifFallback, fontSize: done ? 15 : 20, fontWeight: FontWeight.w700, height: 1.2, color: _stamp),
    );
    // The gilt rules at the head and foot of a spine.
    Widget rule() => Container(width: 2, color: faded(_gilt, 0.75));
    final book = Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => item.open(context),
        onLongPress: item.details == null ? null : () => item.details!(context),
        borderRadius: BorderRadius.circular(Corners.book),
        child: Ink(
          decoration: Eink.enabled
              ? BoxDecoration(color: Colors.white, border: Border.all(width: 1.5), borderRadius: BorderRadius.circular(Corners.book))
              : BoxDecoration(
                  borderRadius: BorderRadius.circular(Corners.book),
                  // Lit from above, as the standing spines are from the side.
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color.lerp(item.color, Colors.white, 0.10)!, item.color, item.color, Color.lerp(item.color, Colors.black, 0.28)!],
                    stops: const [0, 0.12, 0.82, 1],
                  ),
                ),
          child: AnimatedSize(
            duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : Eink.duration(context, const Duration(milliseconds: 260)),
            curve: Curves.easeOutCubic,
            alignment: AlignmentDirectional.centerStart,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: done ? 44 : 72),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(width: 10),
                    rule(),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: done ? 6 : 10),
                        child: done
                            ? Row(
                                children: [
                                  Flexible(child: program),
                                  const SizedBox(width: 10),
                                  Flexible(flex: 2, child: reference),
                                ],
                              )
                            : Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Row(
                                    children: [
                                      Flexible(child: program),
                                      if (streak > 1) ...[
                                        const SizedBox(width: 10),
                                        Icon(Icons.local_fire_department, size: 15, color: _gilt),
                                        Text(' $streak', style: small.copyWith(color: _gilt, fontWeight: FontWeight.w700)),
                                      ],
                                      if (item.meta != null) ...[
                                        const SizedBox(width: 10),
                                        Text(item.meta!, style: small.copyWith(color: _gilt, fontWeight: FontWeight.w700)),
                                      ],
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  reference,
                                ],
                              ),
                      ),
                    ),
                    if (item.details != null)
                      Center(
                        child: IconButton(
                          tooltip: context.t.scheduleTooltip,
                          onPressed: () => item.details!(context),
                          icon: Icon(Icons.event_note_outlined, color: _stamp),
                        ),
                      )
                    else
                      const SizedBox(width: 14),
                    rule(),
                    const SizedBox(width: 10),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Row(
        children: [
          Expanded(child: Padding(padding: EdgeInsetsDirectional.only(end: inset), child: book)),
          const SizedBox(width: 10),
          Tooltip(
            message: done ? context.t.markNotLearned : context.t.markLearned,
            child: InkResponse(
              onTap: () {
                // A small knock in the hand as it is ticked off.
                if (!done && !Eink.enabled) HapticFeedback.lightImpact();
                library.setDone(item.calendar, !done, day);
              },
              radius: 26,
              child: AnimatedContainer(
                duration: Eink.duration(context, const Duration(milliseconds: 160)),
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: done ? paper.accent : Colors.transparent,
                  border: Border.all(color: done ? paper.accent : faded(paper.muted, 0.6), width: 2),
                ),
                child: done ? Icon(Icons.check_rounded, color: paper.accentContrast, size: 26) : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A row of the panel at the foot of the page: a place it leads to.
class _LinkRow extends StatelessWidget {
  const _LinkRow({required this.icon, required this.label, required this.onTap, this.last = false});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    return Column(
      children: [
        ListTile(
          leading: Icon(icon, color: paper.muted, size: 22),
          title: Text(label, style: const TextStyle(fontSize: 15.5)),
          trailing: Icon(Icons.chevron_right, color: paper.muted),
          onTap: onTap,
        ),
        if (!last) const Divider(height: 1, indent: 54),
      ],
    );
  }
}

/// Where the reader left off, at the head of the page: the book, the place,
/// and one plain button. Quiet, as the pile below it is not.
class _ContinueCard extends StatelessWidget {
  const _ContinueCard({required this.entry});
  final RecentEntry entry;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    // The binding of the book itself, as its shelf shows it.
    final book = context.read<Session>().catalog.bookBySku(entry.place.sku);
    final cloth = book == null ? clothFor(entry.place.cat) : clothFor(book.category, book.id);
    final title = entry.title.isNotEmpty ? entry.title : entry.book;
    final sub = [if (entry.title.isNotEmpty) entry.book, timeAgo(entry.at, context.t)].where((s) => s.isNotEmpty).join(', ');
    void open() => context.push(entry.place.route);
    return Material(
      color: paper.panel,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Corners.panel), side: Eink.enabled ? const BorderSide(width: 2) : BorderSide.none),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: open,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 14, 14, 14),
          child: Row(
            children: [
              // The book's own cover; until it is here, or where there is
              // none, the book as it stands on the shelf, gilt head and all.
              BookCover(
                sku: entry.place.sku,
                width: 48,
                height: 68,
                fallback: Container(
                  width: 34,
                  height: 68,
                  decoration: BoxDecoration(
                    color: Eink.enabled ? Colors.white : cloth,
                    border: Eink.enabled ? Border.all(width: 1.5) : Border(top: BorderSide(color: _gilt, width: 3)),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: paper.fg, fontFamily: serif, fontFamilyFallback: serifFallback, fontSize: 18, fontWeight: FontWeight.w700, height: 1.2),
                    ),
                    const SizedBox(height: 2),
                    Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: paper.muted, fontSize: 13.5)),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              // Ink, and a word, not a play arrow: this opens a book.
              FilledButton(
                onPressed: open,
                style: FilledButton.styleFrom(
                  backgroundColor: paper.fg,
                  foregroundColor: paper.bg,
                  minimumSize: const Size(0, 44),
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
                child: Text(context.t.continueReading),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What do you learn? Every program, grouped by shelf, to follow or not.
class _ProgramPicker extends StatelessWidget {
  const _ProgramPicker();

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<Settings>();
    final paper = Paper.of(context);
    final followed = settings.followed;
    void toggle(String id, bool on) {
      settings.update((s) {
        final next = [...s.followed];
        if (on && !next.contains(id)) next.add(id);
        if (!on) next.remove(id);
        s.following = next;
      });
    }

    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(8, 16, 8, 12),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: Text(context.t.whatDoYouLearn, style: TextStyle(fontFamily: serif, fontFamilyFallback: serifFallback, fontSize: 20, fontWeight: FontWeight.w800, color: paper.fg)),
        ),
        _OwnSchedules(),
        for (final c in categories)
          if (c.yomi.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 2),
              child: Row(
                children: [
                  Container(width: 10, height: 10, decoration: BoxDecoration(color: clothFor(c.id), borderRadius: BorderRadius.circular(2))),
                  const SizedBox(width: 8),
                  Text(context.t.shelfTitle(c), style: labelStyle(paper)),
                ],
              ),
            ),
            for (final p in c.yomi)
              CheckboxListTile(
                dense: true,
                value: followed.contains(p.type),
                onChanged: (v) => toggle(p.type, v ?? false),
                title: Text(context.t.program(p.type, p.label), style: const TextStyle(fontSize: 15)),
                controlAffinity: ListTileControlAffinity.trailing,
              ),
          ],
      ],
    );
  }
}

/// The reader's own schedules in the picker, and the way to make one.
class _OwnSchedules extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final store = context.watch<ScheduleStore>();
    void go(String path) {
      final router = GoRouter.of(context);
      Navigator.of(context).maybePop();
      router.push(path);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
          child: Text(context.t.yourSchedulesCaps, style: labelStyle(paper)),
        ),
        for (final s in store.schedules)
          ListTile(
            dense: true,
            leading: Container(width: 6, height: 28, decoration: BoxDecoration(color: clothFor(s.category, s.bookId), borderRadius: BorderRadius.circular(2))),
            title: Text(s.displayName, style: const TextStyle(fontSize: 15)),
            subtitle: s.paused ? Text(context.t.paused) : null,
            trailing: const Icon(Icons.chevron_right),
            onTap: () => go('/schedules/${s.id}'),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(onPressed: () => go('/schedules/new'), icon: const Icon(Icons.add), label: Text(context.t.newSchedule)),
          ),
        ),
        const Divider(height: 18),
      ],
    );
  }
}
