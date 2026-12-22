import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../eink/eink.dart';
import '../../eink/eink_theme.dart';
import '../../core/catalog.dart';
import '../../core/storage.dart' show VolumePresence;
import '../../state/downloads.dart';
import '../../state/library.dart';
import '../../state/session.dart';
import 'menus.dart';
import 'popover.dart' show rectOf;
import '../theme.dart';
import '../../l10n/strings.dart';
import '../../core/daily_learning.dart' show gematria;

/// The cloth colour of each shelf's bindings. A set is bound alike, as the
/// printed sets are, so a shelf reads as one set at a glance and shelves are
/// told apart by colour before any title is read.
const _shelfCloth = <String, Color>{
  'talmud-bavli': Color(0xFF6E2A2A),
  'talmud-yerushalmi': Color(0xFF2F4A3A),
  'siddur': Color(0xFF22344F),
  'torah-chumash': Color(0xFF5A3B22),
  'mishnios': Color(0xFF2E4E58),
  'halachah': Color(0xFF4B2F4A),
  'jewish-thought': Color(0xFF6A5220),
  'daily-dose-of-torah': Color(0xFF3F4A2A),
  'rambam': Color(0xFF3D3A2F),
};

/// Loose books (ebooks) are not a set: each gets its own binding.
const _looseCloth = [
  Color(0xFF6E2A2A), Color(0xFF22344F), Color(0xFF2F4A3A), Color(0xFF5A3B22),
  Color(0xFF4B2F4A), Color(0xFF2E4E58), Color(0xFF6A5220), Color(0xFF3D3A2F),
];

Color get _gold => einkOr(const Color(0xFF000000), const Color(0xFFE6C983));

int _hash(String s) {
  var h = 0;
  for (final c in s.codeUnits) {
    h = (h * 31 + c) & 0x7fffffff;
  }
  return h;
}

Color clothFor(String categoryId, [String bookId = '']) =>
    _shelfCloth[categoryId] ?? _looseCloth[_hash(bookId) % _looseCloth.length];

const shelfHebrew = <String, String>{
  'talmud-bavli': 'תלמוד בבלי',
  'talmud-yerushalmi': 'תלמוד ירושלמי',
  'siddur': 'סידור',
  'torah-chumash': 'תורה',
  'mishnios': 'משניות',
  'halachah': 'הלכה',
  'jewish-thought': 'מחשבה',
  'rambam': 'רמב״ם',
};

/// Tractate names in Hebrew, keyed by the catalog's English spelling folded
/// to letters only. Shared by Bavli, Yerushalmi and Mishnah.
const _tractates = <String, String>{
  'berachos': 'ברכות', 'peah': 'פאה', 'demai': 'דמאי', 'kilayim': 'כלאים', 'sheviis': 'שביעית',
  'terumos': 'תרומות', 'maasros': 'מעשרות', 'maasersheni': 'מעשר שני', 'challah': 'חלה', 'orlah': 'ערלה',
  'bikkurim': 'ביכורים', 'shabbos': 'שבת', 'eruvin': 'עירובין', 'pesachim': 'פסחים', 'shekalim': 'שקלים',
  'yoma': 'יומא', 'succah': 'סוכה', 'beitzah': 'ביצה', 'roshhashanah': 'ראש השנה', 'taanis': 'תענית',
  'megillah': 'מגילה', 'moedkatan': 'מועד קטן', 'chagigah': 'חגיגה', 'yevamos': 'יבמות', 'kesubos': 'כתובות',
  'nedarim': 'נדרים', 'nazir': 'נזיר', 'sotah': 'סוטה', 'gittin': 'גיטין', 'kiddushin': 'קידושין',
  'bavakamma': 'בבא קמא', 'bavametzia': 'בבא מציעא', 'bavabasra': 'בבא בתרא', 'sanhedrin': 'סנהדרין',
  'makkos': 'מכות', 'shevuos': 'שבועות', 'eduyos': 'עדיות', 'avodahzarah': 'עבודה זרה', 'avos': 'אבות',
  'horayos': 'הוריות', 'zevachim': 'זבחים', 'menachos': 'מנחות', 'chullin': 'חולין', 'bechoros': 'בכורות',
  'arachin': 'ערכין', 'temurah': 'תמורה', 'kereisos': 'כריתות', 'meilah': 'מעילה', 'tamid': 'תמיד',
  'middos': 'מדות', 'kinnim': 'קנים', 'keilim': 'כלים', 'ohalos': 'אהלות', 'negaim': 'נגעים',
  'parah': 'פרה', 'taharos': 'טהרות', 'mikvaos': 'מקואות', 'niddah': 'נדה', 'machshirin': 'מכשירין',
  'zavim': 'זבים', 'tevulyom': 'טבול יום', 'yadayim': 'ידים', 'uktzin': 'עוקצין',
};

