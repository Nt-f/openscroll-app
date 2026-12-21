import 'package:material_ui/material_ui.dart';

import '../../core/daily_learning.dart' show hebrewParts;
import '../../core/print_plan.dart';
import '../../l10n/strings.dart';

/// A letter-size sheet, in points: what every printout is laid out on.
const letterSheet = Size(612, 792);

/// Ink for paper: black, and greys a printer makes cleanly.
const ink = Color(0xFF000000);
const inkSoft = Color(0xFF555555);
const inkFaint = Color(0xFFB0B0B0);
const restShade = Color(0xFFE6E6E6);

/// A bookmark: one strip of a sheet of three.
const bookmarkStrip = Size(180, 720);

/// A page of the mini book: a quarter of a sheet.
const miniPage = Size(306, 396);

/// How many days fit on one face of each.
const bookmarkRows = 60;
const miniRows = 28;

/// What a printed schedule is of, and how its days read.
class ScheduleSheetInfo {
  const ScheduleSheetInfo({required this.title, required this.hebrewDate});
  final String title;

  /// hebcal's rendering of a day's Hebrew date ("15th of Nisan, 5787").
  final String Function(DateTime day) hebrewDate;
}

String _span(S t, List<ScheduleRow> rows) {
  if (rows.isEmpty) return '';
  final a = rows.first.day, b = rows.last.day;
  final from = '${t.monthShort(a.month)} ${a.year}';
  final to = '${t.monthShort(b.month)} ${b.year}';
  return from == to ? from : '$from – $to';
}

String _hebrewSpan(ScheduleSheetInfo info, List<ScheduleRow> rows) {
  if (rows.isEmpty) return '';
  final a = hebrewParts(info.hebrewDate(rows.first.day));
  final b = hebrewParts(info.hebrewDate(rows.last.day));
  if (a == null || b == null) return '';
  final from = '${a.month} ${a.year}', to = '${b.month} ${b.year}';
  return from == to ? from : '$from – $to';
}

/// One day: its weekday and date, the Hebrew day of the month, what is
/// learned, and a circle to tick.
class _DayRow extends StatelessWidget {
  const _DayRow({required this.row, required this.info, required this.size, required this.height});
  final ScheduleRow row;
  final ScheduleSheetInfo info;
  final double size, height;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final d = row.day;
    final hebrew = hebrewParts(info.hebrewDate(d));
    final small = TextStyle(fontSize: size * 0.82, color: inkSoft, height: 1);
    return Container(
      height: height,
      padding: EdgeInsets.symmetric(horizontal: size * 0.35),
      decoration: BoxDecoration(
        color: row.rest ? restShade : null,
        // A new week: a hairline over its Sunday.
        border: d.weekday == DateTime.sunday ? const Border(top: BorderSide(color: inkFaint, width: 0.5)) : null,
      ),
      child: Row(
        children: [
          SizedBox(width: size * 4.1, child: Text(t.weekdayShort(d.weekday), maxLines: 1, overflow: TextOverflow.clip, style: small.copyWith(fontWeight: row.rest ? FontWeight.w700 : null, color: row.rest ? ink : inkSoft))),
          SizedBox(width: size * 3.4, child: Text('${d.day} ${t.monthShort(d.month)}', maxLines: 1, style: small)),
          SizedBox(
            width: size * 2.2,
            child: Text(hebrew?.day ?? '', textDirection: TextDirection.rtl, textAlign: TextAlign.center, style: small.copyWith(fontFamily: 'FrankRuhlLibre', fontSize: size * 0.95)),
          ),
          SizedBox(width: size * 0.5),
          Expanded(
            child: Text(
              row.reading ?? '—',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: size, height: 1, color: row.reading == null ? inkFaint : ink, fontWeight: FontWeight.w600),
            ),
          ),
          if (row.reading != null)
            Container(
              width: size * 0.95,
              height: size * 0.95,
              decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: inkSoft, width: 0.6)),
            ),
        ],
      ),
    );
  }
}

/// A dashed frame to cut along.
class _CutFrame extends StatelessWidget {
  const _CutFrame({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => CustomPaint(foregroundPainter: _DashPainter(), child: child);
}

class _DashPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = inkFaint
      ..strokeWidth = 0.6;
    void dashed(Offset a, Offset b) {
      final length = (b - a).distance;
      final step = (b - a) / length;
      for (var d = 0.0; d < length; d += 6) {
        canvas.drawLine(a + step * d, a + step * (d + 3).clamp(0, length), paint);
      }
    }

    dashed(Offset.zero, Offset(size.width, 0));
    dashed(Offset(size.width, 0), Offset(size.width, size.height));
    dashed(Offset(size.width, size.height), Offset(0, size.height));
    dashed(Offset(0, size.height), Offset.zero);
  }

  @override
  bool shouldRepaint(_DashPainter old) => false;
}

/// One bookmark: the schedule's name at the head, then its days.
class BookmarkStrip extends StatelessWidget {
  const BookmarkStrip({super.key, required this.info, required this.rows, required this.index, required this.count});
  final ScheduleSheetInfo info;
  final List<ScheduleRow> rows;
  final int index, count;

