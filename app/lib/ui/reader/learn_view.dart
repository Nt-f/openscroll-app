import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/learn_segments.dart';
import '../../eink/eink_theme.dart';
import '../../eink/progress.dart';
import '../../l10n/learn_strings.dart';
import '../../l10n/strings.dart';
import '../../core/learn_text.dart';
import '../../render/model.dart';
import '../../render/tzuras_hadaf.dart';
import '../../state/learn.dart';
import '../theme.dart';
import 'block_view.dart';
import 'marks.dart';
import 'selection_tooltip.dart';

/// Learn mode's drawing: the Hebrew page with a gloss under every word the
/// reader has not learned yet.
///
/// The glosses are a pass over the rendered page, not part of the render.
/// The render runs on a background isolate and is redone on every change of
/// view; the analysis is a network round trip, memoised separately
/// (LearnAnalyses) and kept on the device. So the paragraph is drawn from
/// the render's own runs, and the words are matched to the analysis as it
/// arrives — the publisher's text is what is drawn, always.

/// A Hebrew paragraph in Learn mode: each word over its gloss.
///
/// It tells the analyses where it is, so the phrases nearest the middle of
/// the screen are glossed first; and while its own are still with the model
/// it says so (a thin bar over it, a pale mark where each gloss will be),
/// rather than looking like a page of words already learned.
class LearnParagraph extends StatefulWidget {
  const LearnParagraph({
    super.key,
    required this.block,
    required this.doc,
    required this.file,
    required this.style,
    required this.root,
    required this.actions,
    this.selectedPhrase,
    this.marks,
  });

  final Block block;
  final SectionDoc doc;
  final String file;
  final ReadingStyle style;
  final TextStyle root;
  final BlockActions actions;
  final String? selectedPhrase;
  final SectionMarks? marks;

  @override
  State<LearnParagraph> createState() => _LearnParagraphState();
}

class _LearnParagraphState extends State<LearnParagraph> {
  LearnAnalyses? _analyses;
  String? _placedKey;
  Set<String> _placed = const {};

  Block get block => widget.block;
  String get file => widget.file;
  ReadingStyle get style => widget.style;
  TextStyle get root => widget.root;
  BlockActions get actions => widget.actions;
  String? get selectedPhrase => widget.selectedPhrase;
  SectionMarks? get marks => widget.marks;

  /// How far this paragraph is from the middle of the screen: 0 across it.
  double _distance() {
    final box = mounted ? context.findRenderObject() : null;
    if (box is! RenderBox || !box.attached || !box.hasSize) return double.infinity;
    final top = box.localToGlobal(Offset.zero).dy;
    final centre = MediaQuery.sizeOf(context).height / 2;
    final bottom = top + box.size.height;
    if (top <= centre && bottom >= centre) return 0;
    return top > centre ? top - centre : centre - bottom;
  }

  void _place(LearnAnalyses analyses, Set<String> ids) {
    if (identical(analyses, _analyses) && _placedKey == file && _placed.length == ids.length && _placed.containsAll(ids)) return;
    _unplace();
    _analyses = analyses;
    _placedKey = file;
    _placed = ids;
    analyses.place(file, ids, this, _distance);
  }

  void _unplace() {
    if (_placedKey != null) _analyses?.unplace(_placedKey!, _placed, this);
    _placedKey = null;
    _placed = const {};
  }