/// The Hebrew name of a tractate title ("Bava Kamma", "Orlah/Bikkurim"), or ''.
String tractateHebrew(String title) {
  final first = title.split('/').first.toLowerCase().replaceAll(RegExp('[^a-z]'), '');
  return _tractates[first] ?? '';
}

/// A book's name for the interface: the Hebrew one in a Hebrew or Yiddish
/// interface when the catalog's title is a tractate we can name, otherwise
/// the catalog's own (English) title.
String displayTitle(BuildContext context, String title) {
  if (!context.t.rtl) return title;
  final heb = tractateHebrew(title);
  return heb.isEmpty ? title : heb;
}

/// A daily reading's reference for the interface: in Hebrew or Yiddish, a
/// daf ("Arachin 2", "Sukkah 17b") becomes "ערכין ב" / "סוכה יז:". Anything
/// else (a mishnah, a siman, a chapter title) stays as the calendar gives it.
String displayReference(BuildContext context, String reference) => referenceIn(context.t, reference);

/// [displayReference] in the language of [t], for what is shown outside a
/// page (the home-screen widget, reminders).
String referenceIn(S t, String reference) {
  if (!t.rtl) return reference;
  final m = RegExp(r'^(.+?) (\d+)([ab])?$').firstMatch(reference);
  if (m == null) return reference;
  var heb = tractateHebrew(m[1]!);
  if (heb.isEmpty && m[1]!.toLowerCase() == 'sukkah') heb = 'סוכה';
  if (heb.isEmpty) return reference;
  final amud = switch (m[3]) { 'a' => '.', 'b' => ':', _ => '' };
  return '$heb ${gematria(int.parse(m[2]!))}$amud';
}

/// What fits on a spine: the publisher's name is on every book, so it goes.
String spineTitle(String title) => title.replaceFirst(RegExp(r'^ArtScroll\s+', caseSensitive: false), '');

/// How much of a book is on the device, as the Offline shelves show it on
/// the spine: the share downloaded and the share kept from reading.
///
/// Each volume counts equally, as a reader thinks of a set ("two of four
/// volumes"), not by bytes: a volume not yet here has no known size.
@immutable
class SpineGauge {
  const SpineGauge({required this.downloaded, required this.kept});

  factory SpineGauge.of(List<VolumePresence> volumes) {
    if (volumes.isEmpty) return const SpineGauge(downloaded: 0, kept: 0);
    var d = 0.0, k = 0.0;
    for (final v in volumes) {
      d += v.downloaded ? 1 : 0;
      k += v.keptFraction;
    }
    return SpineGauge(downloaded: d / volumes.length, kept: k / volumes.length);
  }

  final double downloaded, kept;

  double get total => (downloaded + kept).clamp(0.0, 1.0);
  bool get complete => downloaded >= 0.999;

  /// The figure on the foot. Rounded, but never to 100 for a book with a
  /// page missing, nor to 0 for one with any page here.
  int get percent {
    final p = (total * 100).round();
    if (complete) return 100;
    if (p >= 100) return 99;
    if (p == 0 && total > 0) return 1;
    return p;
  }
}

const _gaugeTrack = Color(0x61000000);

/// The thin bar down a spine's shaded edge: solid gold from the foot for the
/// downloaded share, striped gold above it for the kept-from-reading share.
class _GaugePainter extends CustomPainter {
  const _GaugePainter(this.gauge);
  final SpineGauge gauge;

