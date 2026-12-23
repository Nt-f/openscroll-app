import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/semantics.dart' show OrdinalSortKey;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/catalog.dart';
import '../../core/readalong/daf_words.dart';
import '../../core/readalong/words.dart';
import '../../render/mishnah_page.dart';
import '../../render/model.dart';
import '../../render/xml_renderer.dart';
import '../../state/session.dart';
import '../../state/settings.dart';
import '../theme.dart';
import 'daf_semantics.dart' show phraseSemanticsLabel;
import 'page_views.dart' show DafHandle, DafSteps;
import 'read_along_marks.dart';
import 'selection_tooltip.dart';
import '../../l10n/strings.dart';

class _Loaded {
  _Loaded(this.page, this.pairs);
  final MishnahPage page;
  final Map<String, PhrasePair> pairs;

  /// Its words as they are read aloud, for read-along: by phrase, the
  /// original's own words being typeset here and not boxed.
  late final List<DafSpoken> spoken = [
    for (final p in page.phrases)
      for (final w in readWords([
        '${p.lead} ${p.text}',
        // The elucidation's, when only it has the vowels.
        if (pairs[p.rid]?.original case final runs? when runs.isNotEmpty) runs.map((r) => r.text).join(),
      ].firstWhere((t) => readWords(t).any((w) => w.vocalized), orElse: () => '${p.lead} ${p.text}')))
        DafSpoken(p.id!, const [], w),
  ];
}

/// The traditional Mishnah page, typeset as the publisher's own renderer
/// sets it (its mishnah.xsl and main.css, `BODY.stylemishnah`): a title
/// line; the mishnah in large square letters, opening with its first words
/// set larger and bold; then each commentary as a block below a rule, its
/// name centred on the rule, the comments running on in Rashi script, each
/// opening with its dibur hamaschil in bold square letters.
///
/// As on the Talmud page: tap words to light their commentary and see their
/// translation; tap a comment to light it and the words it is on; reader
/// mode steps through the phrases (it registers with [DafSteps]).
class MishnahPageView extends StatefulWidget {
  const MishnahPageView({super.key, required this.file, required this.onPhrase, this.steps});
  final String file;
  final void Function(PhrasePair? pair, String id) onPhrase;
  final DafSteps? steps;

  @override
  State<MishnahPageView> createState() => _MishnahPageViewState();
}

class _MishnahPageViewState extends State<MishnahPageView> {
  late final Future<_Loaded> _load = _fetch();
  String? _selected;
  String? _selectedComment;
  final _textKey = GlobalKey();

  /// Each phrase's character range in the mishnah paragraph.
  final Map<String, TextRange> _ranges = {};
  final List<TapGestureRecognizer> _recognizers = [];

  Future<_Loaded> _fetch() async {
    final session = context.read<Session>();
    final companions = mishnahCompanions(widget.file)!;
    final page = parseMishnahPage(utf8.decode(await session.file(companions.original), allowMalformed: true));
    // The translation is extra: the page reads without it.
    var pairs = const <String, PhrasePair>{};
    try {
      final bytes = await session.file(companions.translation);
      pairs = renderSection(companions.translation, utf8.decode(bytes, allowMalformed: true), const RenderOptions(mode: 'interlinear')).pairs;
    } catch (_) {}
    return _Loaded(page, pairs);
  }

  @override
  void initState() {
    super.initState();
    widget.steps?.addListener(_onSteps);
    readAlongDafMark.addListener(_onReadAlong);
  }

  /// The phrase being read aloud, when it is on this page.
  String? _reading;
  void _onReadAlong() {
    final mark = readAlongDafMark.value;
    final phrase = mark?.file == widget.file ? mark?.word.phrase : null;
    if (phrase != _reading && mounted) setState(() => _reading = phrase);
  }

  void _onSteps() {
    final steps = widget.steps!;
    final sel = steps.file == widget.file ? steps.phrase : null;
    if (sel != _selected && mounted) {
      setState(() {
        _selected = sel;
        _selectedComment = null;
      });
    }
  }

  @override
  void dispose() {
    widget.steps?.removeListener(_onSteps);
    readAlongDafMark.removeListener(_onReadAlong);
    widget.steps?.pages.remove(widget.file);
    for (final r in _recognizers) {
      r.dispose();
    }
    super.dispose();
  }

  Rect? _rectOf(String id) {
    final range = _ranges[id];
    final box = _textKey.currentContext?.findRenderObject();
    if (range == null || box is! RenderParagraph || !box.attached) return null;
    final boxes = box.getBoxesForSelection(TextSelection(baseOffset: range.start, extentOffset: range.end));
    if (boxes.isEmpty) return null;
    final first = boxes.first.toRect();
    return box.localToGlobal(first.topLeft) & first.size;
  }

  void _tapPhrase(_Loaded data, MishnahPiece phrase) {
    if (readAlongActive.value) {
      readAlongDafTap?.call(widget.file, phrase.id!, null);
      return;
    }
    if (widget.steps?.locked ?? false) return;
    widget.steps?.select(widget.file, phrase.id);
    setState(() {
      _selected = phrase.id;
      _selectedComment = null;
    });
    widget.onPhrase(data.pairs[phrase.rid], phrase.rid ?? '');
  }

