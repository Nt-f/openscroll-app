import 'package:go_router/go_router.dart';
import 'package:flutter/services.dart' show HapticFeedback, SystemNavigator;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../eink/eink.dart';
import '../eink/eink_theme.dart';
import '../eink/progress.dart';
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
import 'widgets/bookshelf.dart' show clothFor, displayReference;
import 'widgets/common.dart';
import 'widgets/popover.dart';
import '../l10n/strings.dart';


/// The day's letter on a luach, Sunday first.
const _hebrewWeekdays = ['א׳', 'ב׳', 'ג׳', 'ד׳', 'ה׳', 'ו׳', 'ש״ק'];

// The masthead is ink in both themes: the one bold block on the page.
Color get _ink => einkOr(const Color(0xFFFFFFFF), const Color(0xFF1D1A16));
Color get _cream => einkOr(const Color(0xFF000000), const Color(0xFFF4ECDC));
Color get _gold => einkOr(const Color(0xFF000000), const Color(0xFFE6C983));

DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// Today: a luach masthead with the week, then the day's learning — only the
/// programs this reader follows, as a checklist for the chosen day.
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
                  padding: EdgeInsets.fromLTRB(phone ? 16 : 28, 22, phone ? 16 : 28, 32),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Where the reader left off leads the page: the one
                      // thing most visits come to do.
                      if (isToday && library.recents.isNotEmpty) ...[
                        _ContinueCard(entry: library.recents.first),
                        const SizedBox(height: 22),
                      ],
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Text(
                            isToday ? context.t.dailyLearning : context.t.shortDate(_day),
                            style: TextStyle(fontFamily: serif, fontFamilyFallback: serifFallback, fontSize: 26, fontWeight: FontWeight.w800, color: paper.fg),
                          ),
                          const Spacer(),
                          if (readings.isNotEmpty)
                            Text.rich(
                              TextSpan(children: [
                                TextSpan(text: '$done', style: TextStyle(fontWeight: FontWeight.w800, color: paper.accent, fontSize: 18)),
                                TextSpan(text: context.t.learnedOf(readings.length), style: TextStyle(color: paper.muted, fontSize: 14)),
                              ]),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: BusyBar(
                          value: readings.isEmpty ? 0 : done / readings.length,
                          minHeight: 8,
                          backgroundColor: paper.panelStrong,
                          color: paper.accent,
                        ),
                      ),
                      const SizedBox(height: 16),
                      if (readings.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 24),
                          child: Text(
                            settings.followed.isEmpty ? context.t.chooseToBuild : context.t.nothingScheduled,
                            style: TextStyle(color: paper.muted),
                          ),
                        )
                      else
                        for (final item in readings) _SederRow(item: item, day: _day),
                      if (reviews.isNotEmpty) ChazarahSection(items: reviews, today: today),
                      const SizedBox(height: 6),
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Builder(
                            builder: (b) => TextButton.icon(
                              onPressed: () => showPopover<void>(context: context, anchor: rectOf(b), width: 380, builder: (_) => const _ProgramPicker()),
                              icon: const Icon(Icons.tune, size: 18),
                              label: Text(
                                schedules.isEmpty
                                    ? context.t.following(settings.followed.length, allPrograms.length)
                                    : context.t.followingWithSchedules(settings.followed.length, allPrograms.length, schedules.length),
                              ),
                            ),
                          ),
                          TextButton.icon(
                            onPressed: () => context.push('/chazarah'),
                            icon: const Icon(Icons.replay, size: 18),
                            label: Text(context.t.chazarah),
                          ),
                          TextButton.icon(
                            onPressed: () => context.push('/stats'),
                            icon: const Icon(Icons.insights_outlined, size: 18),
                            label: Text(context.t.statsShort),
                          ),
                          // Paper for the days without a device; nothing a
                          // Kindle can print.
                          if (!Eink.enabled)
                            TextButton.icon(
                              onPressed: () => context.push('/print'),
                              icon: const Icon(Icons.print_outlined, size: 18),
                              label: Text(context.t.printTitle),
                            ),
                        ],
                      ),
                      // Said only once it is true, and only quietly.
                      if (prefetched)
                        Padding(
                          padding: const EdgeInsetsDirectional.only(start: 12, top: 2),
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
    return Container(
      decoration: BoxDecoration(color: _ink, border: Eink.enabled ? const Border(bottom: BorderSide(width: 2)) : null),
      padding: EdgeInsetsDirectional.fromSTEB(phone ? 16 : 28, phone ? 14 : 22, phone ? 12 : 28, 16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      context.t.mastheadDate(day),
                      style: TextStyle(color: _gold, fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 1.6),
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
              const SizedBox(height: 4),
              Text(
                heb.isEmpty ? context.t.today : heb,
                textDirection: heb.isEmpty ? TextDirection.ltr : TextDirection.rtl,
                textAlign: TextAlign.right,
                style: TextStyle(fontFamily: hebrewSerif, fontSize: phone ? 38 : 46, fontWeight: FontWeight.w700, color: _cream, height: 1.15),
              ),
              const SizedBox(height: 14),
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
    final fg = selected ? _ink : (future ? faded(_cream, 0.45) : _cream);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Semantics(
        button: true,
        selected: selected,
        child: Material(
          color: selected ? _cream : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: Container(
              height: 84,
              decoration: isToday && !selected
                  ? BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: faded(_gold, 0.7), width: 1.5))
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
                        fontSize: hebrewLetter ? 13 : 11,
                        fontWeight: hebrewLetter ? null : FontWeight.w700,
                        letterSpacing: hebrewLetter ? null : 0.8,
                        color: selected ? faded(_ink, 0.6) : _gold,
                      ),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(date, style: TextStyle(fontFamily: hebrewSerif, fontSize: 19, fontWeight: FontWeight.w700, color: fg, height: 1.1)),
                  Text(civil, maxLines: 1, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: fg.withValues(alpha: 0.65), height: 1.3)),
                  const SizedBox(height: 4),
                  _Dot(status: status, onLight: selected),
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
  const _Dot({required this.status, required this.onLight});
  final int status;
  final bool onLight;

  @override
  Widget build(BuildContext context) {
    final color = onLight ? einkOr(Colors.black, const Color(0xFF7A2E2A)) : _gold;
    return Container(
      width: 7,
      height: 7,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: status == 2 ? color : Colors.transparent,
        border: Border.all(color: status == 0 ? color.withValues(alpha: 0.3) : color, width: 1.5),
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

/// One program of the seder: the shelf's colour, the program, the place,
/// and a check big enough for a thumb.
class _SederRow extends StatelessWidget {
  const _SederRow({required this.item, required this.day});
  final _Item item;
  final DateTime day;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final library = context.watch<LibraryState>();
    final done = library.isDone(item.calendar, day);
    final streak = item.streak;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: paper.panel,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => item.open(context),
          onLongPress: item.details == null ? null : () => item.details!(context),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(width: 7, color: item.color),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(14, 12, 6, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                item.label.toUpperCase(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: paper.muted, fontSize: 11.5, fontWeight: FontWeight.w800, letterSpacing: 1.1),
                              ),
                            ),
                            if (streak > 1) ...[
                              const SizedBox(width: 8),
                              Icon(Icons.local_fire_department, size: 14, color: paper.accent),
                              Text(' $streak', style: TextStyle(color: paper.accent, fontSize: 12, fontWeight: FontWeight.w800)),
                            ],
                            if (item.meta != null) ...[
                              const SizedBox(width: 8),
                              Text(item.meta!, style: TextStyle(color: paper.accent, fontSize: 12, fontWeight: FontWeight.w700)),
                            ],
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          item.reference,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: serif,
                            fontFamilyFallback: serifFallback,
                            fontSize: 21,
                            fontWeight: FontWeight.w800,
                            height: 1.2,
                            color: done ? paper.muted : paper.fg,
                            decoration: done ? TextDecoration.lineThrough : null,
                            decorationColor: paper.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (item.details != null)
                  Center(
                    child: IconButton(
                      tooltip: context.t.scheduleTooltip,
                      onPressed: () => item.details!(context),
                      icon: Icon(Icons.event_note_outlined, color: paper.muted),
                    ),
                  ),
                Center(
                  child: Padding(
                    padding: const EdgeInsetsDirectional.only(end: 10),
                    child: Tooltip(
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
                            border: Border.all(color: done ? paper.accent : faded(paper.muted, 0.5), width: 2),
                          ),
                          child: done ? Icon(Icons.check_rounded, color: paper.accentContrast, size: 26) : null,
                        ),
                      ),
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

/// Where the reader left off, at the head of the page: the book's own cloth,
/// its spine, and one plain button.
class _ContinueCard extends StatelessWidget {
  const _ContinueCard({required this.entry});
  final RecentEntry entry;

  @override
  Widget build(BuildContext context) {
    // The binding of the book itself, as its shelf shows it.
    final book = context.read<Session>().catalog.bookBySku(entry.place.sku);
    final cloth = Eink.enabled ? _ink : (book == null ? clothFor(entry.place.cat) : clothFor(book.category, book.id));
    final ink = Eink.enabled ? _cream : const Color(0xFFFFFFFF);
    final title = entry.title.isNotEmpty ? entry.title : entry.book;
    final sub = [if (entry.title.isNotEmpty) entry.book, timeAgo(entry.at, context.t)].where((s) => s.isNotEmpty).join(' · ');
    void open() => context.push(entry.place.route);
    return Material(
      color: cloth,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24), side: Eink.enabled ? const BorderSide(width: 2) : BorderSide.none),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: open,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  // The book as it stands on the shelf: its spine, gold band
                  // and all.
                  Container(
                    width: 46,
                    height: 64,
                    decoration: BoxDecoration(
                      color: Eink.enabled ? null : Color.lerp(cloth, Colors.black, 0.22),
                      border: Eink.enabled ? Border.all(color: ink, width: 1.5) : Border(top: BorderSide(color: faded(_gold, 0.7), width: 3)),
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(3)),
                      boxShadow: Eink.enabled ? null : const [BoxShadow(color: Color(0x40000000), blurRadius: 12, offset: Offset(0, 6))],
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(context.t.continueCaps, style: TextStyle(color: faded(ink, 0.85), fontSize: 11.5, fontWeight: FontWeight.w800, letterSpacing: 1.3)),
                        const SizedBox(height: 3),
                        Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: ink, fontFamily: serif, fontFamilyFallback: serifFallback, fontSize: 22, fontWeight: FontWeight.w800, height: 1.15),
                        ),
                        const SizedBox(height: 2),
                        Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: faded(ink, 0.8), fontSize: 13)),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              // A plain button, not a play arrow: this opens a book.
              SizedBox(
                height: 48,
                child: TextButton(
                  onPressed: open,
                  style: TextButton.styleFrom(
                    backgroundColor: Eink.enabled ? _cream : const Color(0x2EFFFFFF),
                    foregroundColor: Eink.enabled ? _ink : ink,
                    shape: StadiumBorder(side: BorderSide(color: Eink.enabled ? _ink : const Color(0x59FFFFFF))),
                    textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                  child: Text(context.t.continueReading),
                ),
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
                  Text(context.t.shelfTitle(c).toUpperCase(), style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, letterSpacing: 1.1, color: paper.muted)),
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
          child: Text(context.t.yourSchedulesCaps, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, letterSpacing: 1.1, color: paper.muted)),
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