  @override
  void paint(Canvas canvas, Size size) {
    final r = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(2));
    canvas.save();
    canvas.clipRRect(r);
    canvas.drawRect(Offset.zero & size, Paint()..color = _gaugeTrack);
    final dl = gauge.downloaded.clamp(0.0, 1.0);
    final d = size.height * dl;
    final k = size.height * gauge.kept.clamp(0.0, 1.0 - dl);
    canvas.drawRect(Rect.fromLTWH(0, size.height - d, size.width, d), Paint()..color = _gold);
    // Stripes, 2px bright and 2px faint, as the printed legend draws them.
    final faint = Paint()..color = faded(_gold, 0.25);
    final bright = Paint()..color = _gold;
    final top = size.height - d - k;
    for (var y = size.height - d; y > top; y -= 4) {
      final mid = (y - 2).clamp(top, y);
      canvas.drawRect(Rect.fromLTRB(0, mid, size.width, y), bright);
      canvas.drawRect(Rect.fromLTRB(0, (y - 4).clamp(top, mid), size.width, mid), faint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GaugePainter old) => old.gauge.downloaded != gauge.downloaded || old.gauge.kept != gauge.kept;
}

/// One book standing on a shelf: a cloth spine, its title stamped in gold down
/// the length, the Hebrew name across the foot. Thicker for more volumes.
///
/// With a [gauge] (the Offline shelves) it also shows how much of the book is
/// on the device, a brighter top band once all of it is, and the share
/// stored on the foot in place of the volume count; [selected] lifts it off
/// the shelf with a ring.
class BookSpine extends StatelessWidget {
  const BookSpine({super.key, required this.book, this.height = 168, this.onTap, this.gauge, this.selected = false});
  final CatalogBook book;
  final double height;
  final VoidCallback? onTap;
  final SpineGauge? gauge;
  final bool selected;

  static double widthFor(CatalogBook book) => (32 + book.volumes.length * 8).clamp(32, 72).toDouble();

