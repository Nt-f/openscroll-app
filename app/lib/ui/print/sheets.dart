import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/daily_learning.dart' show hebrewParts;
import '../../core/print_plan.dart';
import '../../l10n/strings.dart';
import '../theme.dart' show hebrewSerif, serif, serifFallback;

/// A letter-size sheet, in points: what every printout is laid out on.
const letterSheet = Size(612, 792);

/// Ink for paper: black, and greys a printer makes cleanly.
const ink = Color(0xFF000000);
const inkSoft = Color(0xFF444444);
const inkFaint = Color(0xFF9A9A9A);
const restShade = Color(0xFFEAEAEA);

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

const _serif = TextStyle(fontFamily: serif, fontFamilyFallback: serifFallback, color: ink, height: 1);
const _hebrew = TextStyle(fontFamily: hebrewSerif, color: ink, height: 1);

/// Figures all one width, so dates and dafim stand in columns.
const _tabular = [FontFeature.tabularFigures(), FontFeature.liningFigures()];

/// What is learned, as its book and the place in it: "Arachin" and "19". The
/// book alone when there is no place at the end.
(String, String) splitReading(String reading) {
  final at = RegExp(r'\s(?=[^\s]*[0-9][^\s]*$)').firstMatch(reading);
  return at == null ? (reading, '') : (reading.substring(0, at.start), reading.substring(at.end));
}

/// One day: its weekday, the day of the civil month and of the Hebrew one,
/// what is learned, and a box to tick.
///
/// A month is named on its 1st and on the first row of a face, not on every
/// row, and a book is in bold where it begins: what changes is what the eye
/// is given to find.
class _DayRow extends StatelessWidget {
  const _DayRow({required this.row, required this.info, required this.size, required this.height, required this.first, required this.newBook});
  final ScheduleRow row;
  final ScheduleSheetInfo info;
  final double size, height;

  /// The first row of its face.
  final bool first;

  /// Its book is not the day before's.
  final bool newBook;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final d = row.day;
    final hebrew = hebrewParts(info.hebrewDate(d));
    final before = first ? null : hebrewParts(info.hebrewDate(DateTime(d.year, d.month, d.day - 1)));
    final small = _serif.copyWith(fontSize: size * 0.86, color: inkSoft, fontFeatures: _tabular);
    final reading = row.reading;
    final (book, place) = reading == null ? ('', '') : splitReading(reading);
    final month = first || d.day == 1;
    final hebrewMonth = first || (hebrew != null && hebrew.month != before?.month);
    return Container(
      height: height,
      padding: EdgeInsets.symmetric(horizontal: size * 0.4),
      decoration: BoxDecoration(
        color: row.rest ? restShade : null,
        // A new week: a hairline over its Sunday.
        border: d.weekday == DateTime.sunday && !first ? const Border(top: BorderSide(color: inkFaint, width: 0.4)) : null,
      ),
      child: Row(
        children: [
          SizedBox(
            width: size * 4.4,
            child: Text(t.weekdayShort(d.weekday), maxLines: 1, softWrap: false, overflow: TextOverflow.visible, style: small.copyWith(fontWeight: row.rest ? FontWeight.w700 : null, color: row.rest ? ink : inkSoft)),
          ),
          SizedBox(width: size * 2.1, child: month ? Text(t.monthShort(d.month), maxLines: 1, softWrap: false, overflow: TextOverflow.visible, style: small.copyWith(fontWeight: FontWeight.w700, color: ink)) : null),
          SizedBox(width: size * 1.3, child: Text('${d.day}', textAlign: TextAlign.right, style: small.copyWith(color: ink))),
          SizedBox(width: size * 0.9),
          Expanded(
            child: reading == null
                ? Text('—', style: _serif.copyWith(fontSize: size, color: inkFaint))
                : Text.rich(
                    TextSpan(children: [
                      TextSpan(text: book, style: TextStyle(fontWeight: newBook || first ? FontWeight.w700 : FontWeight.w400)),
                      if (place.isNotEmpty) TextSpan(text: '  $place', style: const TextStyle(fontWeight: FontWeight.w700)),
                    ]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _serif.copyWith(fontSize: size, fontFeatures: _tabular),
                  ),
          ),
          Text.rich(
            TextSpan(children: [
              TextSpan(text: hebrew?.day ?? ''),
              if (hebrewMonth && hebrew != null) TextSpan(text: ' ${hebrew.month}', style: const TextStyle(fontWeight: FontWeight.w700, color: ink)),
            ]),
            textDirection: TextDirection.rtl,
            maxLines: 1,
            style: _hebrew.copyWith(fontSize: size * 0.95, color: inkSoft),
          ),
          SizedBox(width: size * 0.7),
          Container(
            width: size * 0.9,
            height: size * 0.9,
            decoration: reading == null ? null : BoxDecoration(border: Border.all(color: inkSoft, width: 0.55), borderRadius: BorderRadius.circular(size * 0.18)),
          ),
        ],
      ),
    );
  }
}

/// A face's days, one under another.
class _Days extends StatelessWidget {
  const _Days({required this.rows, required this.before, required this.info, required this.size, required this.height});
  final List<ScheduleRow> rows;

  /// What was learned the day before the first of them.
  final String? before;
  final ScheduleSheetInfo info;
  final double size, height;

