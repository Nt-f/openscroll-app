import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/bnh.dart';
import '../../eink/eink_theme.dart';
import '../../eink/progress.dart';
import '../../render/model.dart';
import '../../state/session.dart';
import '../../state/settings.dart';
import '../theme.dart';
import '../../core/learn_segments.dart' show learnable;
import 'learn_view.dart';
import 'marks.dart';
import 'read_along_marks.dart';
import 'selection_tooltip.dart';
import 'statements.dart';

/// Callbacks a block raises; the reader decides what each one does.
class BlockActions {
  const BlockActions({required this.onPhrase, required this.onReference, required this.onNote, this.onRecord});

  /// [at] is where the tap landed, in global coordinates, when known.
  final void Function(String phraseId, Offset? at) onPhrase;
  final void Function(int refIndex) onReference;
  final void Function(String noteId) onNote;

  /// A bookmark or note badge tapped.
  final void Function(BnhRecord record, Offset? at)? onRecord;
}

/// Typography for one reading surface, derived from settings and theme.
class ReadingStyle {
  ReadingStyle(this.settings, this.paper, {required this.hebrewView, this.scale = 1, this.printed = false});

  final Settings settings;
  final Paper paper;
  final bool hebrewView;
  final double scale;

  /// Set for paper (ui/print): closer lines than a lit screen wants, and a
  /// citation in plain ink, as there is nothing to tap.
  final bool printed;

  double get size => 18.5 * settings.fontScale * scale;
  bool get modern => settings.look == ReadingLook.modern;
  double get height => printed ? 1.46 : settings.lineHeight + (modern ? 0.1 : 0);

  /// Headings: the serif as printed, or the platform sans for Modern.
  TextStyle heading(double factor, {FontWeight weight = FontWeight.w700, bool italic = false}) => modern
      ? TextStyle(fontSize: size * factor * 0.92, fontWeight: weight == FontWeight.w700 ? FontWeight.w600 : weight, height: 1.3, color: paper.fg, fontFamilyFallback: const [hebrewSerif], letterSpacing: -0.2)
      : base.copyWith(fontSize: size * factor, fontWeight: weight, fontStyle: italic ? FontStyle.italic : FontStyle.normal, height: 1.3);

  TextAlign get bodyAlign => !modern && settings.justify ? TextAlign.justify : TextAlign.start;

  /// Print sets the text in the book's serif; Modern in the interface's
  /// sans, a little smaller as its letters are larger for their size.
  TextStyle get base => TextStyle(
        fontFamily: modern ? sans : serif,
        fontFamilyFallback: modern ? sansFallback : serifFallback,
        fontSize: modern ? size * 0.94 : size,
        height: height,
        color: paper.fg,
      );

  TextStyle get hebrew => base.copyWith(fontFamily: hebrewSerif, fontFamilyFallback: const [serif], fontSize: size * 1.14);

  TextStyle forRun(Run run, {TextStyle? root}) {
    var style = run.style & RunStyle.original != 0 ? hebrew : (root ?? base);
    final s = run.style;
    if (s & RunStyle.bold != 0) {
      style = style.copyWith(fontWeight: FontWeight.w700);
    }
    if (s & RunStyle.italic != 0) style = style.copyWith(fontStyle: FontStyle.italic);
    if (s & RunStyle.smallCaps != 0) {
      style = style.copyWith(fontFeatures: const [FontFeature.enable('c2sc'), FontFeature.enable('smcp')], letterSpacing: 0.4);
    }
    if (s & RunStyle.muted != 0) style = style.copyWith(color: paper.muted);
    if (s & RunStyle.smaller != 0) style = style.copyWith(fontSize: (style.fontSize ?? size) * 0.72);
    if (s & RunStyle.larger != 0) style = style.copyWith(fontSize: (style.fontSize ?? size) * 1.25);
    if (s & RunStyle.lead != 0) style = style.copyWith(color: paper.accent, fontWeight: FontWeight.w700, fontFamily: base.fontFamily);
    if (s & RunStyle.link != 0 && !printed) {
      style = style.copyWith(
        color: run.refIndex == null ? Color.lerp(paper.accent, paper.muted, 0.35) : paper.accent,
        decoration: run.refIndex == null ? null : TextDecoration.underline,
        decorationColor: paper.accent.withValues(alpha: 0.35),
      );
    }
    if (s & RunStyle.marker != 0) {
      style = style.copyWith(color: paper.accent, fontWeight: FontWeight.w600, fontFamily: base.fontFamily, fontSize: (style.fontSize ?? size) * 0.95, height: 1);
    }
    return style;
  }
}

/// One block of a section: a heading, a paragraph, a prayer, a pair of
/// columns. Stateful only to own the tap recognizers its spans need.
class BlockView extends StatefulWidget {
  const BlockView({
    super.key,
    required this.block,
    required this.doc,
    required this.style,
    required this.actions,
    this.selectedPhrase,
    this.marks,
    this.bare = false,
    this.learnFile,
  });

  final Block block;
  final SectionDoc doc;
  final ReadingStyle style;
  final BlockActions actions;
  final String? selectedPhrase;

  /// The reader's own highlights, notes and bookmarks on this section.
  final SectionMarks? marks;

  /// Drawn inside another block (a side of a parallel pair), whose own
  /// statement band already covers it.
  final bool bare;

  /// In Learn mode, the file this block is from (what its words' occurrences
  /// are counted under); null in every other view.
  final String? learnFile;

  @override
  State<BlockView> createState() => _BlockViewState();
}

class _BlockViewState extends State<BlockView> {
  final Map<String, TapGestureRecognizer> _recognizers = {};

  // Read-along: repaint when the lit word comes to, or leaves, this block.
  ReadAlongMark? _shownMark;
  final _paragraphs = <Block, GlobalKey>{};

  @override
  void initState() {
    super.initState();
    readAlongMark.addListener(_onReadAlong);
    readAlongActive.addListener(_onReadAlong);
  }

  void _onReadAlong() {
    final m = readAlongMark.value;
    final mine = m != null && m.concerns(widget.block) ? m : null;
    if (mine != _shownMark || readAlongActive.value != _readAlongWasActive) {
      setState(() {});
    }
  }

  bool _readAlongWasActive = false;

  Offset? _tapAt;

  TapGestureRecognizer _tap(String key, VoidCallback onTap) {
    final r = _recognizers.putIfAbsent(key, TapGestureRecognizer.new);
    r.onTapUp = (details) => _tapAt = details.globalPosition;
    r.onTap = onTap;
    return r;
  }

  @override
  void dispose() {
    readAlongMark.removeListener(_onReadAlong);
    readAlongActive.removeListener(_onReadAlong);
    for (final r in _recognizers.values) {
      r.dispose();
    }
    super.dispose();
  }