  Future<void> _bookMenu(BuildContext context) async {
    final t = context.t;
    final library = context.read<LibraryState>();
    final downloads = context.read<Downloads>();
    final skus = {for (final v in book.volumes) v.sku};
    final recent = library.recents.where((r) => skus.contains(r.place.sku)).firstOrNull;
    // Downloaded, or only kept from reading: Remove takes both, as its
    // question says.
    final store = context.read<Session>().store;
    final stored = [for (final sku in skus) if (downloads.isDownloaded(sku) || store.presence(sku).any) sku];
    final choice = await showActionMenu<String>(
      context: context,
      anchor: rectOf(context),
      // The whole title: on a phone the long press is what the spine's
      // tooltip would have answered, and a spine shortens a long title.
      header: displayTitle(context, book.title),
      groups: [
        [
          if (recent != null) MenuAction(value: 'continue', label: t.continueReading, subtitle: recent.title.isEmpty ? null : recent.title, icon: Icons.bookmark_outline),
          MenuAction(value: 'open', label: t.openBook, icon: Icons.auto_stories_outlined),
        ],
        if (stored.isNotEmpty) [MenuAction(value: 'remove', label: t.remove, icon: Icons.delete_outline, destructive: true)],
      ],
    );
    if (!context.mounted) return;
    switch (choice) {
      case 'continue':
        context.push(recent!.place.route);
      case 'open':
        context.push(book.path);
      case 'remove':
        final ok = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: Text(t.removeBook(displayTitle(context, book.title))),
            content: Text(t.removeBookMessage),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: Text(t.cancel)),
              FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(t.remove)),
            ],
          ),
        );
        if (ok == true) {
          for (final sku in stored) {
            await downloads.delete(sku);
          }
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final gauge = this.gauge;
    // The library's own dot; the Offline shelves say more with the gauge.
    final offline = gauge == null && book.volumes.isNotEmpty && book.volumes.every((v) => context.read<Session>().store.isMarkedDownloaded(v.sku));
    final cloth = clothFor(book.category, book.id);
    final heb = tractateHebrew(book.title);
    final vols = book.volumes.length;
    // A little height variation keeps a long row from looking ruled.
    final h = height - (_hash(book.id) % 4) * 4;
    final width = widthFor(book);
    final band = gauge == null ? 0.55 : (gauge.complete ? 0.75 : 0.35);
    final spine = Semantics(
      button: true,
      selected: gauge == null ? null : selected,
      label: gauge == null ? context.t.spineLabel(book.title, vols, offline) : context.t.spineStored(book.title, gauge.percent),
      child: Tooltip(
        message: book.title,
        waitDuration: const Duration(milliseconds: 600),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap ?? () => context.push(book.path),
            // A long press offers what can be done with the book without
            // opening it, as a long press on a book does elsewhere.
            onLongPress: gauge == null && onTap == null && !Eink.enabled ? () => _bookMenu(context) : null,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(3)),
            child: Ink(
              width: width,
              height: h,
              // E-ink: a line drawing of the book, black on the paper.
              decoration: Eink.enabled
                  ? BoxDecoration(
                      color: Colors.white,
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(3)),
                      border: Border.all(width: 1.5),
                    )
                  : BoxDecoration(
                borderRadius: const BorderRadius.vertical(top: Radius.circular(3)),
                gradient: LinearGradient(
                  colors: [
                    Color.lerp(cloth, Colors.white, 0.10)!,
                    cloth,
                    cloth,
                    Color.lerp(cloth, Colors.black, 0.28)!,
                  ],
                  stops: const [0, 0.12, 0.82, 1],
                ),
                border: Border(top: BorderSide(color: faded(_gold, band), width: 3)),
              ),
              child: ExcludeSemantics(
                child: Stack(children: [
                  // On the shaded (right) edge whatever the interface's
                  // direction: the cloth is lit from the left either way,
                  // so the gauge stays where the binding curves away.
                  if (gauge != null)
                    Positioned(right: 4, top: 9, bottom: 32, width: 4, child: CustomPaint(painter: _GaugePainter(gauge))),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(2, 10, 2, 8),
                    child: Column(
                      children: [
                        Expanded(
                          child: Padding(
                            // Clear of the gauge.
                            padding: EdgeInsets.only(right: gauge == null ? 0 : 7),
                            child: RotatedBox(
                              quarterTurns: 1,
                              child: Center(
                                child: Text(
                                  spineTitle(book.title),
                                  maxLines: width >= 40 ? 2 : 1,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontFamily: serif,
                                    fontFamilyFallback: serifFallback,
                                    fontWeight: FontWeight.w600,
                                    fontSize: 12.5,
                                    height: 1.1,
                                    letterSpacing: 0.5,
                                    color: _gold,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (heb.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          SizedBox(
                            width: width - 6,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(heb, textDirection: TextDirection.rtl, style: TextStyle(fontFamily: hebrewSerif, fontSize: 13, color: _gold)),
                            ),
                          ),
                        ],
                        const SizedBox(height: 5),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            if (offline) ...[
                              Container(width: 5, height: 5, decoration: BoxDecoration(color: _gold, shape: BoxShape.circle)),
                              const SizedBox(width: 3),
                            ],
                            // A drawn tick: the spine's serif has no ✓ glyph.
                            if (gauge != null && gauge.complete)
                              Icon(Icons.check, size: 11, color: faded(_gold, 0.85))
                            else
                              Text(
                                gauge != null ? '${gauge.percent}%' : (vols > 1 ? '$vols' : ''),
                                textDirection: TextDirection.ltr,
                                style: TextStyle(fontSize: gauge != null ? 9.5 : 9, fontWeight: FontWeight.w700, color: faded(_gold, gauge != null ? 0.85 : 0.75)),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
    if (gauge == null) return spine;
    final ring = Paper.of(context).accent2;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      curve: Curves.easeOut,
      transform: Matrix4.translationValues(0, selected ? -8 : 0, 0),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          spine,
          if (selected)
            Positioned(
              left: -3,
              right: -3,
              top: -3,
              bottom: 0,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.all(color: ring, width: 2),
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(5)),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The plank a row of books stands on.
class ShelfLedge extends StatelessWidget {
  const ShelfLedge({super.key});

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      height: 10,
      decoration: BoxDecoration(
        color: Eink.enabled ? Colors.black : dark ? const Color(0xFF3A3026) : const Color(0xFFCDB894),
        borderRadius: BorderRadius.circular(2),
        boxShadow: Eink.enabled ? null : [BoxShadow(color: Colors.black.withValues(alpha: dark ? 0.5 : 0.28), blurRadius: 10, offset: const Offset(0, 6), spreadRadius: -4)],
      ),
    );
  }
}

/// One shelf of the library: its name, then its books in a row that scrolls
/// sideways (a phone shows five or six spines, a desktop twenty).
class ShelfRow extends StatelessWidget {
  const ShelfRow({
    super.key,
    required this.category,
    required this.books,
    required this.total,
    this.spineHeight = 168,
    this.langs = const [],
    this.lang,
    this.onLang,
    this.summary,
    this.spineBuilder,
    this.action,
  });
  final Category category;
  final List<CatalogBook> books;
  final int total;
  final double spineHeight;

  /// In place of the book count, and then the heading does not lead to the
  /// shelf's page (the Offline shelves: "2 of 5 complete").
  final String? summary;

  /// Draws each book instead of a plain [BookSpine]. The row is
  /// [spineHeight] tall; a builder may stand its spines shorter, to leave
  /// room for a lifted one.
  final Widget Function(BuildContext context, CatalogBook book)? spineBuilder;

  /// The shelf's editions, and the one shown; a menu switches between them.
  final List<String> langs;
  final String? lang;
  final ValueChanged<String>? onLang;

  /// Beside the count (download all, on the library page).
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final heb = shelfHebrew[category.id] ?? '';
    void open() => context.go('/library/${category.id}');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: summary == null ? open : null,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                // The name on its own line, so a phone shows it whole; the
                // Hebrew one and the count beneath.
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        context.t.shelfTitle(category),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontFamily: serif, fontFamilyFallback: serifFallback, fontSize: 21, fontWeight: FontWeight.w700, color: paper.fg, height: 1.25),
                      ),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          // A Hebrew or Yiddish interface already gives it.
                          if (heb.isNotEmpty && !context.t.rtl) ...[
                            Text(heb, textDirection: TextDirection.rtl, style: TextStyle(fontFamily: hebrewSerif, fontSize: 16, color: paper.muted)),
                            const SizedBox(width: 10),
                          ],
                          Flexible(
                            child: Text(summary ?? context.t.books(total), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, color: paper.muted)),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (langs.length > 1 && onLang != null)
                  Builder(
                    builder: (b) => InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () async {
                        final picked = await pickChoice<String>(
                          context: b,
                          title: context.t.edition,
                          options: {for (final l in langs) l: context.t.language(l)},
                          value: lang ?? langs.first,
                          anchor: rectOf(b),
                        );
                        if (picked != null) onLang!(picked);
                      },
                    child: Container(
                      padding: const EdgeInsetsDirectional.fromSTEB(12, 6, 6, 6),
                      margin: const EdgeInsetsDirectional.only(end: 4),
                      decoration: ShapeDecoration(color: paper.panel, shape: StadiumBorder(side: Eink.enabled ? const BorderSide(width: 1.5) : BorderSide.none)),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Text(context.t.language(lang ?? langs.first), style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: paper.fg)),
                        Icon(Icons.arrow_drop_down, size: 18, color: paper.muted),
                      ]),
                    ),
                  ),
                  ),
                ?action,
                if (summary == null) Icon(Icons.chevron_right, size: 22, color: paper.muted),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        _ScrollingShelf(books: books, spineHeight: spineHeight, spineBuilder: spineBuilder),
        const ShelfLedge(),
      ],
    );
  }
}

/// A whole shelf's books as a bookcase: rows of spines, each on its own
/// ledge, filled as wide as the page allows.
class Bookcase extends StatelessWidget {
  const Bookcase({super.key, required this.books, this.spineHeight = 176});
  final List<CatalogBook> books;
  final double spineHeight;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      const gap = 3.0;
      final rows = <List<CatalogBook>>[];
      var row = <CatalogBook>[];
      var used = 0.0;
      for (final b in books) {
        final w = BookSpine.widthFor(b);
        if (row.isNotEmpty && used + gap + w > box.maxWidth - 12) {
          rows.add(row);
          row = [];
          used = 0;
        }
        used += (row.isEmpty ? 0 : gap) + w;
        row.add(b);
      }
      if (row.isNotEmpty) rows.add(row);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final r in rows) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: SizedBox(
                height: spineHeight,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (var i = 0; i < r.length; i++) ...[
                      if (i > 0) const SizedBox(width: gap),
                      BookSpine(book: r[i], height: spineHeight),
                    ],
                  ],
                ),
              ),
            ),
            const ShelfLedge(),
            const SizedBox(height: 22),
          ],
        ],
      );
    });
  }
}