  @override
  void dispose() {
    _unplace();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final analyses = context.watch<LearnAnalyses>();
    final store = context.watch<LearnStore>();
    final segments = sectionSegments(widget.doc);
    // Placed before asking, so a first request already knows where the
    // reader is.
    _place(analyses, {for (final r in block.runs) ?r.phraseId});
    final analysis = analyses.of(file, segments);
    final paper = style.paper;
    final em = style.size;
    final glossStyle = style.base.copyWith(fontSize: em * 0.62, height: 1.2, color: paper.muted);
    final glossHeight = em * 0.62 * 1.25;

    // Consecutive runs of one phrase, markers and pictures left out: a
    // marker's digits would be read as a word and glossed. The notes are not
    // lost — the notes panel still lists them.
    final groups = <(String?, String)>[];
    for (final r in block.runs) {
      if (r.style & RunStyle.marker != 0 || r.isWidget) continue;
      if (groups.isNotEmpty && groups.last.$1 == r.phraseId) {
        groups[groups.length - 1] = (r.phraseId, groups.last.$2 + r.text);
      } else {
        groups.add((r.phraseId, r.text));
      }
    }

    // Every token, with its phrase, so a highlight can tell whether the
    // words either side of it carry on the same phrase.
    final tokens = <(String?, String)>[for (final (phraseId, text) in groups) for (final t in tokenize(text)) (phraseId, t)];
    Color? band(String? phraseId) {
      if (phraseId == null) return null;
      if (phraseId == selectedPhrase) return paper.highlight.withValues(alpha: 0.38);
      return marks?.phraseColor[phraseId]?.withValues(alpha: highlightAlpha(paper.bg));
    }

    final cells = <Widget>[];
    var waiting = false;
    final drawn = <(String, LearnWord, List<LearnWord>, int, String)>[];
    var at = 0;
    for (final (phraseId, text) in groups) {
      final phraseTokens = tokenize(text);
      final words = phraseId == null ? null : analysis?.words[phraseId];
      final places = words == null ? null : alignTokens(phraseTokens, words);
      final pending = phraseId != null && words == null && analyses.waitingFor(file, segments, phraseId);
      waiting |= pending;
      for (var t = 0; t < phraseTokens.length; t++, at++) {
        final index = places?[t] ?? -1;
        final word = index >= 0 ? words![index] : null;
        final occurrence = '$file:$phraseId:$index';
        if (word != null && word.isWord) drawn.add((occurrence, word, words!, index, file));
        final colour = band(phraseId);
        final joinsBefore = colour != null && at > 0 && tokens[at - 1].$1 == phraseId;
        final joinsAfter = colour != null && at + 1 < tokens.length && tokens[at + 1].$1 == phraseId;
        cells.add(_cell(context, store, phraseTokens[t], word, occurrence, phraseId, words, index, glossStyle, glossHeight, colour, joinsBefore, joinsAfter, pending));
      }
    }

    if (drawn.isNotEmpty) {
      // After the frame: booking an exposure changes what is known, and a
      // build must never write what it reads.
      WidgetsBinding.instance.addPostFrameCallback((_) => store.noteDrawn(drawn));
    }

    // No spacing between the cells: the gap between words is each cell's own
    // padding, so a highlight drawn behind the words of a phrase runs on
    // through the spaces between them as one band, as it does in running text.
    final text = Wrap(
      textDirection: TextDirection.rtl,
      spacing: 0,
      runSpacing: em * 0.2,
      crossAxisAlignment: WrapCrossAlignment.start,
      children: cells,
    );
    // The bar takes no room of its own (it rides in the space over the
    // first line), so nothing moves when the glosses land.
    return Stack(
      clipBehavior: Clip.none,
      children: [
        text,
        if (waiting)
          Positioned(
            top: -4,
            left: 0,
            right: 0,
            child: Semantics(
              label: context.lt.glossing,
              child: BusyBar(minHeight: 2, color: faded(paper.accent, 0.7), backgroundColor: Colors.transparent),
            ),
          ),
      ],
    );
  }