  GestureRecognizer? _recognizerFor(Run run) {
    // While reading along, a tap on a word moves the reading there instead.
    if (readAlongActive.value) return null;
    final a = widget.actions;
    if (run.refIndex != null) return _tap('r${run.refIndex}', () => a.onReference(run.refIndex!));
    if (run.noteId != null) return _tap('n${run.noteId}', () => a.onNote(run.noteId!));
    if (run.phraseId != null) return _tap('p${run.phraseId}', () => a.onPhrase(run.phraseId!, _tapAt));
    return null;
  }

  InlineSpan _span(Run run, TextStyle? root) {
    if (run.cell != null) return WidgetSpan(alignment: PlaceholderAlignment.top, child: _cell(run));
    if (run.image != null) {
      return WidgetSpan(alignment: PlaceholderAlignment.middle, child: SectionImage(filename: run.image!));
    }
    return TextSpan(
      text: run.text,
      style: widget.style.forRun(run, root: root),
      recognizer: _recognizerFor(run),
      mouseCursor: run.refIndex != null || run.noteId != null || run.phraseId != null ? SystemMouseCursors.click : null,
    );
  }

  Widget _cell(Run run) {
    final cell = run.cell!;
    final paper = widget.style.paper;
    final selected = run.phraseId == widget.selectedPhrase;
    final marked = run.phraseId == null ? null : widget.marks?.phraseColor[run.phraseId];
    return GestureDetector(
      onTapUp: run.phraseId == null ? null : (d) => widget.actions.onPhrase(run.phraseId!, d.globalPosition),
      child: Container(
        margin: const EdgeInsets.only(bottom: 12, left: 3, right: 3),
        padding: const EdgeInsets.symmetric(horizontal: 3),
        decoration: BoxDecoration(
          color: selected ? paper.highlight.withValues(alpha: 0.38) : marked?.withValues(alpha: highlightAlpha(paper.bg)),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(cell.hebrew, textDirection: TextDirection.rtl, style: widget.style.hebrew.copyWith(fontSize: widget.style.size * 1.5, height: 1.4)),
            Row(
              mainAxisSize: MainAxisSize.min,
              textDirection: TextDirection.rtl,
              children: [
                if (cell.arrow.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: Text(cell.arrow, textDirection: TextDirection.ltr, style: TextStyle(color: paper.muted, fontSize: widget.style.size * 0.75)),
                  ),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 140),
                  child: Text(
                    cell.gloss,
                    textAlign: TextAlign.center,
                    textDirection: TextDirection.ltr,
                    style: widget.style.base.copyWith(fontSize: widget.style.size * 0.72, height: 1.25, color: paper.muted),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  TextDirection _direction(Block block) {
    switch (block.dir) {
      case Dir.ltr:
        return TextDirection.ltr;
      case Dir.rtl:
        return TextDirection.rtl;
      case Dir.auto:
        for (final r in block.runs) {
          for (final c in r.text.runes) {
            if (c >= 0x0590 && c <= 0x05FF) return TextDirection.rtl;
            if ((c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A)) return TextDirection.ltr;
          }
        }
        return widget.style.hebrewView ? TextDirection.rtl : TextDirection.ltr;
    }
  }

  /// A record's badge, set in the line after the words it is on.
  ///
  /// A glyph of the icon font rather than a widget: the highlight painters
  /// lay the paragraph out again from its spans, and a placeholder there has
  /// no size, which would shift every box after it.
  InlineSpan _badge(BnhRecord record, TextStyle root) {
    final icon = recordIcon(record.kind);
    final paper = widget.style.paper;
    final size = (root.fontSize ?? widget.style.size) * 0.78;
    return TextSpan(
      text: '\u2009${String.fromCharCode(icon.codePoint)}',
      style: TextStyle(fontFamily: icon.fontFamily, package: icon.fontPackage, fontSize: size, color: paper.accent, height: root.height),
      recognizer: _tap('m${record.id}', () => widget.actions.onRecord?.call(record, _tapAt)),
      mouseCursor: SystemMouseCursors.click,
    );
  }

  Widget _rich(Block block, {TextStyle? root, TextAlign? align, int? maxLines}) {
    final dir = _direction(block);
    final s = widget.style;
    final hebrewParagraph = dir == TextDirection.rtl && s.hebrewView;
    final rootStyle = root ?? (hebrewParagraph ? s.hebrew : s.base);
    final marks = widget.marks;
    final selected = widget.selectedPhrase;

    // The spans, and as they are laid down the character ranges of the
    // selected phrase and of each highlight. A widget run counts as the one
    // placeholder character it is; a badge as the characters of its glyph.
    final children = <InlineSpan>[];
    final ranges = <TextRange>[];
    final colored = <(TextRange, Color)>[];
    void extend(List<TextRange> list, int start, int end) {
      if (list.isNotEmpty && list.last.end == start) {
        list[list.length - 1] = TextRange(start: list.last.start, end: end);
      } else {
        list.add(TextRange(start: start, end: end));
      }
    }

    var offset = 0;
    final runs = block.runs;
    // Each run's start in the block's own text and in the span (which also
    // holds badges): read-along's marks and taps are in the former.
    final runStarts = <(int, int)>[];
    var blockOffset = 0;
    for (var i = 0; i < runs.length; i++) {
      final r = runs[i];
      children.add(_span(r, rootStyle));
      final length = r.isWidget ? 1 : r.text.length;
      runStarts.add((blockOffset, offset));
      blockOffset += length;
      if (!r.isWidget && r.phraseId != null) {
        if (r.phraseId == selected) extend(ranges, offset, offset + length);
        final c = marks?.phraseColor[r.phraseId];
        if (c != null) {
          if (colored.isNotEmpty && colored.last.$1.end == offset && colored.last.$2 == c) {
            colored[colored.length - 1] = (TextRange(start: colored.last.$1.start, end: offset + length), c);
          } else {
            colored.add((TextRange(start: offset, end: offset + length), c));
          }
        }
      }
      offset += length;
      // After the phrase's last run in this paragraph.
      final badges = r.phraseId == null ? null : marks?.phraseBadges[r.phraseId];
      if (badges != null && (i == runs.length - 1 || runs[i + 1].phraseId != r.phraseId)) {
        for (final record in badges) {
          final badge = _badge(record, rootStyle);
          children.add(badge);
          offset += (badge as TextSpan).text!.length;
        }
      }
    }
    if (marks != null) {
      for (final record in marks.blockBadges(block)) {
        final badge = _badge(record, rootStyle);
        children.add(badge);
        offset += (badge as TextSpan).text!.length;
      }
      final whole = marks.blockColor(block);
      if (whole != null) {
        colored
          ..clear()
          ..add((TextRange(start: 0, end: offset), whole));
      }
    }

    int toSpan(int b) {
      for (var i = runStarts.length - 1; i >= 0; i--) {
        if (runStarts[i].$1 <= b) return runStarts[i].$2 + (b - runStarts[i].$1);
      }
      return b;
    }

    int toBlock(int sp) {
      for (var i = runStarts.length - 1; i >= 0; i--) {
        if (runStarts[i].$2 <= sp) return runStarts[i].$1 + (sp - runStarts[i].$2);
      }
      return sp;
    }

    final lit = readAlongMark.value;
    if (lit != null && identical(lit.block, block)) {
      colored.add((TextRange(start: toSpan(lit.start), end: toSpan(lit.end)), s.paper.accent));
    }
    if (lit != null && lit.concerns(widget.block)) _shownMark = lit;
    if (lit == null || !lit.concerns(widget.block)) _shownMark = null;
    _readAlongWasActive = readAlongActive.value;

    final span = TextSpan(style: rootStyle, children: children);
    final textAlign = align ?? s.bodyAlign;
    final key = readAlongActive.value ? _paragraphs.putIfAbsent(block, GlobalKey.new) : null;
    Widget out = Text.rich(span, key: key, textDirection: dir, textAlign: textAlign, maxLines: maxLines);
    if (key != null) {
      out = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) {
          final box = key.currentContext?.findRenderObject();
          if (box is! RenderBox) return;
          RenderParagraph? para;
          void find(RenderObject o) {
            if (para != null) return;
            if (o is RenderParagraph) {
              para = o;
            } else {
              o.visitChildren(find);
            }
          }

          find(box);
          final p = para;
          if (p == null) return;
          final pos = p.getPositionForOffset(p.globalToLocal(d.globalPosition));
          readAlongTap?.call(block, toBlock(pos.offset));
        },
        child: out,
      );
    }
    if (ranges.isNotEmpty) {
      out = _Highlighted(span: span, ranges: ranges, direction: dir, align: textAlign, color: s.paper.highlight, child: out);
    }
    if (colored.isNotEmpty) {
      out = _Marked(span: span, marks: colored, direction: dir, align: textAlign, alpha: highlightAlpha(s.paper.bg), child: out);
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final block = widget.block;
    final type = block.statementType;
    final s = widget.style;
    if (type == null || widget.bare || !s.settings.statementBreakdown) return _body(context);
    final colour = Color(s.settings.statementColor(type));
    // Drawn again inside the band, with the inks it needs there: the same
    // block, its band paper standing in for the page.
    return StatementBand(
      type: type,
      head: block.statementHead,
      rtl: s.hebrewView,
      paper: s.paper,
      em: s.size,
      colour: colour,
      child: BlockView(
        block: block,
        doc: widget.doc,
        style: ReadingStyle(s.settings, StatementInk.of(colour, s.paper).paperFor(s.paper), hebrewView: s.hebrewView, scale: s.scale),
        actions: widget.actions,
        selectedPhrase: widget.selectedPhrase,
        marks: widget.marks,
        bare: true,
        learnFile: widget.learnFile,
      ),
    );
  }

  /// A Hebrew paragraph drawn word over gloss (ui/reader/learn_view.dart).
  Widget _learn(Block block, TextStyle root) => LearnParagraph(
        block: block,
        doc: widget.doc,
        file: widget.learnFile!,
        style: widget.style,
        root: root,
        actions: widget.actions,
        selectedPhrase: widget.selectedPhrase,
        marks: widget.marks,
      );

  Widget _body(BuildContext context) {
    final block = widget.block;
    final s = widget.style;
    final paper = s.paper;
    final em = s.size;
    final talmud = widget.doc.isTalmud;
    if (widget.learnFile != null && learnable(block)) {
      return Padding(
        padding: EdgeInsets.only(bottom: em * 0.9),
        child: _learn(block, block.kind == BlockKind.prayer ? s.hebrew.copyWith(fontSize: em * 1.3, height: 1.5) : s.hebrew.copyWith(height: 1.35)),
      );
    }

    switch (block.kind) {
      case BlockKind.paragraph:
        return Padding(padding: EdgeInsets.only(bottom: em * 0.9), child: _rich(block));
      case BlockKind.introduction || BlockKind.sectionIntro:
        // The editor's bridge into the text ("The Gemara asks:"): set apart
        // by its type, close above the words it leads into, and a further
        // paragraph of it close under the one before. No rule or box: a bar
        // down every one read as a quotation, and the gaps around each made
        // a run of them look loose.
        final top = block.joined ? em * 0.3 : em * (talmud ? 0.9 : 0.5);
        final root = s.modern
            ? s.base.copyWith(fontFamily: sans, fontFamilyFallback: sansFallback, fontSize: em * 0.8, fontWeight: FontWeight.w500, color: Color.lerp(paper.fg, paper.muted, 0.8), height: 1.4)
            : s.base.copyWith(fontStyle: FontStyle.italic, color: paper.muted, fontSize: em * 0.92, height: 1.4);
        return Padding(
          padding: EdgeInsets.only(top: top, bottom: em * 0.35),
          child: _rich(block, root: root, align: TextAlign.start),
        );
      case BlockKind.chapterTitle:
        return Padding(
          padding: EdgeInsets.only(top: em * 1.6, bottom: em * 0.6),
          child: _rich(block, root: s.heading(1.55), align: TextAlign.center),
        );
      case BlockKind.sectionTitle when block.segment != null:
        return _SegmentTitle(segment: block.segment!, text: block.plainText, style: s);
      case BlockKind.sectionTitle:
        return Padding(
          padding: EdgeInsets.only(top: em * 1.4, bottom: em * 0.5),
          child: _rich(block, root: s.heading(1.45), align: TextAlign.start),
        );
      case BlockKind.subtitle || BlockKind.subtitleEn:
        final en = block.kind == BlockKind.subtitleEn;
        final siddur = widget.doc.isSiddur;
        return Padding(
          padding: EdgeInsets.only(top: en ? 0 : em * (siddur ? 1.4 : 0.6), bottom: em * 0.3),
          child: _rich(
            block,
            root: s.heading(siddur ? (en ? 1.0 : 1.45) : 1.18, weight: siddur ? FontWeight.w700 : FontWeight.w500, italic: !siddur),
            align: TextAlign.center,
          ),
        );
      case BlockKind.h2Title:
        if (talmud) {
          return Padding(
            padding: EdgeInsets.only(top: em * 1.7, bottom: em * 0.6),
            child: _rich(block, root: s.heading(1).copyWith(letterSpacing: s.modern ? 0.2 : 0.9), align: TextAlign.start),
          );
        }
        return Padding(
          padding: EdgeInsets.only(top: em * 0.4, bottom: em * 0.2),
          child: _rich(block, root: s.heading(1.18, weight: FontWeight.w500, italic: true), align: TextAlign.center),
        );
      case BlockKind.count:
        return Padding(
          padding: EdgeInsets.only(bottom: em),
          child: _rich(block, root: s.base.copyWith(fontSize: em * 0.8, fontStyle: FontStyle.italic, fontWeight: FontWeight.w300, color: paper.muted), align: TextAlign.center),
        );
      case BlockKind.chapterBreak:
        if (s.modern) {
          return Padding(
            padding: EdgeInsets.symmetric(vertical: em * 0.9, horizontal: em * 6),
            child: Divider(color: paper.border, height: 1),
          );
        }
        return Padding(
          padding: EdgeInsets.symmetric(vertical: em * 1.2),
          // Drawn, not typed: no bundled font has ✦, and the Kindle has no
          // system font to find it in.
          child: _Asterism(color: faded(paper.muted, 0.6), size: em * 0.42),
        );
      case BlockKind.toc:
        return Container(
          margin: EdgeInsets.only(bottom: em * 1.2),
          padding: EdgeInsets.all(em * 0.7),
          decoration: BoxDecoration(color: paper.bgSoft, borderRadius: BorderRadius.circular(12)),
          child: _rich(block, root: s.base.copyWith(fontSize: em * 0.82, color: paper.muted, height: 1.6), align: TextAlign.start),
        );
      case BlockKind.instructions:
        final interlinear = widget.doc.isInterlinearSiddur;
        return Padding(
          padding: EdgeInsets.only(top: em * 0.8, bottom: em * 0.3),
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: em * 30),
              child: _rich(
                block,
                root: s.base.copyWith(fontSize: em * 0.8, height: 1.5, color: paper.muted, fontWeight: interlinear ? FontWeight.w600 : null),
                align: TextAlign.center,
              ),
            ),
          ),
        );
      case BlockKind.prayer:
        final interlinear = widget.doc.isInterlinearSiddur;
        return Padding(
          padding: EdgeInsets.only(bottom: em * (interlinear ? 1.0 : 0.55)),
          child: interlinear
              ? _rich(block, root: s.hebrew.copyWith(height: 1.25), align: TextAlign.center)
              : _rich(block, root: s.hebrew.copyWith(fontSize: em * 1.45, height: 1.85)),
        );
      case BlockKind.hadran || BlockKind.hadranEn:
        final en = block.kind == BlockKind.hadranEn;
        return Container(
          margin: EdgeInsets.only(top: en ? 0 : em * 2.2, bottom: en ? em * 2 : 0),
          padding: EdgeInsets.only(top: en ? em * 0.3 : em, bottom: en ? em : em * 0.2),
          decoration: BoxDecoration(
            border: Border(
              top: en ? BorderSide.none : BorderSide(color: paper.border),
              bottom: en ? BorderSide(color: paper.border) : BorderSide.none,
            ),
          ),
          child: _rich(
            block,
            root: en
                ? s.base.copyWith(fontSize: em * 0.8, color: paper.muted, letterSpacing: 1.2)
                : s.hebrew.copyWith(fontSize: em * 1.4, fontWeight: FontWeight.w700, height: 1.6),
            align: TextAlign.center,
          ),
        );
      case BlockKind.inlineNotes:
        return _InlineNotes(notes: block.notes, style: s, actions: widget.actions, doc: widget.doc);
      case BlockKind.figure:
        return Padding(
          padding: EdgeInsets.symmetric(vertical: em * 0.6),
          child: Column(children: [for (final r in block.runs.where((r) => r.image != null)) SectionImage(filename: r.image!)]),
        );
      case BlockKind.parallel:
        return _parallel(block);
      case BlockKind.epigraph:
        final rtl = block.dir == Dir.rtl;
        return Padding(
          padding: EdgeInsets.only(top: em * (rtl ? 0.8 : 0.1), bottom: em * (rtl ? 0.2 : 1.0), left: em, right: em),
          child: _rich(
            block,
            root: rtl ? s.hebrew.copyWith(height: 1.6) : s.base.copyWith(fontSize: em * 0.92, fontStyle: FontStyle.italic, color: paper.muted),
            align: TextAlign.center,
          ),
        );
      case BlockKind.insight:
        // One panel down the page: the essay's paragraphs sit flush against
        // each other, so a run of them reads as a single box.
        return Container(
          padding: EdgeInsetsDirectional.fromSTEB(em * 0.8, em * 0.35, em * 0.8, em * 0.35),
          decoration: BoxDecoration(
            color: paper.bgSoft,
            border: BorderDirectional(start: BorderSide(color: paper.accent.withValues(alpha: 0.5), width: 3)),
          ),
          child: _rich(block, root: s.base.copyWith(fontSize: em * 0.9, height: 1.55)),
        );
      case BlockKind.aside:
        return Padding(
          padding: EdgeInsetsDirectional.only(start: em * 1.2, bottom: em * 0.5),
          child: _rich(block, root: s.base.copyWith(fontSize: em * 0.8, color: paper.muted, height: 1.5), align: TextAlign.start),
        );
      case BlockKind.boxed:
        return Padding(
          padding: EdgeInsets.only(bottom: em * 0.9),
          child: Center(
            child: Container(
              constraints: BoxConstraints(maxWidth: em * 30),
              padding: EdgeInsets.symmetric(horizontal: em * 0.8, vertical: em * 0.5),
              decoration: BoxDecoration(color: paper.bgSoft, borderRadius: BorderRadius.circular(8)),
              child: _rich(block, root: s.base.copyWith(fontSize: em * 0.85, height: 1.5), align: TextAlign.center),
            ),
          ),
        );
      case BlockKind.sideHeading:
        return Padding(
          padding: EdgeInsets.only(top: em * 0.5, bottom: em * 0.25),
          child: _rich(
            block,
            root: s.base.copyWith(fontSize: em * 0.8, fontStyle: FontStyle.italic, color: paper.muted, height: 1.35),
            align: TextAlign.start,
          ),
        );
      case BlockKind.table:
        return Padding(padding: EdgeInsets.only(bottom: em * 0.9), child: _table(block));
      case BlockKind.indexEntry:
        return Padding(
          padding: EdgeInsets.only(top: em * 0.45),
          child: _rich(block, root: s.base.copyWith(fontSize: em * 0.92, height: 1.45), align: TextAlign.start),
        );
      case BlockKind.indexSub:
        return Padding(
          padding: EdgeInsetsDirectional.only(start: em * 1.2),
          child: _rich(block, root: s.base.copyWith(fontSize: em * 0.85, height: 1.45), align: TextAlign.start),
        );
    }
  }

  Widget _table(Block block) {
    final s = widget.style;
    final paper = s.paper;
    final em = s.size;
    final columns = block.rows.fold<int>(0, (n, r) => r.length > n ? r.length : n);
    TextDirection dirOf(List<Run> runs) {
      for (final r in runs) {
        for (final c in r.text.runes) {
          if (c >= 0x0590 && c <= 0x05FF) return TextDirection.rtl;
          if ((c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A)) return TextDirection.ltr;
        }
      }
      return TextDirection.ltr;
    }

    final tableDir = dirOf([for (final row in block.rows) ...row.expand((c) => c)]);
    final body = s.base.copyWith(fontSize: em * 0.82, height: 1.35);
    final table = Table(
      textDirection: tableDir,
      defaultColumnWidth: const IntrinsicColumnWidth(),
      border: TableBorder.all(color: paper.border, width: 0.8),
      children: [
        for (var i = 0; i < block.rows.length; i++)
          TableRow(
            decoration: i < block.headerRows ? BoxDecoration(color: paper.bgSoft) : null,
            children: [
              for (var c = 0; c < columns; c++)
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: em * 0.45, vertical: em * 0.3),
                  child: c < block.rows[i].length
                      ? ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: em * 16),
                          child: Text.rich(
                            TextSpan(style: i < block.headerRows ? body.copyWith(fontWeight: FontWeight.w700) : body, children: [for (final r in block.rows[i][c]) _span(r, body)]),
                            textDirection: dirOf(block.rows[i][c]),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
            ],
          ),
      ],
    );
    // Wider than the page: it scrolls sideways rather than squeezing words.
    return Align(
      alignment: tableDir == TextDirection.rtl ? Alignment.centerRight : Alignment.centerLeft,
      child: SingleChildScrollView(scrollDirection: Axis.horizontal, reverse: tableDir == TextDirection.rtl, child: table),
    );
  }

  Widget _parallel(Block block) {
    final s = widget.style;
    Widget side(List<Block> blocks, bool hebrew) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final b in blocks)
              if (b.kind == BlockKind.inlineNotes)
                _InlineNotes(notes: b.notes, style: s, actions: widget.actions, doc: widget.doc)
              else if (b.kind == BlockKind.paragraph || b.kind == BlockKind.prayer)
                Padding(
                  padding: EdgeInsets.only(bottom: s.size * 0.6),
                  child: _rich(b, root: hebrew ? s.hebrew : s.base),
                )
              else
                // A margin heading, a table, a panel: drawn as it is anywhere.
                BlockView(block: b, doc: widget.doc, style: s, actions: widget.actions, selectedPhrase: widget.selectedPhrase, marks: widget.marks, bare: true),
          ],
        );
    return LayoutBuilder(builder: (context, constraints) {
      final wide = constraints.maxWidth >= 620;
      final he = side(block.hebrew, true);
      final en = side(block.english, false);
      if (!wide) {
        return Padding(
          padding: EdgeInsets.only(bottom: s.size * 0.9),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [he, SizedBox(height: s.size * 0.2), en],
          ),
        );
      }
      return Padding(
        padding: EdgeInsets.only(bottom: s.size * 0.9),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: en),
            Container(width: 1, margin: const EdgeInsets.symmetric(horizontal: 18), color: s.paper.border, height: 24),
            Expanded(child: he),
          ],
        ),
      );
    });
  }
}

