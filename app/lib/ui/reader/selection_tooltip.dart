import 'package:material_ui/material_ui.dart';

import '../../eink/eink.dart';
import '../../eink/eink_theme.dart';
import '../../core/catalog.dart';
import '../../l10n/strings.dart';
import '../../render/model.dart';
import '../../render/tzuras_hadaf.dart';
import '../theme.dart';

/// Where the selected phrase is on screen.
///
/// Every painted highlight of the selected phrase registers here (interlinear
/// paints it twice: Hebrew and English), with a way to ask for its current
/// global rectangle. The tooltip asks on every frame it is drawn, so it stays
/// over the phrase while the page scrolls without anything having to push a
/// position to it.
class SelectionAnchors extends ChangeNotifier {
  final _sources = <Object, Rect? Function()>{};
  final _bounds = <Object, Rect? Function()>{};

  /// A fixed rectangle used when there is no painted text to follow, such as
  /// a phrase tapped on the traditional page.
  Rect? fixed;

  /// What the tooltip over the selected text says. It is drawn by the
  /// highlight itself (the first one registered), inside the scrolling text,
  /// so it moves with the words rather than chasing them a frame behind.
  List<Run>? tooltip;
  bool tooltipHebrew = false;

  Object? get primary => _sources.isEmpty ? null : _sources.keys.first;

  void setTooltip(List<Run>? runs, {bool hebrew = false}) {
    if (identical(runs, tooltip) && hebrew == tooltipHebrew) return;
    tooltip = runs;
    tooltipHebrew = hebrew;
    notifyListeners();
  }

  /// [rect] is where the tooltip points (the first line); [bounds], when
  /// different, the whole of what this source painted, every line of it.
  void register(Object owner, Rect? Function() rect, {Rect? Function()? bounds}) {
    _sources[owner] = rect;
    _bounds[owner] = bounds ?? rect;
    notifyListeners();
  }

  void unregister(Object owner) {
    _bounds.remove(owner);
    if (_sources.remove(owner) != null) _tellAfter();
    if (identical(_tooltipOwner, owner)) _tooltipRect = _tooltipOwner = null;
  }

  bool _gone = false, _telling = false;

  /// Told once the frame is over: a phrase leaves as its paragraph is thrown
  /// away, when nothing may be asked to draw itself again.
  void _tellAfter() {
    if (_telling) return;
    _telling = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _telling = false;
        if (!_gone) notifyListeners();
      })
      ..ensureVisualUpdate();
  }

  @override
  void dispose() {
    _gone = true;
    super.dispose();
  }

  Object? _tooltipOwner;
  Rect? Function()? _tooltipRect;

  /// Where the tooltip face is drawn, for whatever else must keep clear of it.
  void setTooltipRect(Object owner, Rect? Function()? rect) {
    _tooltipOwner = rect == null ? null : owner;
    _tooltipRect = rect;
  }

  Rect? get tooltipRect => _tooltipRect?.call();

  /// Everything the selection painted on screen, every line of it, in global
  /// coordinates: what the selection's actions keep clear of.
  Rect? get bounds {
    Rect? all;
    for (final source in _bounds.values) {
      final r = source();
      if (r == null) continue;
      all = all == null ? r : all.expandToInclude(r);
    }
    return all ?? fixed;
  }

  void setFixed(Rect? rect) {
    fixed = rect;
    notifyListeners();
  }

  /// The topmost visible rectangle of the selection, in global coordinates.
  Rect? get current {
    Rect? best;
    for (final source in _sources.values) {
      final r = source();
      if (r == null) continue;
      if (best == null || r.top < best.top) best = r;
    }
    return best ?? fixed;
  }

  /// Ticked by the reader on scroll, so the tooltip redraws where the phrase
  /// has moved to.
  void moved() => notifyListeners();
}

class SelectionAnchorScope extends InheritedWidget {
  const SelectionAnchorScope({super.key, required this.anchors, required super.child});
  final SelectionAnchors anchors;

  static SelectionAnchors? maybeOf(BuildContext context) => context.getInheritedWidgetOfExactType<SelectionAnchorScope>()?.anchors;

  @override
  bool updateShouldNotify(SelectionAnchorScope old) => old.anchors != anchors;
}

/// The side of a phrase that is not already on screen: the translation while
/// reading the Hebrew, the Hebrew while reading the translation. Interlinear
/// sets both side by side already, so it shows nothing.
List<Run>? tooltipSide(PhrasePair? pair, ViewMode mode) {
  if (pair == null) return null;
  switch (mode) {
    case ViewMode.interlinear:
      return null;
    case ViewMode.translation:
      return pair.original.isNotEmpty ? pair.original : pair.translation;
    case ViewMode.tzurasHadaf:
      return pair.translation.isNotEmpty ? pair.translation : null;
    default:
      return pair.translation.isNotEmpty ? pair.translation : pair.original;
  }
}