  Widget _cell(
    BuildContext context,
    LearnStore store,
    String token,
    LearnWord? word,
    String occurrence,
    String? phraseId,
    List<LearnWord>? words,
    int index,
    TextStyle glossStyle,
    double glossHeight,
    Color? highlight,
    bool joinsBefore,
    bool joinsAfter,
    bool pending,
  ) {
    final paper = style.paper;
    final hidden = word != null && word.gloss.isNotEmpty && store.hiddenAt(occurrence, word);
    final reveal = store.revealed[occurrence];
    final String under;
    TextStyle underStyle = glossStyle;
    if (word == null || word.gloss.isEmpty) {
      under = '';
    } else if (!hidden) {
      under = word.gloss;
    } else if (reveal == Reveal.hint) {
      under = word.hint;
      underStyle = glossStyle.copyWith(color: paper.accent, fontStyle: FontStyle.italic);
    } else if (reveal == Reveal.gloss) {
      under = word.gloss;
      underStyle = glossStyle.copyWith(color: paper.accent);
    } else {
      under = '';
    }

    // Half the gap between words on either side. Within a highlighted
    // phrase the band is squared off where it meets its neighbour (in this
    // right-to-left run, the word before is to the right) and rounded only
    // where the phrase begins and ends.
    const round = Radius.circular(4);
    final cell = Container(
      padding: EdgeInsets.symmetric(horizontal: style.size * 0.15 + 1.5),
      decoration: highlight == null
          ? null
          : BoxDecoration(
              color: highlight,
              borderRadius: BorderRadius.only(
                topRight: joinsBefore ? Radius.zero : round,
                bottomRight: joinsBefore ? Radius.zero : round,
                topLeft: joinsAfter ? Radius.zero : round,
                bottomLeft: joinsAfter ? Radius.zero : round,
              ),
            ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(token, textDirection: TextDirection.rtl, style: root),
          // The gloss line is there from the first frame, empty or not, so a
          // page does not move when its analysis lands or a word is learned.
          SizedBox(
            height: glossHeight,
            child: pending && wordForm(token).isNotEmpty
                // Where the gloss will be: a pale stroke, still, the width of
                // a short gloss. Not one moving shimmer per word: a page has
                // hundreds, and on e-ink each would be a refresh.
                ? Center(
                    child: Container(
                      width: style.size * 1.6,
                      height: glossHeight * 0.32,
                      decoration: BoxDecoration(color: paper.muted.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(glossHeight)),
                    ),
                  )
                : ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: style.size * 6),
                    child: Text(under, maxLines: 1, overflow: TextOverflow.ellipsis, textDirection: TextDirection.ltr, textAlign: TextAlign.center, style: underStyle),
                  ),
          ),
        ],
      ),
    );
    if (phraseId == null) return cell;
    final anchored = phraseId == selectedPhrase ? _SelectionPart(child: cell) : cell;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      // A hidden word opens one step per tap (hint, meaning, covered again);
      // any other word opens its phrase's translation, as in every view.
      onTapUp: (d) {
        if (hidden) {
          store.reveal(occurrence, word, example: words == null ? null : LearnExample.of(words, index, file));
        } else {
          actions.onPhrase(phraseId, d.globalPosition);
        }
      },
      onLongPressStart: (d) => actions.onPhrase(phraseId, d.globalPosition),
      child: MouseRegion(cursor: SystemMouseCursors.click, child: anchored),
    );
  }
}

/// A word of the selected phrase, telling the reader where it is on screen
/// so the selection's actions can be set beside the phrase.
class _SelectionPart extends StatefulWidget {
  const _SelectionPart({required this.child});
  final Widget child;

  @override
  State<_SelectionPart> createState() => _SelectionPartState();
}