  void _tapComment(_Loaded data, MishnahComment comment) {
    if (widget.steps?.locked ?? false) return;
    final citing = data.page.citedBy[comment.id] ?? const [];
    setState(() {
      _selected = null;
      _selectedComment = comment.id;
    });
    if (citing.isNotEmpty) {
      final phrase = data.page.phrases.firstWhere((p) => p.id == citing.first);
      widget.onPhrase(data.pairs[phrase.rid], phrase.rid ?? '');
    }
  }

  TapGestureRecognizer _recognizer(VoidCallback onTap) {
    final r = TapGestureRecognizer()..onTap = onTap;
    _recognizers.add(r);
    return r;
  }

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    return FutureBuilder<_Loaded>(
      future: _load,
      builder: (context, snap) {
        if (snap.hasError) {
          return Padding(
            padding: const EdgeInsets.all(40),
            child: Text(context.t.mishnahFailed, style: TextStyle(color: paper.muted), textAlign: TextAlign.center),
          );
        }
        if (!snap.hasData) return const SizedBox(height: 320);
        return _page(snap.data!);
      },
    );
  }

  Widget _page(_Loaded data) {
    final paper = Paper.of(context);
    final settings = context.watch<Settings>();
    final page = data.page;
    final k = settings.fontScale;
    final phone = MediaQuery.sizeOf(context).width < 600;

    final byId = {for (final p in page.phrases) p.id!: p};
    final selected = _selected == null ? null : byId[_selected];
    final litComments = <String>{...?selected?.comments, ?_selectedComment};
    final litPhrases = <String>{?_selected, ?_reading, ...?(_selectedComment == null ? null : page.citedBy[_selectedComment])};
    final phraseTint = paper.highlight.withValues(alpha: 0.35);
    final commentTint = paper.accent2.withValues(alpha: 0.28);

    final announce = widget.steps != null && !widget.steps!.pages.containsKey(widget.file);
    widget.steps?.pages[widget.file] = DafHandle(
      [for (final p in page.phrases) p.id!],
      (id) => byId[id] == null ? null : data.pairs[byId[id]!.rid],
      _rectOf,
      null,
      null,
      null,
      (id) => byId[id]?.rid,
      null,
      () => data.spoken,
      (w) => _rectOf(w.phrase),
    );
    if (announce) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.steps?.onArrived?.call(widget.file);
      });
    }

    // Recognizers are rebuilt with the spans.
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();

    // ── Title: tractate (bold), perek, its name (bold), mishnah ──
    final titleStyle = TextStyle(fontFamily: hebrewSerif, fontSize: 21 * k, color: paper.fg, height: 1.3);
    final title = Text.rich(
      TextSpan(style: titleStyle, children: [
        TextSpan(text: page.tractate, style: const TextStyle(fontWeight: FontWeight.w700)),
        TextSpan(text: '  פרק ${page.perek}'),
        // The narrow-screen rules drop the perek's name and the word משנה.
        if (!phone && page.chapterName.isNotEmpty) TextSpan(text: '  ${page.chapterName}', style: const TextStyle(fontWeight: FontWeight.w700)),
        TextSpan(text: phone ? '  ' : '  משנה ', style: const TextStyle(fontWeight: FontWeight.w700)),
        TextSpan(text: page.mishnah, style: const TextStyle(fontWeight: FontWeight.w700)),
      ]),
      textDirection: TextDirection.rtl,
    );

    // ── The mishnah ──
    final body = TextStyle(fontFamily: hebrewSerif, fontSize: 24 * k, height: 1.45, color: paper.fg);
    final spans = <InlineSpan>[];
    var offset = 0;
    _ranges.clear();
    for (final piece in page.pieces) {
      if (!piece.isPhrase) {
        spans.add(TextSpan(text: piece.text));
        offset += piece.text.length;
        continue;
      }
      final lit = litPhrases.contains(piece.id);
      final tap = _recognizer(() => _tapPhrase(data, piece));
      final start = offset;
      if (piece.lead.isNotEmpty) {
        // The opening words, larger and bold: the page's drop-in.
        final lead = '${piece.lead} ';
        spans.add(TextSpan(
          text: lead,
          recognizer: tap,
          style: TextStyle(fontSize: 30 * k, fontWeight: FontWeight.w700, backgroundColor: lit ? phraseTint : null),
        ));
        offset += lead.length;
      }
      spans.add(TextSpan(text: piece.text, recognizer: tap, style: TextStyle(backgroundColor: lit ? phraseTint : null)));
      offset += piece.text.length;
      _ranges[piece.id!] = TextRange(start: start, end: offset);
    }
    final mishnahSpan = TextSpan(style: body, children: spans);
    final runs = selected == null || (!settings.translationCard && !(widget.steps?.locked ?? false))
        ? null
        : tooltipSide(data.pairs[selected.rid], ViewMode.tzurasHadaf);

    final mishnah = LayoutBuilder(builder: (context, box) {
      // Each tappable span would be its own unlabelled node, the drop-in
      // opening split from the rest of its phrase; screen readers get the
      // phrases from the layer below instead.
      final text = ExcludeSemantics(child: Text.rich(mishnahSpan, key: _textKey, textDirection: TextDirection.rtl, textAlign: TextAlign.justify));
      final painter = TextPainter(text: mishnahSpan, textDirection: TextDirection.rtl, textAlign: TextAlign.justify, textScaler: MediaQuery.textScalerOf(context))
        ..layout(minWidth: box.minWidth, maxWidth: box.maxWidth); // as the Text is: a short mishnah keeps to the right
      Rect? bounds(TextRange range) {
        final boxes = painter.getBoxesForSelection(TextSelection(baseOffset: range.start, extentOffset: range.end));
        if (boxes.isEmpty) return null;
        var r = boxes.first.toRect();
        for (final b in boxes.skip(1)) {
          r = r.expandToInclude(b.toRect());
        }
        return r;
      }

      // The mishnah for screen readers, as on the Talmud page: phrase by
      // phrase in reading order, its Hebrew and English, a button that
      // opens it. Over the words, so exploring by touch finds them.
      final spoken = <Widget>[];
      for (final p in page.pieces) {
        final r = p.isPhrase && _ranges[p.id] != null ? bounds(_ranges[p.id]!) : null;
        if (r == null) continue;
        spoken.add(Positioned.fromRect(
          rect: r,
          child: Semantics(
            sortKey: OrdinalSortKey(spoken.length.toDouble()),
            button: true,
            selected: litPhrases.contains(p.id),
            textDirection: TextDirection.rtl,
            label: phraseSemanticsLabel('${p.lead} ${p.text}', data.pairs[p.rid]),
            onTap: () => _tapPhrase(data, p),
            child: const SizedBox.expand(),
          ),
        ));
      }
      final range = selected == null ? null : _ranges[selected.id];
      final first = runs == null || runs.isEmpty || range == null ? null : bounds(range);
      painter.dispose();
      final layer = Semantics(container: true, explicitChildNodes: true, child: Stack(clipBehavior: Clip.none, children: [text, ...spoken]));
      if (first == null) return layer;
      // The tooltip rides above the selected words, inside the page, so it
      // scrolls with them.
      final ax = box.maxWidth <= 0 ? 0.0 : (first.center.dx / box.maxWidth * 2 - 1).clamp(-1.0, 1.0);
      return Stack(
        clipBehavior: Clip.none,
        children: [
          layer,
          Positioned(
            left: 0,
            right: 0,
            top: first.top - 6,
            child: FractionalTranslation(
              translation: const Offset(0, -1),
              child: Align(alignment: Alignment(ax, 1), child: IgnorePointer(child: TooltipFace(runs: runs!, hebrew: false))),
            ),
          ),
        ],
      );
    });

    // ── The commentaries: each a block under a rule, named on the rule ──
    final groups = <Widget>[
      for (final MapEntry(key: kind, value: comments) in page.comments.entries)
        Padding(
          padding: EdgeInsets.only(top: 15 + 13 * k),
          // A region named for its commentary.
          child: Semantics(
            container: true,
            explicitChildNodes: true,
            textDirection: TextDirection.rtl,
            label: page.groupNames[kind] ?? commentaryTitle(kind),
            child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: 26 * k,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Positioned(left: 0, right: 0, top: 13 * k, child: Container(height: 1, color: paper.fg)),
                    Container(
                      color: paper.bg,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      // The region says the name; read again it would be twice.
                      child: ExcludeSemantics(
                        child: Text(
                          page.groupNames[kind] ?? commentaryTitle(kind),
                          textDirection: TextDirection.rtl,
                          style: TextStyle(fontFamily: hebrewSerif, fontSize: 18 * k, color: paper.fg),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Text.rich(
                TextSpan(
                  style: TextStyle(fontFamily: rashiScript, fontFamilyFallback: const [hebrewSerif], fontSize: 18 * k, height: 1.5, color: paper.fg),
                  children: [
                    for (final c in comments) ...[
                      TextSpan(
                        recognizer: _recognizer(() => _tapComment(data, c)),
                        style: TextStyle(backgroundColor: litComments.contains(c.id) ? commentTint : null),
                        children: [
                          if (c.startingWords.isNotEmpty)
                            TextSpan(
                              text: '${c.startingWords} ',
                              style: TextStyle(fontFamily: hebrewSerif, fontWeight: FontWeight.w700, fontSize: 16 * k),
                            ),
                          TextSpan(text: c.body),
                        ],
                      ),
                      const TextSpan(text: '  '),
                    ],
                  ],
                ),
                textDirection: TextDirection.rtl,
                textAlign: TextAlign.justify,
              ),
            ],
          ),
          ),
        ),
    ];

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820),
        child: Padding(
          padding: EdgeInsets.fromLTRB(phone ? 16 : 28, 18, phone ? 16 : 28, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(alignment: Alignment.centerRight, child: Semantics(header: true, child: title)),
              const SizedBox(height: 14),
              mishnah,
              ...groups,
            ],
          ),
        ),
      ),
    );
  }
}