/// The sideways-scrolling row of a [ShelfRow], made to work with a mouse as
/// well as a finger: Flutter does not drag a list with a mouse by default,
/// and a plain wheel scrolls the page, so here a mouse can drag the books,
/// grab the scrollbar, use the arrows at either end, or shift+wheel.
class _ScrollingShelf extends StatefulWidget {
  const _ScrollingShelf({required this.books, required this.spineHeight, this.spineBuilder});
  final List<CatalogBook> books;
  final double spineHeight;
  final Widget Function(BuildContext context, CatalogBook book)? spineBuilder;

  @override
  State<_ScrollingShelf> createState() => _ScrollingShelfState();
}

class _ScrollingShelfState extends State<_ScrollingShelf> {
  final _controller = ScrollController();
  bool _atStart = true, _atEnd = false, _hover = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_update);
    WidgetsBinding.instance.addPostFrameCallback((_) => _update());
  }

  void _update() {
    if (!mounted || !_controller.hasClients) return;
    final p = _controller.position;
    // On the first frame the shelf has not been measured yet: nothing to say.
    if (!p.hasContentDimensions || !p.hasPixels) return;
    final start = p.pixels <= p.minScrollExtent + 1;
    final end = p.pixels >= p.maxScrollExtent - 1;
    if (start != _atStart || end != _atEnd) {
      setState(() {
        _atStart = start;
        _atEnd = end;
      });
    }
  }

  void _page(int direction) {
    final p = _controller.position;
    final target = (p.pixels + direction * p.viewportDimension * 0.8).clamp(p.minScrollExtent, p.maxScrollExtent);
    if (Eink.enabled) {
      _controller.jumpTo(target);
    } else {
      _controller.animateTo(target, duration: const Duration(milliseconds: 380), curve: Curves.easeOutCubic);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 600;

    Widget arrow(int direction) => Align(
          alignment: direction < 0 ? AlignmentDirectional.centerStart : AlignmentDirectional.centerEnd,
          child: AnimatedOpacity(
            // No hover on a touch panel: on e-ink the arrows stay.
            opacity: _hover || Eink.enabled ? 1 : 0.0,
            duration: Eink.duration(context, const Duration(milliseconds: 150)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: IconButton.filledTonal(
                tooltip: (direction < 0) != context.t.rtl ? context.t.scrollLeft : context.t.scrollRight,
                onPressed: () => _page(direction),
                style: IconButton.styleFrom(
                  backgroundColor: faded(paper.panel, 0.92),
                  foregroundColor: paper.fg,
                  side: BorderSide(color: paper.border),
                  fixedSize: const Size(44, 44),
                ),
                icon: Icon(direction < 0 ? Icons.chevron_left : Icons.chevron_right),
              ),
            ),
          ),
        );

    final list = ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(
        dragDevices: {PointerDeviceKind.touch, PointerDeviceKind.mouse, PointerDeviceKind.trackpad, PointerDeviceKind.stylus},
        scrollbars: false,
      ),
      child: ListView.separated(
        controller: _controller,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        itemCount: widget.books.length,
        separatorBuilder: (_, _) => const SizedBox(width: 3),
        itemBuilder: (context, i) => Align(
          alignment: Alignment.bottomCenter,
          child: widget.spineBuilder?.call(context, widget.books[i]) ?? BookSpine(book: widget.books[i], height: widget.spineHeight),
        ),
      ),
    );

    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: widget.spineHeight,
            child: Stack(
              children: [
                Positioned.fill(child: list),
                if (wide && !_atStart) Positioned.fill(child: arrow(-1)),
                if (wide && !_atEnd) Positioned.fill(child: arrow(1)),
              ],
            ),
          ),
          // A thin bar a mouse can grab; it stays out of the way on a phone.
          if (wide && !(_atStart && _atEnd))
            _ShelfScrollbar(controller: _controller, visible: _hover),
        ],
      ),
    );
  }
}