class _SelectionPartState extends State<_SelectionPart> {
  SelectionAnchors? _anchors;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final anchors = SelectionAnchorScope.maybeOf(context);
    if (anchors != _anchors) {
      _anchors?.unregister(this);
      _anchors = anchors?..register(this, _rect);
    }
  }

  /// Out of the tree (on its way to dispose, as a page is rebuilt): asked
  /// where it is by the others' notifications, it answers nothing.
  bool _active = true;

  Rect? _rect() {
    if (!mounted || !_active) return null;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  @override
  void deactivate() {
    _active = false;
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    _active = true;
  }

  @override
  void dispose() {
    _anchors?.unregister(this);
    super.dispose();
  }

  void _laidOut(_) {
    if (mounted) _anchors?.moved();
  }

  // Once laid out (and again whenever its constraints change, as when the
  // text is resized), the word tells the reader it has moved, so the
  // selection's actions find it without waiting for a scroll — the same
  // tick _Highlighted gives for running text.
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      WidgetsBinding.instance.addPostFrameCallback(_laidOut);
      return widget.child;
    },
  );
}

/// The glosses over a Vilna page: tiny English in the leading above each
/// printed word the reader has not learned, faded in with zoom so the page is
/// left alone until the words are big enough to read their glosses.
class DafGlosses extends StatelessWidget {
  const DafGlosses({super.key, required this.file, required this.layout, required this.pairs, required this.sx, required this.sy, required this.scale});

  final String file;
  final DafLayout layout;
  final Map<String, PhrasePair> pairs;
  final double sx, sy, scale;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<LearnStore>();
    final analyses = context.watch<LearnAnalyses>();
    final segments = dafSegments(layout, pairs);
    final analysis = analyses.of('daf:$file', segments);
    // On its way: say so at the top of the page, over the glosses so far.
    final progress = analyses.progress('daf:$file', segments);
    final banner = progress == null
        ? null
        : Positioned(
            top: 8,
            left: 0,
            right: 0,
            child: Center(child: _GlossingPill(done: progress.$1, total: progress.$2)),
          );
    if (analysis == null) return banner == null ? const SizedBox.shrink() : Stack(children: [banner]);

    final glosses = <(PageRect, String)>[];
    // Words read bare (learned: their gloss is not drawn) and words read
    // with a gloss, booked apart: see below.
    final bare = <(String, LearnWord, List<LearnWord>, int, String)>[];
    final glossed = <(String, LearnWord, List<LearnWord>, int, String)>[];
    var lineHeight = 0.0;
    for (final p in layout.phrases) {
      final words = analysis.words[p.id];
      if (words == null) continue;
      for (var i = 0; i < p.words.length && i < words.length; i++) {
        final word = words[i];
        final box = layout.words[p.words[i]]?.rects.firstOrNull;
        if (box == null || !word.isWord) continue;
        final occurrence = 'daf:$file:${p.id}:$i';
        if (word.gloss.isEmpty || store.hiddenAt(occurrence, word)) {
          bare.add((occurrence, word, words, i, file));
          continue;
        }
        glossed.add((occurrence, word, words, i, file));
        glosses.add((box, word.gloss));
        lineHeight += box.bottom - box.top;
      }
    }

    // How big the glosses are on screen: the leading above a line (its top
    // third, measured on the printed pages) at this zoom. Under ~5 px they
    // are noise over the letters; by ~9 px they read.
    final onScreen = glosses.isEmpty ? 0.0 : lineHeight / glosses.length * 0.36 * sy * scale * 0.9;
    final fade = ((onScreen - 5) / 4).clamp(0.0, 1.0);
    // A word read bare is read bare at any zoom. A glossed word is booked only
    // when its gloss could be seen: one whose gloss was too small to read was
    // not read with its help, and must not count towards losing it.
    final drawn = [...bare, if (fade > 0) ...glossed];
    if (drawn.isNotEmpty) WidgetsBinding.instance.addPostFrameCallback((_) => store.noteDrawn(drawn));
    if (fade == 0) return banner == null ? const SizedBox.shrink() : Stack(children: [banner]);
    final painted = IgnorePointer(
      child: Opacity(
        opacity: fade,
        child: RepaintBoundary(
          child: CustomPaint(painter: _DafGlossPainter(glosses, sx, sy)),
        ),
      ),
    );
    return banner == null ? painted : Stack(children: [Positioned.fill(child: painted), banner]);
  }
}