/// A run's bold and italic, as the translation prints them: the bold is the
/// literal translation, the plain the elucidation around it.
TextStyle? _runStyle(Run r) {
  final bold = r.style & RunStyle.bold != 0, italic = r.style & RunStyle.italic != 0;
  if (!bold && !italic) return null;
  return TextStyle(fontWeight: bold ? FontWeight.w700 : null, fontStyle: italic ? FontStyle.italic : null);
}

/// A small ink label held over the selected phrase: always up while the
/// phrase is selected, never a sheet over the page.
class PhraseTooltip extends StatelessWidget {
  const PhraseTooltip({super.key, required this.anchors, required this.runs, required this.hebrew, required this.ceiling, this.readerMode = false, this.onTap});
  final SelectionAnchors anchors;
  final List<Run> runs;
  final bool hebrew;

  /// The lowest y the tooltip may rise to: under the reader's top bar.
  final double ceiling;
  final bool readerMode;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    return ListenableBuilder(
      listenable: anchors,
      builder: (context, _) {
        final rect = anchors.current;
        final size = MediaQuery.sizeOf(context);
        if (rect == null || rect.bottom < ceiling || rect.top > size.height) return const SizedBox.shrink();
        final settingsScale = MediaQuery.textScalerOf(context);
        final text = Text.rich(
          TextSpan(children: [for (final r in runs) TextSpan(text: r.text, style: _runStyle(r))]),
          textDirection: hebrew ? TextDirection.rtl : TextDirection.ltr,
          textScaler: settingsScale,
          style: TextStyle(
            color: paper.bg,
            fontSize: hebrew ? 17 : 14.5,
            height: 1.35,
            fontFamily: hebrew ? hebrewSerif : serif,
            fontFamilyFallback: serifFallback,
          ),
        );
        return Positioned.fill(
          child: CustomSingleChildLayout(
            delegate: _TooltipLayout(anchor: rect, ceiling: ceiling, maxWidth: (size.width - 24).clamp(0, 380)),
            child: GestureDetector(
              onTap: onTap,
              child: Container(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 9),
                decoration: BoxDecoration(
                  color: faded(paper.fg, 0.94),
                  borderRadius: BorderRadius.circular(9),
                  boxShadow: Eink.enabled ? null : [BoxShadow(color: Colors.black.withValues(alpha: 0.18), blurRadius: 12, offset: const Offset(0, 4))],
                ),
                child: text,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _TooltipLayout extends SingleChildLayoutDelegate {
  _TooltipLayout({required this.anchor, required this.ceiling, required this.maxWidth});
  final Rect anchor;
  final double ceiling, maxWidth;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => BoxConstraints(maxWidth: maxWidth, maxHeight: constraints.maxHeight * 0.4);

  @override
  Offset getPositionForChild(Size size, Size child) {
    const gap = 8.0, margin = 12.0;
    final x = (anchor.center.dx - child.width / 2).clamp(margin, size.width - child.width - margin);
    // Above the phrase; below it only when the top bar leaves no room.
    final above = anchor.top - gap - child.height;
    final y = above >= ceiling ? above : anchor.bottom + gap;
    return Offset(x, y);
  }

  @override
  bool shouldRelayout(_TooltipLayout old) => old.anchor != anchor || old.ceiling != ceiling || old.maxWidth != maxWidth;
}

/// The tooltip's face: ink box, the other side of the phrase, and — on the
/// Vilna page — the margin's notes on those words.
class TooltipFace extends StatelessWidget {
  const TooltipFace({super.key, required this.runs, required this.hebrew, this.notes = const [], this.notesOpen, this.onDismiss});
  final List<Run> runs;
  final bool hebrew;

  /// Mesoras HaShas, Ein Mishpat and the rest the publisher links to the
  /// tapped phrase. Empty everywhere but the Vilna page, where the face is
  /// exactly what it was without them.
  final List<PageNote> notes;

  /// Whether the notes start open; null leaves it to how many there are.
  final bool? notesOpen;

  /// When given, the face is a plain tooltip: a tap anywhere on it closes
  /// it (this is called), and the notes are always open, scrolled by a drag
  /// rather than folded by a tap.
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final text = runs.isEmpty
        ? null
        : Text.rich(
            TextSpan(children: [for (final r in runs) TextSpan(text: r.text, style: _runStyle(r))]),
            textDirection: hebrew ? TextDirection.rtl : TextDirection.ltr,
            style: TextStyle(
              color: paper.bg,
              fontSize: hebrew ? 17 : 14.5,
              height: 1.35,
              fontWeight: FontWeight.w400,
              fontStyle: FontStyle.normal,
              fontFamily: hebrew ? hebrewSerif : serif,
              fontFamilyFallback: serifFallback,
            ),
          );
    final ink = BoxDecoration(
      color: faded(paper.fg, 0.94),
      borderRadius: BorderRadius.circular(9),
      boxShadow: Eink.enabled ? null : [BoxShadow(color: Colors.black.withValues(alpha: 0.18), blurRadius: 12, offset: const Offset(0, 4))],
    );
    const padding = EdgeInsets.fromLTRB(12, 7, 12, 8);
    // Wider as the text is scaled up (the Vilna page scales it to the page's
    // own print, see [DafView]), so larger text is not just more lines.
    final widest = 380.0 * MediaQuery.textScalerOf(context).scale(14.5) / 14.5;
    final maxWidth = BoxConstraints(maxWidth: (MediaQuery.sizeOf(context).width - 24).clamp(0, widest));
    if (onDismiss case final dismiss?) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: dismiss,
        child: ConstrainedBox(
          constraints: maxWidth,
          child: Container(
            padding: padding,
            decoration: ink,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ?text,
                if (notes.isNotEmpty) MarginNotes(notes: notes, divided: text != null, foldable: false),
              ],
            ),
          ),
        ),
      );
    }
    if (notes.isEmpty) {
      return ConstrainedBox(
        constraints: maxWidth,
        child: Container(padding: padding, decoration: ink, child: text),
      );
    }
    // The notes make the face take taps, to open and scroll them, and only
    // they should: a decorated box counts as hit anywhere inside it, so the
    // ink is painted behind, out of hit testing, and the translation lets a
    // tap through to the page under it as the whole face did before.
    return ConstrainedBox(
      constraints: maxWidth,
      child: Stack(
        children: [
          Positioned.fill(child: IgnorePointer(child: DecoratedBox(decoration: ink))),
          Padding(
            padding: padding,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (text != null) IgnorePointer(child: text),
                MarginNotes(notes: notes, divided: text != null, startOpen: notesOpen),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The margin's notes on a phrase, under a small header that folds them.
///
/// A phrase on a busy daf can carry half a dozen, and a Torah Ohr note is a
/// whole verse: open by default they would bury the translation and most of
/// a phone's screen. So more than a couple start folded, the header saying
/// how many there are, and opened they scroll within a ceiling of their own.
class MarginNotes extends StatefulWidget {
  const MarginNotes({super.key, required this.notes, this.divided = true, this.startOpen, this.foldable = true});
  final List<PageNote> notes;

  /// Whether a tap on the header folds them. Not in a tooltip that a tap
  /// closes: there they are always open.
  final bool foldable;

  /// Open or folded to begin with; null opens up to [openUpTo] notes.
  final bool? startOpen;

  /// Whether a rule sets them off from a translation above. They are
  /// references rather than more of the sentence, and run straight on from
  /// the English they read as if the elucidation had continued.
  final bool divided;

  /// How many notes are shown without being asked for.
  static const openUpTo = 2;

  @override
  State<MarginNotes> createState() => _MarginNotesState();
}

class _MarginNotesState extends State<MarginNotes> {
  late bool _open = !widget.foldable || (widget.startOpen ?? widget.notes.length <= MarginNotes.openUpTo);

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final s = S.of(context);
    final faint = paper.bg.withValues(alpha: 0.62);
    final header = Semantics(
      button: true,
      expanded: _open,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.foldable ? () => setState(() => _open = !_open) : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          // In the interface's own direction: it is the app's chrome, unlike
          // the notes under it.
          child: Row(
            children: [
              Expanded(
                child: Text(
                  s.marginNotes(widget.notes.length),
                  style: TextStyle(color: faint, fontSize: 12, fontWeight: FontWeight.w600, letterSpacing: 0.2),
                ),
              ),
              if (widget.foldable) Icon(_open ? Icons.expand_less : Icons.expand_more, size: 18, color: faint),
            ],
          ),
        ),
      ),
    );

    final list = Directionality(
      // The apparatus is Hebrew and so are its citations; inheriting the
      // translation's left-to-right put every closing bracket on the wrong end.
      textDirection: TextDirection.rtl,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final note in widget.notes)
            Padding(
              padding: const EdgeInsets.only(top: 3, bottom: 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Which apparatus, at a fixed width so a run of notes lines
                  // up into a column the eye can skim down.
                  SizedBox(
                    width: 68,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 2.5),
                      child: Text(
                        apparatusName(note.kind),
                        style: TextStyle(color: faint, fontSize: 11.5, height: 1.25, fontWeight: FontWeight.w600, fontFamilyFallback: serifFallback),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text.rich(
                      TextSpan(children: [
                        // The printed sign stays with its note, quieter than
                        // it: on the page it is a pointer, not the text.
                        if (note.label.isNotEmpty) TextSpan(text: note.text.isEmpty ? note.label : '${note.label} ', style: TextStyle(color: faint)),
                        TextSpan(text: note.text),
                      ]),
                      style: TextStyle(color: paper.bg, fontSize: 15, height: 1.4, fontFamily: hebrewSerif, fontFamilyFallback: serifFallback),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );

    final ceiling = (MediaQuery.sizeOf(context).height * 0.3).clamp(120.0, 260.0);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.divided) ...[const SizedBox(height: 6), Container(height: 1, color: paper.bg.withValues(alpha: 0.18))],
        header,
        if (_open)
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: ceiling),
            child: SingleChildScrollView(child: list),
          ),
      ],
    );
  }
}
