import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../l10n/strings.dart';
import '../../render/model.dart';
import '../../render/outline.dart';
import '../../state/reader.dart';
import '../../state/settings.dart';
import '../theme.dart';
import '../widgets/popover.dart';

/// The colours one statement type is drawn in on one paper.
///
/// The publisher's colours are pastels made for a white page; laid flat
/// they wash out light paper and glare on night. So each is mixed into the
/// page only as far as body ink and the muted ink of intros stay at 4.5:1
/// over it, whatever colour the reader picks; and the accent of citations
/// and footnote markers, which on some papers barely makes 4.5:1 even bare,
/// is drawn darker (or lighter) over the band until it does.
class StatementInk {
  StatementInk._(this.band, this.chip, this.chipInk, this.edge, this.muted, this.accent);

  /// Behind the statement's text.
  final Color band;

  /// Behind the type's name, at the head of the statement.
  final Color chip;

  /// The type's name.
  final Color chipInk;

  /// The rule down the statement's start edge.
  final Color edge;

  /// The paper's muted and accent inks, as drawn over [band].
  final Color muted, accent;

  // Keyed by the colours that decide it: a palette is rebuilt on every
  // theme change, so the Paper itself would never match twice.
  static final _cache = <(int, int, int, int, int), StatementInk>{};

  factory StatementInk.of(Color colour, Paper paper) {
    final key = (colour.toARGB32(), paper.bg.toARGB32(), paper.fg.toARGB32(), paper.muted.toARGB32(), paper.accent.toARGB32());
    final known = _cache[key];
    if (known != null) return known;
    final dark = paper.bg.computeLuminance() < 0.3;
    final band = readableMix(colour, paper, dark ? 0.12 : 0.22);
    final chip = readableMix(colour, paper, dark ? 0.32 : 0.6);
    final chipInk = Paper.contrast(paper.fg, chip) >= Paper.minContrast ? paper.fg : Paper.inkOn(chip);
    // A pastel edge vanishes on cream; pulled a little toward the ink it
    // still reads as its colour.
    final edge = dark ? colour : Color.lerp(colour, paper.fg, 0.25)!;
    if (_cache.length > 64) _cache.clear();
    return _cache[key] = StatementInk._(band, chip, chipInk, edge, readableOn(paper.muted, band, paper.fg), readableOn(paper.accent, band, paper.fg));
  }

  /// [paper] with its muted and accent inks as drawn over the band, for the
  /// text inside it.
  Paper paperFor(Paper paper) => Paper(
        bg: band,
        bgSoft: paper.bgSoft,
        panel: paper.panel,
        panelStrong: paper.panelStrong,
        fg: paper.fg,
        muted: muted,
        border: paper.border,
        accent: accent,
        accent2: paper.accent2,
        accentContrast: paper.accentContrast,
        highlight: paper.highlight,
      );
}

/// [ink] as it is, or moved toward [toward] (the body ink) just far enough to
/// read at 4.5:1 on [over].
Color readableOn(Color ink, Color over, Color toward) {
  for (var t = 0.0; t <= 1.0; t += 0.05) {
    final c = Color.lerp(ink, toward, t)!;
    if (Paper.contrast(c, over) >= Paper.minContrast) return c;
  }
  return toward;
}

/// [colour] mixed into [paper]'s page at up to [strength], backed off until
/// body ink and the muted ink keep 4.5:1 over it (a muted ink the palette
/// never brought to 4.5:1 is kept from losing more).
Color readableMix(Color colour, Paper paper, double strength) {
  bool keeps(Color ink, Color over) {
    final before = Paper.contrast(ink, paper.bg);
    final after = Paper.contrast(ink, over);
    return after >= Paper.minContrast || (before < Paper.minContrast && after >= before * 0.99);
  }

  for (var a = strength; a > 0; a -= 0.02) {
    final mixed = Color.alphaBlend(colour.withValues(alpha: a), paper.bg);
    if (keeps(paper.fg, mixed) && keeps(paper.muted, mixed)) return mixed;
  }
  return paper.bg;
}

/// [colour] at the strongest alpha up to [strength] that, laid over the
/// printed page — over its letters as well as the paper between them —
/// leaves the letters at 4.5:1 against the paper.
///
/// The Vilna page is a picture, so a tint cannot go under its ink; this is
/// the next best thing.
Color overlayTint(Color colour, Paper paper, {double? strength}) {
  final dark = paper.bg.computeLuminance() < 0.3;
  for (var a = strength ?? (dark ? 0.18 : 0.3); a > 0; a -= 0.02) {
    final tint = colour.withValues(alpha: a);
    if (Paper.contrast(Color.alphaBlend(tint, paper.fg), Color.alphaBlend(tint, paper.bg)) >= Paper.minContrast) return tint;
  }
  return colour.withValues(alpha: 0);
}

/// A block of a typed statement, marked as the reader's settings ask: a
/// faint band of its type's colour, a rule down its start edge, and on the
/// statement's first block the type's name — as the publisher's own app
/// heads each statement with its type.
///
/// Consecutive blocks of one statement join into one band; a new statement
/// starts a little apart, under its name.
class StatementBand extends StatelessWidget {
  const StatementBand({super.key, required this.type, required this.head, required this.rtl, required this.paper, required this.em, required this.colour, required this.child});
  final StatementType type;
  final bool head;