class _ShelfScrollbar extends StatelessWidget {
  const _ShelfScrollbar({required this.controller, required this.visible});
  final ScrollController controller;
  final bool visible;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => LayoutBuilder(builder: (context, box) {
        if (!controller.hasClients || !controller.position.hasContentDimensions) return const SizedBox(height: 14);
        final p = controller.position;
        final extent = p.maxScrollExtent;
        final width = box.maxWidth;
        final thumb = (width * p.viewportDimension / (extent + p.viewportDimension)).clamp(48.0, width);
        final travel = width - thumb;
        final left = extent <= 0 ? 0.0 : travel * (p.pixels / extent).clamp(0.0, 1.0);
        void jumpBy(double dx) {
          if (travel <= 0) return;
          controller.jumpTo((p.pixels + dx * extent / travel).clamp(0.0, extent));
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragUpdate: (d) => jumpBy(d.delta.dx),
          // A click on the track pages towards it, as a desktop scrollbar does.
          onTapUp: (d) {
            final x = d.localPosition.dx;
            if (x < left || x > left + thumb) {
              final target = (p.pixels + (x < left ? -1 : 1) * p.viewportDimension * 0.8).clamp(0.0, extent);
              if (Eink.enabled) {
                controller.jumpTo(target);
              } else {
                controller.animateTo(target, duration: const Duration(milliseconds: 300), curve: Curves.easeOutCubic);
              }
            }
          },
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: SizedBox(
              height: 14,
              child: Stack(
                children: [
                  Positioned(
                    left: left,
                    width: thumb,
                    top: 4,
                    height: visible ? 7 : 4,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: paper.muted.withValues(alpha: visible ? 0.55 : 0.25),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      }),
    );
  }
}