  @override
  Widget build(BuildContext context) {
    var last = before;
    final out = <Widget>[];
    for (final (i, r) in rows.indexed) {
      final reading = r.reading;
      final fresh = reading != null && (last == null || splitReading(last).$1 != splitReading(reading).$1);
      if (reading != null) last = reading;
      out.add(_DayRow(row: r, info: info, size: size, height: height, first: i == 0, newBook: fresh));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: out);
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
  const BookmarkStrip({super.key, required this.info, required this.rows, required this.index, required this.count, required this.fill, this.before});
  final ScheduleSheetInfo info;
  final List<ScheduleRow> rows;
  final int index, count;

  /// Days on the fullest of the strips: every strip's rows are as high as
  /// lets that one fill its length, so all of them are cut alike.
  final int fill;
  final String? before;

  static const _head = 62.0, _foot = 14.0;

  @override
  Widget build(BuildContext context) {
    final height = (bookmarkStrip.height - 20 - _head - _foot) / fill;
    return SizedBox.fromSize(
      size: bookmarkStrip,
      child: _CutFrame(
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: _head,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    // One line, drawn smaller when the name is long.
                    FittedBox(fit: BoxFit.scaleDown, child: Text(info.title, style: _serif.copyWith(fontSize: 14, fontWeight: FontWeight.w700))),
                    const SizedBox(height: 6),
                    FittedBox(fit: BoxFit.scaleDown, child: Text(_hebrewSpan(info, rows), textDirection: TextDirection.rtl, style: _hebrew.copyWith(fontSize: 9.5))),
                    const SizedBox(height: 4),
                    Text(_span(context.t, rows), style: _serif.copyWith(fontSize: 7.5, color: inkSoft)),
                    const SizedBox(height: 7),
                    Container(height: 0.9, color: ink),
                    const SizedBox(height: 3),
                  ],
                ),
              ),
              _Days(rows: rows, before: before, info: info, size: 7.4, height: height),
              const Spacer(),
              Text('${index + 1} / $count', textAlign: TextAlign.center, style: _serif.copyWith(fontSize: 6.5, color: inkSoft)),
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

/// The mini book's cover: a title page, in a double rule.
class MiniCover extends StatelessWidget {
  const MiniCover({super.key, required this.info, required this.rows});
  final ScheduleSheetInfo info;
  final List<ScheduleRow> rows;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(20),
        child: DecoratedBox(
          decoration: BoxDecoration(border: Border.all(color: ink, width: 1.6)),
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: Container(
              decoration: BoxDecoration(border: Border.all(color: ink, width: 0.5)),
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 30),
              child: Column(
                children: [
                  const Spacer(flex: 3),
                  Text(info.title, textAlign: TextAlign.center, style: _serif.copyWith(fontSize: 25, fontWeight: FontWeight.w700, height: 1.15)),
                  const SizedBox(height: 14),
                  Container(width: 40, height: 1, color: ink),
                  const SizedBox(height: 14),
                  Text(_hebrewSpan(info, rows), textAlign: TextAlign.center, textDirection: TextDirection.rtl, style: _hebrew.copyWith(fontSize: 15, height: 1.3)),
                  const SizedBox(height: 5),
                  Text(_span(context.t, rows), textAlign: TextAlign.center, style: _serif.copyWith(fontSize: 10, color: inkSoft)),
                  const Spacer(flex: 4),
                  Text('OpenScroll', style: _serif.copyWith(fontSize: 8, color: inkSoft)),
                ],
              ),
            ),
          ),
        ),
      );
}

/// One page of the mini book's days.
class MiniDays extends StatelessWidget {
  const MiniDays({super.key, required this.info, required this.rows, required this.page, required this.fill, this.before});
  final ScheduleSheetInfo info;
  final List<ScheduleRow> rows;
  final int page;

  /// As for a [BookmarkStrip].
  final int fill;
  final String? before;

  static const _head = 34.0, _foot = 18.0;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: _head,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Expanded(child: Text(_span(context.t, rows), style: _serif.copyWith(fontSize: 11, fontWeight: FontWeight.w700))),
                      Text(_hebrewSpan(info, rows), textDirection: TextDirection.rtl, style: _hebrew.copyWith(fontSize: 11, fontWeight: FontWeight.w700)),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Container(height: 0.9, color: ink),
                  const SizedBox(height: 4),
                ],
              ),
            ),
            _Days(rows: rows, before: before, info: info, size: 8.4, height: (miniPage.height - 32 - _head - _foot) / fill),
            const Spacer(),
            Row(
              children: [
                Expanded(child: Text(info.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: _serif.copyWith(fontSize: 7, color: inkSoft))),
                Text('$page', style: _serif.copyWith(fontSize: 8, color: ink)),
              ],
            ),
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
  final faces = pagesOf(rows, bookmark ? bookmarkRows : miniRows);
  if (faces.isEmpty) return const [];
  final fill = faces.map((f) => f.length).reduce(math.max);
  // The reading before each face's first, to know a book that begins there.
  String? before(int i) => i == 0 ? null : faces.take(i).expand((f) => f).map((r) => r.reading).nonNulls.lastOrNull;
  if (bookmark) {
    final strips = [for (var i = 0; i < faces.length; i++) BookmarkStrip(info: info, rows: faces[i], index: i, count: faces.length, fill: fill, before: before(i))];
    return [for (var i = 0; i < strips.length; i += 3) BookmarkSheet(strips: strips.sublist(i, (i + 3).clamp(0, strips.length)))];
  }
  final pages = <Widget>[
    MiniCover(info: info, rows: rows),
    for (var i = 0; i < faces.length; i++) MiniDays(info: info, rows: faces[i], page: i + 1, fill: fill, before: before(i)),
  ];
  return [for (var i = 0; i < pages.length; i += 4) MiniSheet(pages: pages.sublist(i, (i + 4).clamp(0, pages.length)))];
}