  /// Which side the text starts on: the rule and the name go there.
  final bool rtl;
  final Paper paper;
  final double em;
  final Color colour;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ink = StatementInk.of(colour, paper);
    final edge = BorderSide(color: ink.edge, width: 3);
    final label = Text(
      context.t.statementType(type),
      style: TextStyle(fontSize: em * 0.62, fontWeight: FontWeight.w700, letterSpacing: context.t.rtl ? 0 : 0.9, color: ink.chipInk, height: 1.2),
    );
    return Padding(
      padding: EdgeInsets.only(top: head ? em * 0.5 : 0),
      child: Container(
        decoration: BoxDecoration(
          color: ink.band,
          border: Border(left: rtl ? BorderSide.none : edge, right: rtl ? edge : BorderSide.none),
        ),
        padding: EdgeInsets.only(left: rtl ? em * 0.35 : em * 0.6, right: rtl ? em * 0.6 : em * 0.35, top: head ? em * 0.4 : 0),
        child: Column(
          crossAxisAlignment: rtl ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (head)
              Padding(
                padding: EdgeInsets.only(bottom: em * 0.35),
                child: Semantics(
                  container: true,
                  child: Container(
                    padding: EdgeInsets.symmetric(horizontal: em * 0.45, vertical: em * 0.12),
                    decoration: BoxDecoration(color: ink.chip, borderRadius: BorderRadius.circular(em * 0.3)),
                    child: label,
                  ),
                ),
              ),
            // The column above aligns the name; the text keeps its full width.
            SizedBox(width: double.infinity, child: child),
          ],
        ),
      ),
    );
  }
}

// ── The outline ─────────────────────────────────────────────────────────────

/// The current section's statements as a compact outline: each one's type
/// and first words, an answer set in under the question it follows, the
/// publisher's sugya breaks between. A tap goes to the statement.
class OutlineSheet extends StatelessWidget {
  const OutlineSheet({super.key, required this.onOpen});

  /// Called with the statement's id once the sheet should close.
  final void Function(String id) onOpen;

  @override
  Widget build(BuildContext context) {
    final reader = context.watch<ReaderController>();
    final settings = context.watch<Settings>();
    final entries = buildOutline(reader.currentStatements);
    return PopoverScroll(
      builder: (context, controller) => OutlineList(
        entries: entries,
        settings: settings,
        current: reader.currentUnit,
        title: reader.sectionTitle.isEmpty ? reader.title : reader.sectionTitle,
        controller: controller,
        onOpen: onOpen,
      ),
    );
  }
}

/// The outline itself, apart from the reader, so it can be shown (and tested)
/// on its own.
class OutlineList extends StatelessWidget {
  const OutlineList({super.key, required this.entries, required this.settings, required this.onOpen, this.current = '', this.title = '', this.controller});
  final List<OutlineEntry> entries;
  final Settings settings;
  final void Function(String id) onOpen;
  final String current;
  final String title;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final t = context.t;
    return ListView(
      controller: controller,
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(t.sugyaOutline, style: Theme.of(context).textTheme.titleMedium),
        ),
        if (title.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(title, style: TextStyle(color: paper.muted, fontSize: 13)),
          ),
        const SizedBox(height: 10),
        if (entries.isEmpty)
          Padding(
            padding: const EdgeInsets.all(4),
            child: Text(t.outlineEmpty, style: TextStyle(color: paper.muted)),
          ),
        for (final e in entries) ...[
          if (e.sugyaStart)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
              child: Row(
                children: [
                  Text(t.newSugya.toUpperCase(), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: 1.1, color: paper.muted)),
                  const SizedBox(width: 8),
                  Expanded(child: Divider(color: paper.border, height: 1)),
                ],
              ),
            ),
          _OutlineRow(entry: e, settings: settings, current: e.statement.id == current, onTap: () => onOpen(e.statement.id)),
        ],
      ],
    );
  }
}

class _OutlineRow extends StatelessWidget {
  const _OutlineRow({required this.entry, required this.settings, required this.current, required this.onTap});
  final OutlineEntry entry;
  final Settings settings;
  final bool current;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final st = entry.statement;
    final type = st.type;
    final ink = type == null ? null : StatementInk.of(Color(settings.statementColor(type)), paper);
    // The English reads left to right whatever the interface does; Hebrew
    // first words (an edition without English) right to left.
    final hebrew = RegExp(r'^[^A-Za-z]*[֐-׿]').hasMatch(st.preview);
    return Material(
      color: current ? paper.accent.withValues(alpha: 0.08) : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: EdgeInsetsDirectional.fromSTEB(4.0 + entry.depth * 22, 7, 4, 7),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (entry.depth > 0) Padding(padding: const EdgeInsetsDirectional.only(end: 4), child: Icon(Icons.subdirectory_arrow_right, size: 16, color: paper.muted)),
              SizedBox(
                width: 76,
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(color: ink?.chip ?? paper.panelStrong, borderRadius: BorderRadius.circular(6)),
                    child: Text(
                      type == null ? context.t.continuedStatement : context.t.statementType(type),
                      maxLines: 1,
                      overflow: TextOverflow.fade,
                      softWrap: false,
                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: ink?.chipInk ?? paper.muted),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  st.preview,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textDirection: hebrew ? TextDirection.rtl : TextDirection.ltr,
                  textAlign: hebrew ? TextAlign.right : TextAlign.left,
                  style: TextStyle(
                    fontFamily: hebrew ? hebrewSerif : serif,
                    fontFamilyFallback: serifFallback,
                    fontSize: 14.5,
                    height: 1.35,
                    color: paper.fg,
                    fontWeight: current ? FontWeight.w600 : FontWeight.w400,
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