/// Paints a highlight behind character ranges of a paragraph.
///
/// Drawn rather than set as the spans' `backgroundColor`: with a background,
/// the web renderer shapes the run in a fallback font and the Hebrew loses
/// its vowel points. Painting also lets the highlight be padded and rounded,
/// so wrapped lines of one phrase meet instead of leaving stripes between.
class _Highlighted extends StatefulWidget {
  const _Highlighted({required this.span, required this.ranges, required this.direction, required this.align, required this.color, required this.child});
  final TextSpan span;
  final List<TextRange> ranges;
  final TextDirection direction;
  final TextAlign align;
  final Color color;
  final Widget child;

  @override
  State<_Highlighted> createState() => _HighlightedState();
}

/// Paints the selected phrase, and tells the reader where it is so the
/// tooltip can sit over it.
class _HighlightedState extends State<_Highlighted> {
  List<TextBox> _boxes = const [];
  SelectionAnchors? _anchors;
  final _key = GlobalKey();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final anchors = SelectionAnchorScope.maybeOf(context);
    if (anchors != _anchors) {
      _anchors?.removeListener(_onAnchors);
      _anchors?.unregister(this);
      _anchors = anchors;
      _anchors?.register(this, _globalRect, bounds: _globalBounds);
      _anchors?.addListener(_onAnchors);
    }
  }

  /// Taken out of the tree, though not yet disposed of: the list is made
  /// anew while the old one's phrase is still registered, and it has no place
  /// on screen to give.
  bool _inTree = true;

  @override
  void deactivate() {
    _inTree = false;
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    _inTree = true;
  }

  // Redraw when the tooltip's text changes or, on scroll, when it may need to
  // flip below the phrase at the top of the screen.
  bool _below = false;
  void _onAnchors() {
    if (!mounted || !_inTree) return;
    final below = _wantsBelow();
    final tooltip = _anchors?.tooltip;
    if (below != _below || !identical(tooltip, _shownTooltip)) {
      setState(() {
        _below = below;
        _shownTooltip = tooltip;
      });
    }
  }

  List<Run>? _shownTooltip;

  /// Below the phrase when there is no room for the tooltip above it before
  /// the top of the reading area.
  bool _wantsBelow() {
    final rect = _globalRect();
    final scrollable = Scrollable.maybeOf(context)?.context.findRenderObject();
    if (rect == null || scrollable is! RenderBox || !scrollable.attached) return false;
    final top = scrollable.localToGlobal(Offset.zero).dy;
    return rect.top - 56 < top;
  }

  Rect? _globalRect() {
    if (!_inTree) return null;
    final box = _key.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize || _boxes.isEmpty) return null;
    // The first line of the phrase: the tooltip points at where it starts.
    final first = _boxes.first.toRect();
    var line = first;
    for (final b in _boxes.skip(1)) {
      final r = b.toRect();
      if ((r.top - first.top).abs() < 2) line = line.expandToInclude(r);
    }
    return box.localToGlobal(line.topLeft) & line.size;
  }

  /// Every line of the phrase.
  Rect? _globalBounds() {
    if (!_inTree) return null;
    final box = _key.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize || _boxes.isEmpty) return null;
    var all = _boxes.first.toRect();
    for (final b in _boxes.skip(1)) {
      all = all.expandToInclude(b.toRect());
    }
    return box.localToGlobal(all.topLeft) & all.size;
  }

  final _faceKey = GlobalKey();

  Rect? _faceRect() {
    final box = _faceKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  @override
  void dispose() {
    _anchors?.removeListener(_onAnchors);
    _anchors?.unregister(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final inherited = DefaultTextStyle.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    return LayoutBuilder(
      key: _key,
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(style: inherited.style, children: [widget.span]),
          textDirection: widget.direction,
          textAlign: widget.align,
          textScaler: scaler,
          textWidthBasis: inherited.textWidthBasis,
          textHeightBehavior: inherited.textHeightBehavior,
        // the paragraph's own min and max: with the max alone a short line
        // is laid out at its own width, and its boxes land on the wrong side
        )..layout(minWidth: constraints.minWidth, maxWidth: constraints.maxWidth);
        final fontSize = scaler.scale(widget.span.style?.fontSize ?? inherited.style.fontSize ?? 16);
        _boxes = _evenRows(painter, fontSize, [
          for (final r in widget.ranges) ...painter.getBoxesForSelection(TextSelection(baseOffset: r.start, extentOffset: r.end)),
        ]);
        painter.dispose();
        // Laid out: the tooltip can now read where the phrase is.
        WidgetsBinding.instance.addPostFrameCallback((_) => _anchors?.moved());
        final painted = CustomPaint(painter: _HighlightPainter(_boxes, widget.color.withValues(alpha: 0.34)), child: widget.child);
        final anchors = _anchors;
        final runs = anchors?.tooltip;
        if (anchors == null || runs == null || runs.isEmpty || !identical(anchors.primary, this) || _boxes.isEmpty) {
          if (anchors != null && identical(anchors.primary, this)) anchors.setTooltipRect(this, null);
          return painted;
        }
        anchors.setTooltipRect(this, _faceRect);
        // The tooltip rides in the text: over the first line of the phrase,
        // centred on it as far as the column allows.
        final first = _boxes.first.toRect();
        var line = first;
        for (final b in _boxes.skip(1)) {
          final r = b.toRect();
          if ((r.top - first.top).abs() < 2) line = line.expandToInclude(r);
        }
        final width = constraints.maxWidth;
        final ax = width <= 0 ? 0.0 : (line.center.dx / width * 2 - 1).clamp(-1.0, 1.0);
        // passthrough: a Stack otherwise loosens the text's width, and a
        // short line then shrinks to its words and jumps to the start side
        return Stack(
          clipBehavior: Clip.none,
          fit: StackFit.passthrough,
          children: [
            painted,
            if (_below)
              Positioned(
                left: 0,
                right: 0,
                top: line.bottom + 8,
                child: Align(alignment: Alignment(ax, -1), child: TooltipFace(key: _faceKey, runs: runs, hebrew: anchors.tooltipHebrew)),
              )
            else
              Positioned(
                left: 0,
                right: 0,
                top: line.top - 8,
                child: FractionalTranslation(
                  translation: const Offset(0, -1),
                  child: Align(alignment: Alignment(ax, 1), child: TooltipFace(key: _faceKey, runs: runs, hebrew: anchors.tooltipHebrew)),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Paints the reader's own highlights behind a paragraph, each in its
/// colour, the same way and for the same reasons as [_Highlighted] paints the
/// selection (vowel points survive; wrapped lines meet).
class _Marked extends StatelessWidget {
  const _Marked({required this.span, required this.marks, required this.direction, required this.align, required this.alpha, required this.child});
  final TextSpan span;
  final List<(TextRange, Color)> marks;
  final TextDirection direction;
  final TextAlign align;
  final double alpha;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final inherited = DefaultTextStyle.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(style: inherited.style, children: [span]),
          textDirection: direction,
          textAlign: align,
          textScaler: scaler,
          textWidthBasis: inherited.textWidthBasis,
          textHeightBehavior: inherited.textHeightBehavior,
        // the paragraph's own min and max: with the max alone a short line
        // is laid out at its own width, and its boxes land on the wrong side
        )..layout(minWidth: constraints.minWidth, maxWidth: constraints.maxWidth);
        final fontSize = scaler.scale(span.style?.fontSize ?? inherited.style.fontSize ?? 16);
        final bands = <(List<TextBox>, Color)>[
          for (final (range, color) in marks)
            (_evenRows(painter, fontSize, painter.getBoxesForSelection(TextSelection(baseOffset: range.start, extentOffset: range.end))), color.withValues(alpha: alpha)),
        ];
        painter.dispose();
        return CustomPaint(painter: _MarksPainter(bands), child: child);
      },
    );
  }
}

class _MarksPainter extends CustomPainter {
  _MarksPainter(this.bands);
  final List<(List<TextBox>, Color)> bands;

  @override
  void paint(Canvas canvas, Size size) {
    for (final (boxes, color) in bands) {
      final paint = Paint()..color = color;
      for (final b in boxes) {
        canvas.drawRRect(RRect.fromRectAndRadius(b.toRect().inflate(1.5), const Radius.circular(3)), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_MarksPainter old) {
    if (old.bands.length != bands.length) return true;
    for (var i = 0; i < bands.length; i++) {
      final (a, ca) = bands[i];
      final (b, cb) = old.bands[i];
      if (ca != cb || a.length != b.length) return true;
      for (var j = 0; j < a.length; j++) {
        if (a[j] != b[j]) return true;
      }
    }
    return false;
  }
}

/// One clean band per line: every box on a line takes the same height around
/// the baseline and the pieces of a line are joined, so a phrase
/// mixing Hebrew and English, bold and plain, highlights as an even row
/// rather than a ragged stack of glyph boxes.
List<TextBox> _evenRows(TextPainter painter, double fontSize, List<TextBox> boxes) {
  if (boxes.isEmpty) return boxes;
  final lines = painter.computeLineMetrics();
  final rows = <int, Rect>{};
  for (final b in boxes) {
    final cy = (b.top + b.bottom) / 2;
    var line = 0;
    for (var i = 0; i < lines.length; i++) {
      final l = lines[i];
      if (cy >= l.baseline - l.ascent - 0.5 && cy <= l.baseline + l.descent + 0.5) {
        line = i;
        break;
      }
    }
    final l = lines[line];
    // A band of fixed proportions around the baseline: the same height on
    // every line whatever the glyphs, and clear of the lines above and below
    // however loose the leading.
    final band = Rect.fromLTRB(b.left, l.baseline - fontSize * 0.98, b.right, l.baseline + fontSize * 0.34);
    rows[line] = rows[line]?.expandToInclude(band) ?? band;
  }
  final keys = rows.keys.toList()..sort();
  // Within the line's ink: the space a line breaks at is part of a phrase
  // that runs on to the next line, but drawn it is a sliver of band hanging
  // past the column's edge (or, for a phrase that starts there, a lone
  // sliver a line above it, which the tooltip and actions would aim at).
  final out = <TextBox>[];
  for (final k in keys) {
    final l = lines[k];
    final r = rows[k]!;
    final left = r.left < l.left ? l.left : r.left;
    final right = r.right > l.left + l.width ? l.left + l.width : r.right;
    if (right - left < 2) continue;
    out.add(TextBox.fromLTRBD(left, r.top, right, r.bottom, TextDirection.ltr));
  }
  return out;
}

class _HighlightPainter extends CustomPainter {
  _HighlightPainter(this.boxes, this.color);
  final List<TextBox> boxes;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    for (final b in boxes) {
      canvas.drawRRect(RRect.fromRectAndRadius(b.toRect().inflate(1.5).deflate(0).translate(0, 0), const Radius.circular(3)), paint);
    }
  }

  @override
  bool shouldRepaint(_HighlightPainter old) => old.color != color || old.boxes.length != boxes.length || !_same(old.boxes);

  bool _same(List<TextBox> other) {
    for (var i = 0; i < boxes.length; i++) {
      if (boxes[i] != other[i]) return false;
    }
    return true;
  }
}

/// A note as the notes panel lists it, with the iyunim set under it.
class NoteEntry {
  NoteEntry(this.note, [this.subnotes = const []]);
  final Note note;
  final List<Note> subnotes;
}

/// [notes] arranged for [mode]: which stand on their own, and which iyunim
/// (or textual variants) go under the note that cites them. [lookup] finds a
/// cited subnote, which need not be among [notes] (a passage's own notes,
/// under it, cite the section's).
///
/// A subnote that no note cites — about a thousand in the corpus are cited
/// from the text itself — is an ordinary note of the text, whatever the
/// mode. A subnote citing another (a handful do) takes it along, once.
List<NoteEntry> arrangeNotes(List<Note> notes, SubnoteMode mode, Note? Function(String id) lookup) {
  final cited = <String>{
    for (final n in notes)
      for (final id in n.subnotes) id,
  };
  bool standsAlone(Note n) => !n.isSubnote || !cited.contains(n.id);
  switch (mode) {
    case SubnoteMode.bottom:
      // As printed: the notes, then the iyunim after them all.
      return [
        for (final n in notes)
          if (!n.isSubnote) NoteEntry(n),
        for (final n in notes)
          if (n.isSubnote) NoteEntry(n),
      ];
    case SubnoteMode.hidden:
      return [
        for (final n in notes)
          if (standsAlone(n)) NoteEntry(n),
      ];
    case SubnoteMode.inline || SubnoteMode.collapsed:
      final placed = <String>{};
      final out = <NoteEntry>[];
      for (final n in notes) {
        if (!standsAlone(n)) continue;
        final subs = <Note>[];
        final queue = [...n.subnotes];
        while (queue.isNotEmpty) {
          final id = queue.removeAt(0);
          final sub = lookup(id);
          if (sub == null || sub.id == n.id || !placed.add(id)) continue;
          subs.add(sub);
          queue.addAll(sub.subnotes);
        }
        out.add(NoteEntry(n, subs));
      }
      return out;
  }
}

/// A note and, as the reader's setting has them, its iyunim: set in under it,
/// or folded there behind their labels until tapped.
class NoteWithSubnotes extends StatelessWidget {
  const NoteWithSubnotes({super.key, required this.entry, required this.style, required this.actions, this.scale = 0.9, this.keyOf, this.active});
  final NoteEntry entry;

  /// The note last asked for: a folded iyun opens when it is the one.
  final String? active;
  final ReadingStyle style;
  final BlockActions actions;
  final double scale;

  /// A key for each subnote, so the panel can scroll to one asked for.
  final Key? Function(String id)? keyOf;

  @override
  Widget build(BuildContext context) {
    final body = NoteBody(note: entry.note, style: style, actions: actions, scale: scale);
    if (entry.subnotes.isEmpty) return body;
    final paper = style.paper;
    final em = style.size;
    final collapsed = style.settings.subnotes == SubnoteMode.collapsed;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        body,
        Container(
          margin: EdgeInsetsDirectional.only(start: em * 1.9, top: em * 0.45),
          padding: EdgeInsetsDirectional.only(start: em * 0.6),
          decoration: BoxDecoration(border: BorderDirectional(start: BorderSide(color: paper.border, width: 2))),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final sub in entry.subnotes)
                Padding(
                  key: keyOf?.call(sub.id),
                  padding: EdgeInsets.only(bottom: em * 0.3),
                  child: collapsed
                      ? _FoldedSubnote(note: sub, style: style, actions: actions, scale: scale * 0.92, asked: sub.id == active)
                      : NoteBody(note: sub, style: style, actions: actions, scale: scale * 0.92),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// An iyun folded to its label and first words; a tap opens it.
class _FoldedSubnote extends StatefulWidget {
  const _FoldedSubnote({required this.note, required this.style, required this.actions, required this.scale, this.asked = false});
  final Note note;
  final ReadingStyle style;
  final BlockActions actions;
  final double scale;

  /// Its marker was just followed: open, or the reader lands on a fold.
  final bool asked;

  @override
  State<_FoldedSubnote> createState() => _FoldedSubnoteState();
}

class _FoldedSubnoteState extends State<_FoldedSubnote> {
  late bool _open = widget.asked;

  @override
  void didUpdateWidget(_FoldedSubnote old) {
    super.didUpdateWidget(old);
    if (widget.asked && !old.asked) _open = true;
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.style;
    final paper = s.paper;
    final size = s.size * widget.scale;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    if (_open) {
      // Its label is the way to fold it again.
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            button: true,
            expanded: true,
            child: InkWell(
              onTap: () => setState(() => _open = false),
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.arrow_drop_down, size: size * 1.2, color: paper.muted),
                    Text(widget.note.label, style: s.base.copyWith(fontSize: size, color: paper.accent, fontWeight: FontWeight.w700, height: 1.4)),
                    SizedBox(width: size * 0.4),
                  ],
                ),
              ),
            ),
          ),
          Expanded(child: NoteBody(note: widget.note, style: s, actions: widget.actions, scale: widget.scale, showLabel: false)),
        ],
      );
    }
    return Semantics(
      button: true,
      expanded: false,
      child: InkWell(
        onTap: () => setState(() => _open = true),
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            children: [
              Icon(rtl ? Icons.arrow_left : Icons.arrow_right, size: size * 1.2, color: paper.muted),
              Text(widget.note.label, style: s.base.copyWith(fontSize: size, color: paper.accent, fontWeight: FontWeight.w700, height: 1.4)),
              SizedBox(width: size * 0.4),
              Expanded(
                child: Text(
                  widget.note.text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: s.base.copyWith(fontSize: size, color: paper.muted, height: 1.4),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InlineNotes extends StatelessWidget {
  const _InlineNotes({required this.notes, required this.style, required this.actions, required this.doc});
  final List<Note> notes;
  final ReadingStyle style;
  final BlockActions actions;
  final SectionDoc doc;

  @override
  Widget build(BuildContext context) {
    final paper = style.paper;
    final em = style.size;
    // Iyunim at the bottom are the notes panel's to show, not the passage's.
    final mode = style.settings.subnotes == SubnoteMode.bottom ? SubnoteMode.hidden : style.settings.subnotes;
    final entries = arrangeNotes(notes, mode, doc.note);
    return Container(
      margin: EdgeInsets.only(top: em * 0.2, bottom: em * 1.2),
      padding: EdgeInsets.only(top: em * 0.7),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: paper.border))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final e in entries)
            Padding(
              padding: EdgeInsets.only(bottom: em * 0.45),
              child: NoteWithSubnotes(entry: e, style: style, actions: actions, scale: 0.8),
            ),
        ],
      ),
    );
  }
}

/// A footnote's text, with its citations tappable.
class NoteBody extends StatefulWidget {
  const NoteBody({super.key, required this.note, required this.style, required this.actions, this.scale = 0.9, this.showLabel = true});
  final Note note;
  final ReadingStyle style;
  final BlockActions actions;
  final double scale;
  final bool showLabel;

  @override
  State<NoteBody> createState() => _NoteBodyState();
}

class _NoteBodyState extends State<NoteBody> {
  final Map<int, TapGestureRecognizer> _recognizers = {};
  final Map<String, TapGestureRecognizer> _noteRecognizers = {};

  @override
  void dispose() {
    for (final r in [..._recognizers.values, ..._noteRecognizers.values]) {
      r.dispose();
    }
    super.dispose();
  }

  GestureRecognizer? _recognizerFor(Run r) {
    if (r.refIndex != null) return _recognizers.putIfAbsent(r.refIndex!, TapGestureRecognizer.new)..onTap = () => widget.actions.onReference(r.refIndex!);
    // An iyun's marker: to the iyun, unless the reader has them hidden.
    if (r.noteId != null && widget.style.settings.subnotes != SubnoteMode.hidden) {
      return _noteRecognizers.putIfAbsent(r.noteId!, TapGestureRecognizer.new)..onTap = () => widget.actions.onNote(r.noteId!);
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.style;
    final paper = s.paper;
    final root = s.base.copyWith(fontSize: s.size * widget.scale, height: s.printed ? 1.36 : 1.55, color: s.printed ? paper.fg : Color.lerp(paper.fg, paper.muted, 0.35));
    final paragraphs = widget.note.paragraphs;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.showLabel)
          SizedBox(
            width: s.size * (s.printed ? 1.45 : 1.9),
            child: Text(widget.note.label, style: root.copyWith(color: paper.accent, fontWeight: FontWeight.w700)),
          ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < paragraphs.length; i++)
                Padding(
                  padding: EdgeInsets.only(bottom: i == paragraphs.length - 1 ? 0 : s.size * 0.35),
                  child: Text.rich(
                    TextSpan(
                      style: root,
                      children: [
                        for (final r in paragraphs[i])
                          if (r.image != null)
                            WidgetSpan(child: SectionImage(filename: r.image!))
                          else
                            TextSpan(
                              text: r.text,
                              // With iyunim hidden, a marker points nowhere:
                              // left in the text, but not dressed as a link.
                              style: r.noteId != null && s.settings.subnotes == SubnoteMode.hidden ? root.copyWith(color: paper.muted) : s.forRun(r, root: root),
                              recognizer: _recognizerFor(r),
                            ),
                      ],
                    ),
                    textAlign: s.printed ? s.bodyAlign : TextAlign.start,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// A diagram: another file of the volume, fetched and cached like any other.
class SectionImage extends StatefulWidget {
  const SectionImage({super.key, required this.filename});
  final String filename;

  @override
  State<SectionImage> createState() => _SectionImageState();
}

class _SectionImageState extends State<SectionImage> {
  static final Map<String, Future<Uint8List>> _cache = {};
  late Future<Uint8List> _bytes;

  @override
  void initState() {
    super.initState();
    final session = context.read<Session>();
    _bytes = _cache.putIfAbsent(widget.filename, () {
      final f = session.file(widget.filename);
      f.catchError((Object _) {
        _cache.remove(widget.filename);
        return Uint8List(0);
      });
      return f;
    });
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
        future: _bytes,
        builder: (context, snap) {
          if (snap.hasError || (snap.hasData && snap.data!.isEmpty)) return const SizedBox.shrink();
          if (!snap.hasData) return const SizedBox(height: 120, child: Center(child: Busy(strokeWidth: 2)));
          return ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: Image.memory(snap.data!, fit: BoxFit.contain, gaplessPlayback: true),
          );
        },
      );
}

/// Three small diamonds: the break between passages.
class _Asterism extends StatelessWidget {
  const _Asterism({required this.color, required this.size});
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    Widget diamond() => Transform.rotate(angle: 0.785398, child: SizedBox.square(dimension: size, child: ColoredBox(color: color)));
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [diamond(), SizedBox(width: size * 3), diamond(), SizedBox(width: size * 3), diamond()],
    );
  }
}

/// A Mishnah's or a Gemara's opening, set as the printed volumes set it: the
/// name large and centred between two rules, its English spaced out under
/// it, with room above to mark a new segment of the daf.
class _SegmentTitle extends StatelessWidget {
  const _SegmentTitle({required this.segment, required this.text, required this.style});
  final String segment;

  /// What the renderer wrote: the Hebrew name, the English one, or both, as
  /// the view shows.
  final String text;
  final ReadingStyle style;

  static final _hebrewLetters = RegExp('[\u05d0-\u05ea]');
  static final _latinLetters = RegExp('[A-Za-z]');

  @override
  Widget build(BuildContext context) {
    final paper = style.paper;
    final em = style.size;
    final gemara = segment == 'gemara';
    final he = _hebrewLetters.hasMatch(text);
    final en = _latinLetters.hasMatch(text);
    final hebrewName = gemara ? 'גְּמָרָא' : 'מִשְׁנָה';
    final englishName = gemara ? 'GEMARA' : 'MISHNAH';
    final ink = gemara ? paper.fg : paper.accent;
    Widget rule(bool leading) => Expanded(
      child: Container(
        height: 1.2,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: leading ? [paper.border.withValues(alpha: 0), ink.withValues(alpha: 0.55)] : [ink.withValues(alpha: 0.55), paper.border.withValues(alpha: 0)],
          ),
        ),
      ),
    );
    Widget diamond() => Transform.rotate(
      angle: 0.785398,
      child: Container(width: em * 0.32, height: em * 0.32, color: ink.withValues(alpha: 0.75)),
    );
    final name = he
        ? Text(
            hebrewName,
            textDirection: TextDirection.rtl,
            style: style.hebrew.copyWith(fontSize: em * 1.9, fontWeight: FontWeight.w700, height: 1.15, color: ink),
          )
        : Text(
            englishName,
            style: style.base.copyWith(fontSize: em * 1.05, fontWeight: FontWeight.w700, letterSpacing: em * 0.3, height: 1.3, color: ink),
          );
    return Semantics(
      header: true,
      label: gemara ? 'Gemara' : 'Mishnah',
      excludeSemantics: true,
      child: Padding(
        padding: EdgeInsets.only(top: em * 2.0, bottom: em * 1.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                rule(true),
                SizedBox(width: em * 0.6),
                diamond(),
                SizedBox(width: em * 0.7),
                name,
                SizedBox(width: em * 0.7),
                diamond(),
                SizedBox(width: em * 0.6),
                rule(false),
              ],
            ),
            if (he && en)
              Padding(
                padding: EdgeInsets.only(top: em * 0.2),
                child: Text(
                  englishName,
                  style: style.base.copyWith(fontSize: em * 0.6, fontWeight: FontWeight.w600, letterSpacing: em * 0.32, color: paper.muted, height: 1.2),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