  @override
  Widget build(BuildContext context) {
    const rowHeight = 10.2, size = 7.0;
    return SizedBox.fromSize(
      size: bookmarkStrip,
      child: _CutFrame(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 10, 8, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(info.title, maxLines: 2, textAlign: TextAlign.center, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: ink, height: 1.15)),
              const SizedBox(height: 2),
              Text(_span(context.t, rows), textAlign: TextAlign.center, style: const TextStyle(fontSize: 7, color: inkSoft)),
              Text(_hebrewSpan(info, rows), textAlign: TextAlign.center, textDirection: TextDirection.rtl, style: const TextStyle(fontSize: 8, color: inkSoft, fontFamily: 'FrankRuhlLibre')),
              const SizedBox(height: 4),
              Container(height: 0.8, color: ink),
              const SizedBox(height: 2),
              for (final r in rows) _DayRow(row: r, info: info, size: size, height: rowHeight),
              const Spacer(),
              Text('${index + 1} / $count', textAlign: TextAlign.center, style: const TextStyle(fontSize: 6, color: inkFaint)),
            ],
          ),
        ),
      ),
    );
  }
}

/// A sheet of up to three bookmarks, side by side.
class BookmarkSheet extends StatelessWidget {
  const BookmarkSheet({super.key, required this.strips});
  final List<Widget> strips;

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: Colors.white,
        child: SizedBox.fromSize(
          size: letterSheet,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 36),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < 3; i++) i < strips.length ? strips[i] : SizedBox.fromSize(size: bookmarkStrip),
              ],
            ),
          ),
        ),
      );
}

/// The mini book's cover.
class MiniCover extends StatelessWidget {
  const MiniCover({super.key, required this.info, required this.rows});
  final ScheduleSheetInfo info;
  final List<ScheduleRow> rows;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(width: 40, height: 1.2, color: ink),
            const SizedBox(height: 16),
            Text(info.title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: ink, height: 1.15)),
            const SizedBox(height: 12),
            Text(_hebrewSpan(info, rows), textAlign: TextAlign.center, textDirection: TextDirection.rtl, style: const TextStyle(fontSize: 15, color: ink, fontFamily: 'FrankRuhlLibre')),
            const SizedBox(height: 4),
            Text(_span(context.t, rows), textAlign: TextAlign.center, style: const TextStyle(fontSize: 10, color: inkSoft)),
            const SizedBox(height: 16),
            Container(width: 40, height: 1.2, color: ink),
          ],
        ),
      );
}

/// One page of the mini book's days.
class MiniDays extends StatelessWidget {
  const MiniDays({super.key, required this.info, required this.rows, required this.page});
  final ScheduleSheetInfo info;
  final List<ScheduleRow> rows;
  final int page;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: Text(info.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 7.5, color: inkSoft, letterSpacing: 0.6, fontWeight: FontWeight.w700))),
                Text(_hebrewSpan(info, rows), textDirection: TextDirection.rtl, style: const TextStyle(fontSize: 9, color: ink, fontFamily: 'FrankRuhlLibre')),
              ],
            ),
            Text(_span(context.t, rows), style: const TextStyle(fontSize: 7, color: inkSoft)),
            const SizedBox(height: 4),
            Container(height: 0.8, color: ink),
            const SizedBox(height: 2),
            for (final r in rows) _DayRow(row: r, info: info, size: 8, height: 10.8),
            const Spacer(),
            Text('$page', textAlign: TextAlign.center, style: const TextStyle(fontSize: 7, color: inkSoft)),
          ],
        ),
      );
}

/// A sheet of four mini-book pages, two by two, with lines to cut along.
class MiniSheet extends StatelessWidget {
  const MiniSheet({super.key, required this.pages});
  final List<Widget> pages;

  @override
  Widget build(BuildContext context) {
    Widget cell(int i) => SizedBox.fromSize(size: miniPage, child: _CutFrame(child: i < pages.length ? pages[i] : const SizedBox.expand()));
    return ColoredBox(
      color: Colors.white,
      child: SizedBox.fromSize(
        size: letterSheet,
        child: Column(
          children: [
            Row(children: [cell(0), cell(1)]),
            Row(children: [cell(2), cell(3)]),
          ],
        ),
      ),
    );
  }
}

/// The schedule as letter sheets: bookmarks, three to a sheet, or a mini
/// book, a cover then a page a month or so, four to a sheet.
List<Widget> scheduleSheets(ScheduleSheetInfo info, List<ScheduleRow> rows, {required bool bookmark}) {
  if (bookmark) {
    final faces = pagesOf(rows, bookmarkRows);
    final strips = [for (var i = 0; i < faces.length; i++) BookmarkStrip(info: info, rows: faces[i], index: i, count: faces.length)];
    return [for (var i = 0; i < strips.length; i += 3) BookmarkSheet(strips: strips.sublist(i, (i + 3).clamp(0, strips.length)))];
  }
  final faces = pagesOf(rows, miniRows);
  final pages = <Widget>[
    MiniCover(info: info, rows: rows),
    for (var i = 0; i < faces.length; i++) MiniDays(info: info, rows: faces[i], page: i + 1),
  ];
  return [for (var i = 0; i < pages.length; i += 4) MiniSheet(pages: pages.sublist(i, (i + 4).clamp(0, pages.length)))];
}
