import 'package:material_ui/material_ui.dart';

import '../../core/toc.dart';
import '../theme.dart';
import '../../l10n/strings.dart';

/// A volume's contents, folded into chapters: a grid of numbered cells where
/// the entries are terse (dafim, simanim), a list where they have names.
class TocView extends StatelessWidget {
  const TocView({super.key, required this.entries, required this.onOpen, this.categoryId, this.current});

  final List<TocEntry> entries;
  final void Function(TocEntry entry) onOpen;
  final String? categoryId;

  /// The file being read, highlighted.
  final String? current;

  @override
  Widget build(BuildContext context) {
    final sections = groupToc(entries.where((e) => e.filename.isNotEmpty).toList());
    // The dedications, patrons and copyright pages come first in every
    // volume and can run to twenty rows; folded away, the chapters and dafim
    // a reader came for are what the page opens on.
    var lead = 0;
    while (lead < sections.length - 1 && _isFrontMatter(sections[lead])) {
      lead++;
    }
    final front = sections.take(lead).expand(_entriesOf).toList();
    final holdsCurrent = current != null && front.any((e) => e.filename == current);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (front.isNotEmpty)
          _FrontMatter(
            initiallyOpen: holdsCurrent,
            count: front.length,
            child: _cells(context, front.map((e) => toCell(e, categoryId: categoryId)).toList(), list: true),
          ),
        for (final s in sections.skip(lead)) _section(context, s),
      ],
    );
  }

  static final _frontWords = RegExp(
    r'dedicat|patron|tribute|copyright|haskam|acknowledg|invitation|prayer before|mesorah|guardians|associates|benefactor|sponsor|memoriam|digital edition|publisher|foundation',
    caseSensitive: false,
  );

  static Iterable<TocEntry> _entriesOf(TocSection s) => switch (s) {
        TocDense(:final entries) => entries,
        TocGroup(:final intro, :final entries) => [?intro, ...entries],
      };

  static bool _isFrontMatter(TocSection s) {
    if (s is TocGroup && _frontWords.hasMatch(s.name1)) return true;
    final entries = _entriesOf(s).toList();
    return entries.isNotEmpty && entries.every((e) => _frontWords.hasMatch('${e.name1} ${e.name2}'));
  }

  Widget _section(BuildContext context, TocSection section) {
    final paper = Paper.of(context);
    switch (section) {
      case TocDense(:final entries):
        final cells = entries.map((e) => toCell(e, preferName2: false, categoryId: categoryId)).toList();
        return Padding(padding: const EdgeInsets.only(bottom: 14), child: _cells(context, cells));
      case TocGroup(:final name1, :final intro, :final entries):
        final cells = entries.map((e) => toCell(e, categoryId: categoryId)).toList();
        return Padding(
          padding: const EdgeInsets.only(bottom: 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        shortenTitle(tocHeading(name1), categoryId),
                        style: const TextStyle(fontFamily: serif, fontFamilyFallback: serifFallback, fontWeight: FontWeight.w600, fontSize: 15.5),
                      ),
                    ),
                    if (intro != null)
                      TextButton(
                        onPressed: () => onOpen(intro),
                        style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                        child: Text(context.t.introduction, style: TextStyle(color: paper.accent, fontSize: 13)),
                      ),
                  ],
                ),
              ),
              _cells(context, cells),
            ],
          ),
        );
    }
  }

  Widget _cells(BuildContext context, List<TocCell> cells, {bool list = false}) {
    final paper = Paper.of(context);
    final terse = !list && cells.every((c) => c.label.isEmpty);
    if (terse) {
      return Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final c in cells)
            _Cell(
              selected: c.entry.filename == current,
              onTap: () => onOpen(c.entry),
              tooltip: c.full,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(c.index.isNotEmpty ? c.index : c.full, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
                  if (c.hebrew.isNotEmpty)
                    Text(c.hebrew, textDirection: TextDirection.rtl, style: TextStyle(fontFamily: hebrewSerif, fontSize: 12, color: paper.muted, height: 1.1)),
                ],
              ),
            ),
        ],
      );
    }
    return Column(
      children: [
        for (final c in cells)
          Material(
            color: c.entry.filename == current ? paper.accent.withValues(alpha: 0.10) : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => onOpen(c.entry),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (c.index.isNotEmpty && c.index.length <= 5 && c.label.isNotEmpty)
                      SizedBox(
                        width: 44,
                        child: Text(c.index, style: TextStyle(color: paper.accent, fontWeight: FontWeight.w600, fontFeatures: const [FontFeature.tabularFigures()])),
                      ),
                    Expanded(
                      child: Text(
                        c.index.isNotEmpty && c.index.length <= 5 && c.label.isNotEmpty ? c.label : (c.full.isNotEmpty ? c.full : c.label),
                        style: const TextStyle(height: 1.3),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _Cell extends StatelessWidget {
  const _Cell({required this.child, required this.onTap, required this.selected, required this.tooltip});
  final Widget child;
  final VoidCallback onTap;
  final bool selected;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 600),
      child: Material(
        color: selected ? paper.accent : paper.panel,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: selected ? paper.accent : paper.border)),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          // A fixed tile, so a grid of dafim lines up in columns. (Centring
          // inside an unconstrained box once stretched each daf across the
          // whole page, one per row.)
          child: SizedBox(
            width: 54,
            height: 48,
            child: Center(
              child: DefaultTextStyle.merge(
                style: TextStyle(color: selected ? paper.accentContrast : paper.fg),
                child: FittedBox(fit: BoxFit.scaleDown, child: child),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The folded front matter: one row that opens to the dedications,
/// patrons and copyright pages.
class _FrontMatter extends StatefulWidget {
  const _FrontMatter({required this.child, required this.count, this.initiallyOpen = false});
  final Widget child;
  final int count;
  final bool initiallyOpen;

  @override
  State<_FrontMatter> createState() => _FrontMatterState();
}

class _FrontMatterState extends State<_FrontMatter> {
  late bool _open = widget.initiallyOpen;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
              child: Row(
                children: [
                  Text(context.t.frontMatter, style: TextStyle(color: paper.muted, fontSize: 14, fontWeight: FontWeight.w500)),
                  Text('  ·  ${context.t.pages(widget.count)}', style: TextStyle(color: paper.muted, fontSize: 12.5)),
                  const Spacer(),
                  Icon(_open ? Icons.expand_less : Icons.expand_more, size: 20, color: paper.muted),
                ],
              ),
            ),
          ),
          if (_open) widget.child,
        ],
      ),
    );
  }
}