/// "Glossing… n of m" over the printed page, while its analysis comes in.
class _GlossingPill extends StatelessWidget {
  const _GlossingPill({required this.done, required this.total});
  final int done, total;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    return IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(color: faded(paper.panel, 0.94), borderRadius: BorderRadius.circular(14), border: Border.all(color: paper.border)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox.square(dimension: 12, child: Busy(strokeWidth: 1.6)),
              const SizedBox(width: 8),
              Text(context.lt.glossingProgress(done, total), style: TextStyle(fontSize: 12, color: paper.muted)),
            ],
          ),
        ),
      ),
    );
  }
}

class _DafGlossPainter extends CustomPainter {
  _DafGlossPainter(this.glosses, this.sx, this.sy);
  final List<(PageRect, String)> glosses;
  final double sx, sy;

  /// The page is always printed black on white (it is a PDF), whatever the
  /// app's theme, so the glosses take a fixed ink that reads on it: the red
  /// of a printer's marginal note, on a faint white backing.
  static const ink = Color(0xFF8A1C1C);

  @override
  void paint(Canvas canvas, Size size) {
    final pill = Paint()..color = const Color(0xFFFFFFFF).withValues(alpha: 0.72);
    for (final (r, gloss) in glosses) {
      final band = (r.bottom - r.top) * sy * 0.36;
      final width = (r.right - r.left) * sx;
      final painter = TextPainter(
        text: TextSpan(
          text: gloss,
          style: TextStyle(fontFamily: serif, fontFamilyFallback: serifFallback, fontSize: band * 0.82, height: 1, color: ink),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
        // Little wider than its word: the words of a line sit close, and a
        // gloss that ran into its neighbour's would read as one gloss.
      )..layout(maxWidth: width * 1.1 + band);
      final x = r.left * sx + (width - painter.width) / 2;
      final y = r.top * sy + (band - painter.height) / 2;
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x - 1, y, painter.width + 2, painter.height), const Radius.circular(1.5)), pill);
      painter.paint(canvas, Offset(x, y));
      painter.dispose();
    }
  }

  @override
  bool shouldRepaint(_DafGlossPainter old) => old.glosses != glosses || old.sx != sx || old.sy != sy;
}

/// Under a section's heading in Learn mode: why there are no glosses, when
/// the server cannot give any — on screen, "no glosses" and "every word
/// already learned" would otherwise look exactly alike.
///
/// While the section's glosses are on their way, it says how far they have
/// got instead.
class LearnNotice extends StatelessWidget {
  const LearnNotice({super.key, this.file, this.doc});

  /// The section under the heading, when it is loaded.
  final String? file;
  final SectionDoc? doc;

  @override
  Widget build(BuildContext context) {
    final analyses = context.watch<LearnAnalyses>();
    final paper = Paper.of(context);
    final segments = doc == null ? null : sectionSegments(doc!);
    if (file != null && segments != null) {
      if (analyses.progress(file!, segments) case (final done, final total)) {
        return Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(context.lt.glossingProgress(done, total), style: TextStyle(color: paper.muted, fontSize: 13)),
              const SizedBox(height: 6),
              BusyBar(value: done == 0 ? null : done / total, minHeight: 3, borderRadius: BorderRadius.circular(2)),
            ],
          ),
        );
      }
    }
    final why = analyses.unavailable.isNotEmpty ? analyses.unavailable : analyses.failed;
    if (why.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 10),
      child: Row(
        children: [
          Icon(Icons.cloud_off_outlined, size: 16, color: paper.muted),
          const SizedBox(width: 8),
          Expanded(child: Text(context.lt.unavailable(why), style: TextStyle(color: paper.muted, fontSize: 13))),
          TextButton(onPressed: analyses.retry, child: Text(context.t.retry)),
        ],
      ),
    );
  }
}
