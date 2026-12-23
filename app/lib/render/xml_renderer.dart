import 'package:xml/xml.dart';

import '../core/references.dart';
import '../core/xml_utils.dart';
import 'model.dart';

/// Turns one ArtScroll XML file into a [SectionDoc] of typed blocks.
///
/// A port of the web reader's `XML.svelte` serialiser, with every rule it
/// learned kept — which body to draw, footnote markers hoisted out of the
/// translation for the Hebrew view, English headings dropped where only the
/// Hebrew is shown, citations stripped with their stranded brackets — but
/// producing a layout model instead of an HTML string. The model is what lets
/// the reader virtualise a whole volume and land on any element by index.
///
/// Pure and synchronous, so it can run on a background isolate.
SectionDoc renderSection(String file, String source, RenderOptions options) {
  if (options.mode == 'both') {
    final hebrew = _render(file, source, options.withMode('hebrew'));
    final english = _render(file, source, options.withMode('translation'));
    return _zip(hebrew, english);
  }
  return _render(file, source, options);
}

/// Pairs the two single-language renders passage by passage.
///
/// Both come from the same tree — the Hebrew view only strips the English out
/// of it — so a statement carries the same id on both sides and the unit ids
/// line up exactly.
SectionDoc _zip(SectionDoc hebrew, SectionDoc english) {
  final heByUnit = <String, List<Block>>{};
  for (final b in hebrew.blocks) {
    if (b.unitId.isNotEmpty) heByUnit.putIfAbsent(b.unitId, () => []).add(b);
  }
  final out = <Block>[];
  var i = 0;
  final blocks = english.blocks;
  while (i < blocks.length) {
    final b = blocks[i];
    if (b.unitId.isEmpty || !heByUnit.containsKey(b.unitId) || _isHeading(b.kind)) {
      out.add(b);
      i++;
      continue;
    }
    final unit = b.unitId;
    final en = <Block>[];
    while (i < blocks.length && blocks[i].unitId == unit && !_isHeading(blocks[i].kind)) {
      en.add(blocks[i++]);
    }
    final he = heByUnit.remove(unit)!.where((x) => !_isHeading(x.kind) && x.kind != BlockKind.chapterBreak).toList();
    final breaks = en.where((x) => x.kind == BlockKind.chapterBreak).toList();
    out.addAll(breaks);
    final pair = Block(BlockKind.parallel, unitId: unit)
      ..hebrew = he
      ..english = en.where((x) => x.kind != BlockKind.chapterBreak).toList();
    for (final x in [...pair.english, ...pair.hebrew]) {
      pair.ids.addAll(x.ids);
      pair.statementType ??= x.statementType;
      if (x.statementHead) pair.statementHead = true;
    }
    out.add(pair);
  }
  final pairs = {...hebrew.pairs, ...english.pairs};
  return SectionDoc(
    file: english.file,
    docType: english.docType,
    subType: english.subType,
    blocks: out,
    notes: english.notes,
    refs: english.refs,
    pairs: pairs,
    statements: english.statements,
  );
}

bool _isHeading(BlockKind k) => switch (k) {
      BlockKind.chapterTitle ||
      BlockKind.sectionTitle ||
      BlockKind.subtitle ||
      BlockKind.subtitleEn ||
      BlockKind.h2Title ||
      BlockKind.count ||
      BlockKind.toc =>
        true,
      _ => false,
    };

/// Tags the renderer gives a meaning of its own. Anything else falls through
/// to its children — fine for a wrapper, a loss for a real structure — so the
/// corpus report (tool/corpus_report.dart) lists every tag outside these two
/// sets for someone to decide which it is.
final renderedTags = <String>{
  'fn-group', 'flower', 'pgbrk', 'label', 'chapter-title', 'title', 'statement-index', 'statement-title',
  'h1-title', 'h2-title', 'h3-title', 'h4-title', 'h5-title', 'h6-title', 'statement-nbr', 'p', 'introduction',
  'statement', 'orig-statement', 'section', 'orig-section', 'intro-section', 'phrase', 'orig-phrase', 'italic',
  'bold', 'p-source', 'first-words', 'bold-italic', 'small-caps', 'hashem', 'small-caps-italic', 'frac', 'numer',
  'denom', 'drop-cap', 'ts', 'xref', 'extref', 'original', 'orig-source', 'hebrew', 'punctuation', 'translation',
  'fig', 'img', 'hadran', 'instructions', 'orig-statement-para', 'interlinear', 'interlinear-arrow', 'footnote',
  // Inline restyles (see [inlineStyle]).
  ..._inlineStyles.keys,
  // Dropped: conditions, empty markers, 3D models (see [_skipped]).
  ..._skipped,
  // The siddur.
  'cong-response', 'orig-statement-title', 'instructions-on', 'verse-nbr', 'sources-group', 'source',
  // The Chumash.
  'chapter-nbr', 'orig-chapter-nbr', 'side-heading', 'tran-source', 'eop-annotation', 'chazak',
  'special-reading', 'haftarah-marker',
  // Breaks, numbers, blocks shared across shelves.
  'dialogue', 'br', 'superscript', 'epigraph', 'original-verse', 'translation-verse', 'insight-group', 'insight',
  'schedule-day', 'orig-schedule-day', 'schedule-calendar', 'orig-schedule-calendar', 'list', 'list-item',
  'law-group', 'notes',
  // CALS tables (an InDesign `Table`/`Cell` box is a pass-through).
  'table', 'tgroup', 'colspec', 'thead', 'tbody', 'row', 'entry',
  // A back-of-book index.
  'term', 'locators', 'locator', 'subentries', 'subentry', 'note',
};

/// Wrappers known to need nothing but their children.
const passThroughTags = {
  'page', 'talmud', 'intro', 'originaltext', 'chapter-meta', 'statement-para',
  // Spans the publisher styles no differently from their text.
  'sentence', 'orig-sentence', 'elucidation', 'ge', 'w', 'toc-words', 'left', 'ob', 'tb', 'variable',
  // Containers whose children carry the structure.
  'orignaltext', 'paratext', 'table-holder', 'cell', 'story', 'law', 'index', 'variation',
};

/// Every tag the renderer has decided about, for the corpus report: the two
/// sets, plus the commentary separators (`rashi-sep`, `pirush-sep`, …), which
/// are empty markers whatever their commentary.
bool isHandledTag(String tag) => renderedTags.contains(tag) || passThroughTags.contains(tag) || tag.endsWith('-sep');

const _skipped = {'rules', 'img3d', 'eop', 'split', 'root'};
bool _isSkipped(String tag) => _skipped.contains(tag) || tag.endsWith('-sep');

/// The style an inline tag adds, as the publisher's stylesheet sets it; one
/// table for the body, the footnotes and the translation card. A map, not a
/// switch: it is asked about every element of every file.
const _inlineStyles = <String, int>{
  'hebrew-smallest': RunStyle.smaller,
  'undersized-letter': RunStyle.smaller,
  'trup': RunStyle.smaller,
  'oversized-letter': RunStyle.larger,
  'big-letter': RunStyle.larger,
  'small-caps-bold-italic': RunStyle.smallCaps | RunStyle.bold | RunStyle.italic,
  'starting-words': RunStyle.bold,
  'cross-ref': RunStyle.italic,
  'cross-refs': RunStyle.italic,
  'chazzan-mark': RunStyle.bold | RunStyle.muted,
  'aliya': RunStyle.bold | RunStyle.muted | RunStyle.smaller,
  'aliyah': RunStyle.bold | RunStyle.muted | RunStyle.smaller,
  // Rubrics set into the line: "— In an undertone", "(name)".
  'instructions-inline': RunStyle.muted | RunStyle.smaller,
  'instructions-inline-on': RunStyle.muted | RunStyle.smaller,
  'placeholder': RunStyle.muted | RunStyle.smaller,
  // The words printed over a line ("HASHEM, HASHEM, God").
  'orig-above': RunStyle.muted | RunStyle.smaller,
  'above': RunStyle.muted | RunStyle.smaller,
};

int? inlineStyle(String tag) => _inlineStyles[tag];

const _spacedInline = {
  'instructions-inline', 'instructions-inline-on', 'placeholder', 'chazzan-mark', 'aliya', 'aliyah', 'orig-above',
  'above', 'cross-ref', 'cross-refs',
};

/// Elements the smart siddur shows only when it has chosen them for the day.
/// The reader has no calendar to choose with, so it reads as the publisher's
/// own app does with the smart siddur off: everything except these.
const _gatedBySmart = {
  'table-holder', 'table', 'instructions', 'instructions-on', 'variable', 'orig-statement', 'statement',
  'statement-title', 'orig-statement-title', 'orig-sentence', 'sentence', 'cong-response', 'h1-title',
};

/// Digits as superscripts; anything else (a comma, an asterisk) unchanged.
final _reAllDigits = RegExp(r'^\d+$');

// Compiled once: these run for every text node of every file.
final _reColonSpace = RegExp(r'\s*:\s*');
final _reOpenSpace = RegExp(r'\(\s+');
final _reSpaceClose = RegExp(r'\s+\)');
final _reOpenAny = RegExp(r'\(\s*');
final _reAnyClose = RegExp(r'\s*\)');
final _reDigits = RegExp(r'^\d+$');
final _reTrailingDot = RegExp(r'\.$');
final _reSpacePunct = RegExp(r' ([,.:;)])');
final _reOpenThenSpace = RegExp(r'([(\[]) ');
final _reEmptyParens = RegExp(r'\s*\(\s*\)');
final _reStartsPunct = RegExp(r'^[,.:;)]');
final _reEndsOpen = RegExp(r'[(\[]$');
final _reBrackets = RegExp(r'[\[\]]');
final _reLoneParen = RegExp(r'^:?[()]$');

/// Whitespace a run collapses: every kind but the no-break space the walk
/// itself puts in a short rubric (source text has had all of it collapsed
/// already, on the way in).
final _reCollapsible = RegExp(r'[ \t\n\r\f\v\u2028\u2029]+');

const _blockChildren = {
  'introduction', 'p', 'title', 'instructions', 'orig-statement-para',
  'h1-title', 'h2-title', 'chapter-title', 'hadran',
};
const _englishHeadings = {'h1-title', 'h2-title', 'h3-title', 'h4-title', 'h5-title', 'h6-title'};
const _englishHeadingTypes = {'translation', '3part'};
const _sectionNames = {
  'mishna': ('מִשְׁנָה', 'Mishnah'),
  'mishnah': ('מִשְׁנָה', 'Mishnah'),
  'gemara': ('גְּמָרָא', 'Gemara'),
};


SectionDoc _render(String file, String source, RenderOptions options) {
  final doc = tryParseXml(source);
  if (doc == null) {
    return SectionDoc(
      file: file,
      docType: '',
      subType: '',
      blocks: [Block(BlockKind.paragraph)..runs.add(Run('This section could not be read.', style: RunStyle.muted))],
      notes: const [],
      refs: const [],
      pairs: const {},
    );
  }
  final root = doc.rootElement;
  final docType = root.getAttribute('type') ?? '';
  final subType = root.getAttribute('substylesheet') ?? '';
  final refs = <Reference>[];

  // Notes first: the render below mutates the tree.
  final notes = extractNotes(root, refs);
  final notesById = {for (final n in notes) n.id: n};

  final talmud = root.firstNamed('talmud');
  final body = talmud ?? root.firstNamed('intro') ?? root;

  // One traversal, then every pass below reads its elements from here rather
  // than walking the whole tree again for each tag it cares about.
  final byTag = <String, List<XmlElement>>{};
  for (final e in body.descendants.whereType<XmlElement>()) {
    (byTag[e.tag] ??= []).add(e);
  }
  Iterable<XmlElement> named(Set<String> tags) => tags.length == 1
      ? byTag[tags.first] ?? const []
      : body.descendants.whereType<XmlElement>().where((e) => tags.contains(e.tag));

  for (final rules in byTag['rules'] ?? const <XmlElement>[]) {
    final owner = rules.parentElementOrNull;
    if (rules.getAttribute('enabled') == 'smart' && owner != null && _gatedBySmart.contains(owner.tag) && owner.parent != null) {
      owner.remove();
    }
  }
  for (final rules in byTag['rules'] ?? const <XmlElement>[]) {
    if (rules.parent != null) rules.remove();
  }

  final pairs = <String, PhrasePair>{};
  _capturePairs([...named({'phrase'}), ...named({'orig-phrase'})], pairs);
  final statements = _captureStatements(named({'statement'}));

  final interlinearSiddur = docType == 'siddur' && subType == 'interlinear';
  final keptTitles = interlinearSiddur
      ? root.descendants.whereType<XmlElement>().where((e) => e.tag == 'translation' && e.closest((p) => p.tag == 'h1-title') != null).toSet()
      : <XmlElement>{};

  void removeAll(Iterable<XmlElement> elements) {
    for (final e in elements.toList()) {
      if (e.parent != null) e.remove();
    }
  }

  switch (options.mode) {
    case 'hebrew':
      // Every footnote marker sits inside <translation>; move them onto the
      // phrase first, or stripping the English takes all of them with it.
      for (final marker in named({'xref'}).toList()) {
        final translation = marker.closest((p) => p.tag == 'translation');
        final segment = translation?.parentElementOrNull;
        // A whole English part of the page (a siddur's <translation>) goes
        // with its markers; hoisted, they piled up at the foot of the page.
        if (segment != null && segment != root) {
          marker.remove();
          // Marked in the Hebrew too (a few are): shown there once.
          final rid = marker.getAttribute('rid');
          if (rid != null && segment.firstNamed('original')?.descendants.any((e) => e is XmlElement && e.tag == 'xref' && e.getAttribute('rid') == rid) == true) continue;
          segment.children.add(marker);
        }
      }
      removeAll([...named({'translation'}), ...named({'ts'})].where((e) => !keptTitles.contains(e)));
      if (talmud != null && _englishHeadingTypes.contains(docType)) {
        removeAll([for (final t in _englishHeadings) ...named({t})]);
      }
    case 'translation':
      // A footnote marked in the Hebrew goes to the end of its phrase's
      // translation, or it goes with the Hebrew.
      for (final marker in named({'xref'}).toList()) {
        final original = marker.closest((p) => p.tag == 'original');
        final translation = original?.parentElementOrNull?.firstNamed('translation');
        if (translation == null) continue;
        marker.remove();
        final rid = marker.getAttribute('rid');
        if (rid != null && translation.descendants.any((e) => e is XmlElement && e.tag == 'xref' && e.getAttribute('rid') == rid)) continue;
        translation.children.add(marker);
      }
      removeAll([...named({'original'}), ...named({'ts'})]);
  }

  if (!options.translationSeparator) removeAll(named({'ts'}));

  if (options.inlineNotes && notesById.isNotEmpty) {
    for (final statement in named({'statement'}).toList()) {
      final cited = <String>[];
      for (final x in statement.elementsNamed({'xref'})) {
        final rid = x.getAttribute('rid') ?? '';
        if (notesById.containsKey(rid) && !cited.contains(rid)) cited.add(rid);
      }
      if (cited.isNotEmpty) {
        statement.children.add(XmlElement.tag('inline-notes', attributes: [XmlAttribute(XmlName.qualified('notes'), cited.join(' '))]));
      }
    }
  }

  // A siman's summary ("§1 Shivisi … / §3-4 Arising Promptly …") links each
  // entry to the se'if it names: the statement whose own number starts the
  // range.
  final statementByNumber = <int, String>{};
  for (final statement in named({'statement'})) {
    final id = statement.getAttribute('id');
    final nbr = statement.firstNamed('statement-nbr');
    final n = int.tryParse(RegExp(r'\d+').firstMatch(nbr?.innerText ?? '')?.group(0) ?? '');
    if (id != null && n != null) statementByNumber.putIfAbsent(n, () => id);
  }
  for (final index in named({'statement-index'})) {
    String? target;
    for (final n in index.childElements) {
      if (n.localName == 'statement-nbr') {
        n.setAttribute('index', 'true');
        final number = int.tryParse(RegExp(r'\d+').firstMatch(n.innerText)?.group(0) ?? '');
        target = number == null ? null : statementByNumber[number];
        if (target != null) n.setAttribute('target', target);
      } else if (n.localName == 'statement-title' && target != null) {
        n.setAttribute('target', target);
      }
    }
  }
  for (final statement in named({'statement'})) {
    for (final n in statement.elementsNamed({'introduction'})) {
      n.setAttribute('chapter', 'true');
    }
  }

  // Citation labels: "16 : 8" -> "16:8".
  for (final extref in named({'extref'})) {
    for (final t in extref.descendants.whereType<XmlText>()) {
      if (t.parent != extref) t.value = t.value.replaceFirst(_reColonSpace, ':');
    }
  }

  for (final container in [...named({'translation'}), ...named({'orig-section'})]) {
    for (final t in container.children.whereType<XmlText>()) {
      t.value = options.sourceLinks
          ? t.value.replaceAll(_reOpenSpace, '(').replaceAll(_reSpaceClose, ')')
          : t.value.replaceAll(_reOpenAny, '').replaceAll(_reAnyClose, '');
    }
  }

  final builder = _Builder(
    file: file,
    options: options,
    refs: refs,
    notesById: notesById,
    docType: docType,
    interlinearSiddur: interlinearSiddur,
    // The Hebrew editions explain in Hebrew: every view of them is a Hebrew
    // page, its explanation set right to left with the words it explains.
    hebrewEdition: root.getAttribute('language') == 'Hebrew',
  );
  for (final child in body.children) {
    builder.walk(child, const _Ctx());
  }
  // A volume's Insights follow its <talmud>, not inside it; they are English
  // essays, so the Hebrew view leaves them out.
  if (talmud != null && options.mode != 'hebrew') {
    for (final group in root.childElements.where((e) => e.tag == 'insight-group')) {
      builder.walk(group, const _Ctx());
    }
  }
  // So do the Yerushalmi's variant notes: prose and tables, cited by their
  // own markers.
  if (talmud != null) {
    for (final notes in root.childElements.where((e) => e.tag == 'notes')) {
      builder.walk(notes, const _Ctx());
    }
  }
  builder.flush();

  return SectionDoc(
    file: file,
    docType: docType,
    subType: subType,
    blocks: builder.blocks,
    notes: notes,
    refs: refs,
    pairs: pairs,
    statements: statements,
  );
}

// ── Statements, for the outline ──────────────────────────────────────────────

/// How many words of a statement the outline quotes.
const _previewWords = 14;

/// The section's statements, when the publisher has typed any of them (the
/// Talmud; a siddur's or a code's statements are only containers).
List<StatementInfo> _captureStatements(Iterable<XmlElement> elements) {
  final all = elements.where((e) => (e.getAttribute('id') ?? '').contains('-st-')).toList();
  if (!all.any((e) => StatementType.parse(e.getAttribute('type')) != null)) return const [];
  return [
    for (final e in all)
      StatementInfo(
        id: e.getAttribute('id')!,
        type: StatementType.parse(e.getAttribute('type')),
        continued: e.getAttribute('continued') == 'yes',
        newSugya: e.getAttribute('new-sugya') == 'yes',
        preview: _preview(e, 'translation').ifEmpty(() => _preview(e, 'original')),
        phrases: [
          for (final p in e.descendants.whereType<XmlElement>())
            if (p.tag == 'phrase' && p.getAttribute('id') != null) p.getAttribute('id')!,
        ],
      ),
  ];
}

/// The first words of [statement]'s [part] (`translation` or `original`):
/// the Gemara's words and their elucidation, not the editor's introduction
/// to them, nor footnote markers or the separators between the languages.
String _preview(XmlElement statement, String part) {
  final out = StringBuffer();
  var words = 0;
  void walk(XmlNode node, bool inside) {
    if (words > _previewWords) return;
    if (node is XmlText) {
      if (!inside) return;
      out.write(node.value);
      words = collapse(out.toString()).split(' ').length;
      return;
    }
    if (node is! XmlElement) return;
    final tag = node.tag;
    if (tag == 'introduction' || tag == 'xref' || tag == 'ts' || tag == 'inline-notes' || _isSkipped(tag)) return;
    if (tag == 'extref' && isSeparator(node)) return;
    for (final c in node.children) {
      walk(c, inside || tag == part);
    }
    // One phrase's words end where the next one's begin; the space between
    // them is outside both.
    if (tag == part) out.write(' ');
  }

  walk(statement, false);
  final all = collapse(out.toString()).split(' ').where((w) => w.isNotEmpty).toList();
  if (all.length <= _previewWords) return all.join(' ');
  return '${all.take(_previewWords).join(' ')}…';
}

extension on String {
  String ifEmpty(String Function() fallback) => isEmpty ? fallback() : this;
}

// ── Segment pairs, for the translation card ─────────────────────────────────

void _capturePairs(List<XmlElement> segments, Map<String, PhrasePair> pairs) {
  for (final segment in segments) {
    final id = segment.getAttribute('id');
    if (id == null) continue;
    // Every piece of each: the Hebrew edition breaks the Gemara's words up
    // among its explanation of them, several to a phrase.
    final original = <XmlElement>[], translation = <XmlElement>[];
    void gather(XmlElement e) {
      for (final child in e.childElements) {
        switch (child.tag) {
          case 'original':
            original.add(child);
          case 'translation':
            translation.add(child);
          default:
            gather(child);
        }
      }
    }

    gather(segment);
    // Markers and separators are skipped in the walk rather than cut out of
    // a copy: copying every phrase of a file cost more than rendering it.
    final pair = PhrasePair(_emphasis(original), _emphasis(translation));
    if (pair.original.isNotEmpty || pair.translation.isNotEmpty) pairs[id] = pair;
  }
}

/// Only what is worth carrying into the card: which words are bold (the
/// Talmud's own) and which are the elucidator's.
List<Run> _emphasis(List<XmlElement> roots) {
  final runs = <Run>[];
  void walk(XmlNode node, int style) {
    if (node is XmlText) {
      final text = node.value.replaceAll(whitespace, ' ');
      if (text.isEmpty) return;
      if (runs.isNotEmpty && runs.last.style == style) {
        runs.last.text += text;
      } else {
        runs.add(Run(text, style: style));
      }
      return;
    }
    if (node is! XmlElement) return;
    final tag = node.tag;
    if (_isSkipped(tag)) return;
    style |= inlineStyle(tag) ?? 0;
    switch (tag) {
      case 'xref' || 'interlinear-arrow':
        return;
      case 'extref' when isSeparator(node):
        return;
      case 'superscript' when _reAllDigits.hasMatch(node.innerText.trim()):
        runs.add(Run(superscript(node.innerText), style: style));
        return;
      case 'bold' || 'p-source':
        style |= RunStyle.bold;
      case 'italic':
        style |= RunStyle.italic;
      case 'bold-italic':
        style |= RunStyle.bold | RunStyle.italic;
      case 'small-caps' || 'hashem':
        style |= RunStyle.smallCaps;
      case 'numer':
        runs.add(Run('${superscript(node.innerText)}⁄', style: style));
        return;
      case 'denom':
        runs.add(Run(subscript(node.innerText), style: style));
        return;
    }
    for (final c in node.children) {
      walk(c, style);
    }
  }

  for (final root in roots) {
    if (runs.isNotEmpty && !runs.last.text.endsWith(' ')) runs.last.text += ' ';
    for (final c in root.children) {
      walk(c, 0);
    }
  }
  _tidy(runs, stripParens: false);
  return runs;
}

// ── Footnotes ────────────────────────────────────────────────────────────────

/// Pulls every `<footnote>` out of a file. Citations inside a note are parsed
/// into the same [refs] list the body uses, so one handler resolves both.
List<Note> extractNotes(XmlElement root, List<Reference> refs) {
  final notes = <Note>[];
  final seen = <String>{};
  // A siddur's verse sources ("(1) Psalms 111:10") are cited by the same
  // markers as its footnotes.
  for (final footnote in root.elementsNamed({'footnote', 'source'})) {
    final id = footnote.getAttribute('id');
    if (id == null || !seen.add(id)) continue;
    final paragraphs = <List<Run>>[];
    var current = <Run>[];
    // The iyunim (or textual variants) this note cites: notes of the
    // `subnotes` group, which the reader may set under it.
    final subnotes = <String>[];

    void push(String text, int style, {int? ref, String? image, String? note}) {
      if (image != null) {
        current.add(Run('', image: image));
        return;
      }
      if (text.isEmpty) return;
      final clean = text.replaceAll(whitespace, ' ');
      if (current.isNotEmpty && current.last.style == style && current.last.refIndex == ref && current.last.noteId == note && !current.last.isWidget) {
        current.last.text += clean;
      } else {
        current.add(Run(clean, style: style, refIndex: ref, noteId: note));
      }
    }

    void endParagraph() {
      _tidy(current, stripParens: false);
      if (current.any((r) => r.isWidget || r.text.trim().isNotEmpty)) paragraphs.add(current);
      current = <Run>[];
    }

    void walk(XmlNode node, int style, int? ref) {
      if (node is XmlText) {
        push(node.value, style, ref: ref);
        return;
      }
      if (node is! XmlElement) return;
      final tag = node.tag;
      if (_isSkipped(tag)) return;
      style |= inlineStyle(tag) ?? 0;
      switch (tag) {
        case 'label' || 'colspec' || 'interlinear-arrow':
          return;
        case 'list-item':
          endParagraph();
          for (final c in node.children) {
            walk(c, style, ref);
          }
          endParagraph();
          return;
        // A table in a note is set row by row, its cells divided by a bar:
        // the notes panel lays out paragraphs, not grids.
        case 'row':
          endParagraph();
          var first = true;
          for (final entry in node.childElements.where((e) => e.tag == 'entry')) {
            if (!first) push(' | ', style | RunStyle.muted, ref: ref);
            first = false;
            for (final c in entry.children) {
              walk(c, node.parentElementOrNull?.tag == 'thead' ? style | RunStyle.bold : style, ref);
            }
          }
          endParagraph();
          return;
        case 'superscript' when _reAllDigits.hasMatch(node.innerText.trim()):
          push(superscript(node.innerText), style, ref: ref);
          return;
        case 'p':
          endParagraph();
          final sub = node.getAttribute('subheading') == 'yes' ? RunStyle.bold : 0;
          for (final c in node.children) {
            walk(c, style | sub, ref);
          }
          endParagraph();
          return;
        case 'italic':
          style |= RunStyle.italic;
        case 'bold' || 'p-source':
          style |= RunStyle.bold;
        case 'bold-italic':
          style |= RunStyle.bold | RunStyle.italic;
        case 'small-caps' || 'hashem':
          style |= RunStyle.smallCaps;
        case 'extref':
          final reference = parseReference(node);
          if (reference != null) {
            refs.add(reference);
            ref = refs.length - 1;
          }
          style |= RunStyle.link;
        case 'xref' when node.getAttribute('content-type') == 'subnotes' && (node.getAttribute('rid') ?? '').isNotEmpty:
          // A marker the reader can follow to its iyun, wherever it is set.
          final rid = node.getAttribute('rid')!;
          if (rid != id && !subnotes.contains(rid)) subnotes.add(rid);
          push(collapse(node.innerText), style | RunStyle.marker, ref: ref, note: rid);
          return;
        case 'xref':
          style |= RunStyle.muted;
        case 'img':
          final name = imageFilename(node.getAttribute('src') ?? '');
          if (name.isNotEmpty) push('', style, image: name);
          return;
        case 'numer':
          push('${superscript(node.innerText)}⁄', style, ref: ref);
          return;
        case 'denom':
          push(subscript(node.innerText), style, ref: ref);
          return;
        case 'hebrew':
          final t = node.innerText.trim();
          if (_reDigits.hasMatch(t)) {
            push(t.split('').reversed.join(), style, ref: ref);
            return;
          }
      }
      for (final c in node.children) {
        walk(c, style, ref);
      }
    }

    for (final c in footnote.children) {
      walk(c, 0, null);
    }
    endParagraph();

    final text = collapse(footnote.children
        .where((c) => !(c is XmlElement && c.tag == 'label'))
        .map((c) => c is XmlElement ? c.innerText : (c.value ?? ''))
        .join());
    if (text.isEmpty) continue;
    final label = collapse(footnote.firstNamed('label')?.innerText ?? '').replaceFirst(_reTrailingDot, '');
    final group = footnote.parentElementOrNull;
    notes.add(Note(
      id: id,
      label: label,
      paragraphs: paragraphs,
      text: text,
      isSubnote: group?.tag == 'fn-group' && group?.getAttribute('type') == 'subnotes',
      subnotes: subnotes,
    ));
  }
  return notes;
}

String imageFilename(String src) => src.split('/').last;

const _sup = {'0': '⁰', '1': '¹', '2': '²', '3': '³', '4': '⁴', '5': '⁵', '6': '⁶', '7': '⁷', '8': '⁸', '9': '⁹'};
const _sub = {'0': '₀', '1': '₁', '2': '₂', '3': '₃', '4': '₄', '5': '₅', '6': '₆', '7': '₇', '8': '₈', '9': '₉'};
String superscript(String s) => s.trim().split('').map((c) => _sup[c] ?? c).join();
String subscript(String s) => s.trim().split('').map((c) => _sub[c] ?? c).join();

/// Merges and tidies a paragraph's runs the way the browser's whitespace
/// rules did: collapsed, no space before closing punctuation, trimmed ends.
bool _mostlyHebrew(String text) {
  var hebrew = 0, latin = 0;
  for (final c in text.runes) {
    if (c >= 0x05D0 && c <= 0x05EA) {
      hebrew++;
    } else if ((c | 0x20) >= 0x61 && (c | 0x20) <= 0x7A) {
      latin++;
    }
  }
  return hebrew > latin;
}

void _tidy(List<Run> runs, {required bool stripParens}) {
  // Merge neighbours that share every handle.
  for (var i = runs.length - 1; i > 0; i--) {
    if (runs[i].sameHandles(runs[i - 1])) {
      runs[i - 1].text += runs[i].text;
      runs.removeAt(i);
    }
  }
  for (final r in runs) {
    if (r.isWidget) continue;
    r.text = r.text.replaceAll(_reCollapsible, ' ').replaceAllMapped(_reSpacePunct, (m) => m[1]!).replaceAllMapped(_reOpenThenSpace, (m) => m[1]!);
    if (stripParens) r.text = r.text.replaceAll(_reEmptyParens, '');
  }
  for (var i = 1; i < runs.length; i++) {
    final prev = runs[i - 1];
    final next = runs[i];
    if (prev.isWidget || next.isWidget) continue;
    if (prev.text.endsWith(' ') && (next.text.startsWith(' ') || _reStartsPunct.hasMatch(next.text))) {
      prev.text = prev.text.substring(0, prev.text.length - 1);
    }
    if (_reEndsOpen.hasMatch(prev.text) && next.text.startsWith(' ')) {
      next.text = next.text.substring(1);
    }
  }
  while (runs.isNotEmpty && !runs.first.isWidget && runs.first.text.trimLeft().isEmpty) {
    runs.removeAt(0);
  }
  if (runs.isNotEmpty && !runs.first.isWidget) runs.first.text = runs.first.text.trimLeft();
  while (runs.isNotEmpty && !runs.last.isWidget && runs.last.text.trimRight().isEmpty) {
    runs.removeLast();
  }
  if (runs.isNotEmpty && !runs.last.isWidget) runs.last.text = runs.last.text.trimRight();
  runs.removeWhere((r) => !r.isWidget && r.text.isEmpty);
}

// ── The walk ────────────────────────────────────────────────────────────────

class _Ctx {
  const _Ctx({this.style = 0, this.phrase, this.ref, this.inPhrase = false, this.inRubric = false, this.keepLabels = false});
  final int style;
  final String? phrase;
  final int? ref;
  final bool inPhrase;
  final bool inRubric;

  /// Inside an Insight, whose `<label>` ("Insight A") is its title rather
  /// than a footnote's number.
  final bool keepLabels;

  _Ctx copyWith({int? style, String? phrase, int? ref, bool? inPhrase, bool? inRubric, bool? keepLabels}) => _Ctx(
        style: style ?? this.style,
        phrase: phrase ?? this.phrase,
        ref: ref ?? this.ref,
        inPhrase: inPhrase ?? this.inPhrase,
        inRubric: inRubric ?? this.inRubric,
        keepLabels: keepLabels ?? this.keepLabels,
      );
}

class _Builder {
  _Builder({
    required this.file,
    required this.options,
    required this.refs,
    required this.notesById,
    required this.docType,
    required this.interlinearSiddur,
    this.hebrewEdition = false,
  });

  final String file;
  final RenderOptions options;
  final List<Reference> refs;
  final Map<String, Note> notesById;
  final String docType;
  final bool interlinearSiddur;
  final bool hebrewEdition;

  final blocks = <Block>[];
  Block? _current;

  /// [ctx] as a link to the statement named by [el]'s `target`, when it has
  /// one (see the statement-index pass).
  _Ctx _localLink(XmlElement el, _Ctx ctx) {
    final target = el.getAttribute('target');
    if (target == null) return ctx;
    final label = collapse(el.innerText);
    final last = refs.isEmpty ? null : refs.last;
    // The number and its title share one link.
    if (last != null && last.kind == ReferenceKind.local && last.ids.length == 1 && last.ids.first == target) {
      return ctx.copyWith(style: ctx.style | RunStyle.link, ref: refs.length - 1);
    }
    refs.add(Reference(kind: ReferenceKind.local, label: label, file: file, ids: [target]));
    return ctx.copyWith(style: ctx.style | RunStyle.link, ref: refs.length - 1);
  }
  final _pendingIds = <String>[];
  final _kindStack = <BlockKind>[];

  /// The type of the statement being walked, and whether its first block is
  /// still to come (see [_add]).
  StatementType? _statementType;
  bool _statementHeadPending = false;
  String _unit = '';
  int _hadranParagraphs = 0;

  /// Blocks kept so far of the `<introduction>` being walked.
  int _introBlocks = 0;

  Dir get _bodyDir => options.mode == 'hebrew' || hebrewEdition ? Dir.rtl : Dir.ltr;

  /// Set while walking a part whose language is not the view's: a siddur's
  /// English laws in the Hebrew view.
  Dir? _forceDir;

  Dir _dirFor(BlockKind kind) =>
      _forceDir ??
      switch (kind) {
        BlockKind.introduction || BlockKind.sectionIntro || BlockKind.instructions || BlockKind.hadranEn || BlockKind.toc => Dir.ltr,
        BlockKind.prayer || BlockKind.hadran => Dir.rtl,
        BlockKind.paragraph => _bodyDir,
        _ => Dir.auto,
      };

  void flush() {
    final block = _current;
    _current = null;
    if (block == null) return;
    _tidy(block.runs, stripParens: !options.sourceLinks);
    if (block.isEmpty) {
      // Its ids still name a place: hand them to whatever comes next.
      _pendingIds.insertAll(0, block.ids);
      return;
    }
    _add(block);
  }

  /// Every block goes onto the page through here, so each carries the type of
  /// the statement it is in, and the first to be kept is its head. (Set when
  /// kept rather than when begun: an empty block is dropped by [flush].)
  void _add(Block block) {
    if (block.kind == BlockKind.introduction || block.kind == BlockKind.sectionIntro) {
      block.joined = _introBlocks++ > 0;
      // Set left to right as the English editions' are; a Hebrew edition's
      // intro is Hebrew, and laid out that way its punctuation went to the
      // wrong ends of the lines.
      if (_forceDir == null && block.dir == Dir.ltr && _mostlyHebrew(block.plainText)) block.dir = Dir.rtl;
    }
    if (_statementType != null && !_isHeading(block.kind) && block.kind != BlockKind.chapterBreak) {
      block.statementType ??= _statementType;
      if (_statementHeadPending) {
        block.statementHead = true;
        _statementHeadPending = false;
      }
    }
    blocks.add(block);
  }

  void begin(BlockKind kind, {Dir? dir}) {
    flush();
    _current = Block(kind, dir: dir ?? _dirFor(kind), unitId: _unit);
  }

  Block _ensure() {
    return _current ??= Block(
      _kindStack.isEmpty ? BlockKind.paragraph : _kindStack.last,
      dir: _dirFor(_kindStack.isEmpty ? BlockKind.paragraph : _kindStack.last),
      unitId: _unit,
    );
  }

  void _attachIds(Block block) {
    if (_pendingIds.isEmpty) return;
    block.ids.addAll(_pendingIds);
    _pendingIds.clear();
  }

  void text(String value, _Ctx ctx) {
    if (value.isEmpty) return;
    final block = _ensure();
    _attachIds(block);
    final run = Run(value, style: ctx.style, phraseId: ctx.phrase, refIndex: ctx.ref);
    if (block.runs.isNotEmpty && block.runs.last.sameHandles(run)) {
      block.runs.last.text += value;
    } else {
      block.runs.add(run);
    }
  }

  void widget(Run run) {
    final block = _ensure();
    _attachIds(block);
    block.runs.add(run);
  }

  void children(XmlElement el, _Ctx ctx) {
    for (final c in el.children) {
      walk(c, ctx);
    }
  }

  void container(BlockKind kind, XmlElement el, _Ctx ctx, {Dir? dir}) {
    begin(kind, dir: dir);
    _kindStack.add(kind);
    children(el, ctx);
    _kindStack.removeLast();
    flush();
  }

  bool _holdsBlock(XmlElement el) => el.children.whereType<XmlElement>().any((c) => _blockChildren.contains(c.tag));

  void walk(XmlNode node, _Ctx ctx) {
    if (node is XmlText || node is XmlCDATA) {
      // Pretty-printing whitespace is still a word boundary ("Tur</extref>
      // and"), so it collapses to a space like HTML's — the web reader removed
      // it inside phrases to keep footnote markers tight, which welded words.
      // Markers trim the space before themselves instead (see 'xref').
      final value = (node.value ?? '').replaceAll(whitespace, ' ');
      if (value.isEmpty) return;
      if (value == ' ' && _current == null) return;
      text(value, ctx);
      return;
    }
    if (node is! XmlElement) return;
    final el = node;
    final tag = el.tag;
    final id = el.getAttribute('id');
    if (id != null && id.isNotEmpty && tag != 'xref') _pendingIds.add(id);

    final bold = options.bold;
    final italics = options.italics;

    if (_isSkipped(tag)) return;
    final restyle = inlineStyle(tag);
    if (restyle != null) {
      // Bold here is the publisher's emphasis, as with <bold>.
      final s = bold ? restyle : restyle & ~RunStyle.bold;
      // A rubric or mark set into the line keeps a space either side; a
      // restyled letter or syllable ("A<sc>ni</sc>") stays in its word.
      final spaced = _spacedInline.contains(tag);
      if (!spaced) {
        children(el, ctx.copyWith(style: ctx.style | s));
        return;
      }
      // Isolated, so an English rubric in a Hebrew line keeps its own order
      // ("— In an undertone:", not ":an undertone … — In").
      final styled = ctx.copyWith(style: ctx.style | s);
      final short = collapse(el.innerText);
      if (short.length <= 24 && el.childElements.isEmpty) {
        // A short rubric ("— In an undertone:") is not broken across lines.
        text(' \u2068${short.replaceAll(' ', '\u00a0')}\u2069 ', styled);
        return;
      }
      text(' \u2068', styled);
      children(el, styled);
      text('\u2069 ', styled);
      return;
    }

    switch (tag) {
      case 'fn-group' || 'flower' || 'pgbrk' || 'sources-group':
        return;
      case 'label':
        if (ctx.keepLabels) children(el, ctx.copyWith(style: ctx.style | (bold ? RunStyle.bold : 0)));
        return;
      case 'interlinear-arrow':
        // Meaningful only inside an interlinear cell (see [_cell]).
        return;

      case 'chapter-title':
        container(BlockKind.chapterTitle, el, ctx);
      case 'title':
        final secType = (el.parentElementOrNull?.getAttribute('sec-type') ?? '').trim().toLowerCase();
        final names = _sectionNames[secType];
        if (names == null) {
          container(BlockKind.sectionTitle, el, ctx);
          return;
        }
        begin(BlockKind.sectionTitle, dir: options.mode == 'translation' ? Dir.ltr : Dir.rtl);
        _current!.segment = names.$2 == 'Gemara' ? 'gemara' : 'mishnah';
        if (options.mode != 'translation') text(names.$1, ctx);
        if (options.mode == 'interlinear') text('  ', ctx);
        if (options.mode != 'hebrew') text(names.$2, ctx.copyWith(style: options.mode == 'translation' ? 0 : RunStyle.muted | RunStyle.smaller));
        flush();
      case 'statement-index':
        container(BlockKind.toc, el, ctx);
      case 'statement-title':
        children(el, _localLink(el, ctx));
        text('  ', ctx);
      case 'h1-title':
        container(el.firstNamed('translation') != null ? BlockKind.subtitleEn : BlockKind.subtitle, el, ctx);
      case 'h2-title':
        container(BlockKind.h2Title, el, ctx);
      case 'h3-title':
        container(BlockKind.count, el, ctx);
      case 'h4-title' || 'h5-title' || 'h6-title':
        container(BlockKind.subtitle, el, ctx);

      case 'statement-nbr':
        if (el.getAttribute('index') == 'true') {
          text(' ', ctx);
          children(el, _localLink(el, ctx.copyWith(style: ctx.style | RunStyle.bold)));
          text(' ', ctx);
          return;
        }
        final number = collapse(el.innerText);
        if (number.isEmpty) return;
        final ids = [..._pendingIds];
        _pendingIds.clear();
        begin(BlockKind.chapterBreak);
        flush();
        _pendingIds.addAll(ids);
        begin(_kindStack.isEmpty ? BlockKind.paragraph : _kindStack.last);
        text('\u2068$number\u2069 ', ctx.copyWith(style: RunStyle.bold | RunStyle.lead));

      case 'p':
        var kind = _kindStack.isEmpty ? BlockKind.paragraph : _kindStack.last;
        if (kind == BlockKind.hadran) {
          kind = _hadranParagraphs++ == 0 ? BlockKind.hadran : BlockKind.hadranEn;
        }
        container(kind, el, ctx);

      case 'introduction':
        if (!options.showIntros) {
          _pendingIds.remove(id);
          return;
        }
        if (collapse(el.innerText).isEmpty) return;
        final saved = _introBlocks;
        _introBlocks = 0;
        container(el.getAttribute('chapter') == 'true' ? BlockKind.sectionIntro : BlockKind.introduction, el, ctx);
        _introBlocks = saved;

      case 'statement' || 'orig-statement' || 'section' || 'orig-section' || 'intro-section':
        flush();
        final saved = _unit;
        final (savedType, savedHead) = (_statementType, _statementHeadPending);
        if (id != null && id.contains('-st-')) _unit = id;
        if (tag == 'statement') {
          _statementType = StatementType.parse(el.getAttribute('type'));
          _statementHeadPending = _statementType != null;
        }
        children(el, ctx);
        flush();
        _unit = saved;
        _statementType = savedType;
        _statementHeadPending = savedHead;

      case 'phrase' || 'orig-phrase':
        if (interlinearSiddur && el.firstNamed('interlinear') != null) {
          widget(_cell(el, id));
          text(' ', ctx);
          return;
        }
        final inner = ctx.copyWith(phrase: id, inPhrase: true);
        for (final c in el.children) {
          walk(c, inner);
          if (options.mode == 'interlinear' && c is XmlElement && c.tag == 'original') text(' ', inner);
        }
        if (options.mode == 'hebrew' || interlinearSiddur) text(' ', ctx);

      case 'italic':
        children(el, italics ? ctx.copyWith(style: ctx.style | RunStyle.italic) : ctx);
      case 'bold' || 'p-source' || 'first-words':
        children(el, bold ? ctx.copyWith(style: ctx.style | RunStyle.bold) : ctx);
      case 'bold-italic':
        var s = ctx.style;
        if (bold) s |= RunStyle.bold;
        if (italics) s |= RunStyle.italic;
        children(el, ctx.copyWith(style: s));
      case 'small-caps' || 'hashem':
        children(el, ctx.copyWith(style: ctx.style | RunStyle.smallCaps));
      case 'small-caps-italic':
        children(el, ctx.copyWith(style: ctx.style | RunStyle.smallCaps | (italics ? RunStyle.italic : 0)));
      case 'frac':
        children(el, ctx);
      case 'numer':
        text('${superscript(el.innerText)}⁄', ctx);
      case 'denom':
        text(subscript(el.innerText), ctx);
      case 'drop-cap':
        children(el, ctx);
      case 'ts':
        children(el, ctx.copyWith(style: ctx.style | RunStyle.muted));

      case 'inline-notes':
        final cited = (el.getAttribute('notes') ?? '').split(' ').map((i) => notesById[i]).whereType<Note>().toList();
        if (cited.isEmpty) return;
        flush();
        _add(Block(BlockKind.inlineNotes, dir: Dir.ltr, unitId: _unit)..notes = cited);

      case 'xref':
        if (!options.footnotes) return;
        final rid = el.getAttribute('rid');
        var label = collapse(el.innerText).replaceAll(_reBrackets, '');
        // A marker set in the Hebrew is stored with its digits right to left
        // ("[52]" for note 25).
        if (el.firstNamed('hebrew') != null && _reDigits.hasMatch(label)) label = label.split('').reversed.join();
        final block = _ensure();
        _attachIds(block);
        // A marker hugs the word it annotates, whatever whitespace (and
        // however many runs of it) the markup left in between.
        while (block.runs.isNotEmpty && !block.runs.last.isWidget) {
          final last = block.runs.last;
          last.text = last.text.trimRight();
          if (last.text.isNotEmpty) break;
          block.runs.removeLast();
        }
        block.runs.add(Run(superscript(label.isEmpty ? '*' : label), style: RunStyle.marker, noteId: rid, phraseId: ctx.phrase));

      case 'extref' when ctx.style & RunStyle.original != 0:
        // A citation around words of the Hebrew (a Mishnah quoted in the
        // Gemara) is linked from the English; the Hebrew stays plain.
        children(el, ctx);
      case 'extref':
        final inRubric = ctx.inRubric;
        if ((el.getAttribute('uri') ?? '').isEmpty) {
          if (inRubric) children(el, ctx);
          return;
        }
        if (!options.sourceLinks) {
          if (inRubric) children(el, ctx);
          return;
        }
        final reference = parseReference(el);
        if (reference == null) {
          children(el, ctx.copyWith(style: ctx.style | RunStyle.link));
          return;
        }
        refs.add(reference);
        children(el, ctx.copyWith(style: ctx.style | RunStyle.link, ref: refs.length - 1));

      case 'original':
        final strong = bold && options.mode == 'interlinear' ? RunStyle.bold : 0;
        // Set into a left-to-right line (interlinear), the Hebrew is isolated
        // right to left, so a bracket or quote at either end of it goes with
        // the Hebrew and is mirrored as Hebrew. Left to the line, the one
        // at its start was drawn at its far end, facing the wrong way. The
        // isolates are runs of their own, outside the words, so nothing that
        // reads the Hebrew's words (read-along, Learn) sees them.
        final isolate = options.mode == 'interlinear' && !hebrewEdition;
        if (isolate) text('\u2067', ctx);
        children(el, ctx.copyWith(style: ctx.style | RunStyle.original | strong));
        if (isolate) text('\u2069', ctx);
      case 'orig-source':
        if (!options.sourceLinks && _reLoneParen.hasMatch(collapse(el.innerText))) return;
        children(el, ctx);
      case 'hebrew':
        final t = el.innerText.trim();
        if (_reDigits.hasMatch(t)) {
          text(t.split('').reversed.join(), ctx);
        } else {
          children(el, ctx);
        }
      case 'punctuation' || 'translation':
        children(el, ctx);

      case 'fig':
        flush();
        begin(BlockKind.figure);
        children(el, ctx);
        flush();
      case 'img':
        final name = imageFilename(el.getAttribute('src') ?? '');
        if (name.isNotEmpty) widget(Run('', image: name));

      case 'hadran':
        _hadranParagraphs = 0;
        container(BlockKind.hadran, el, ctx);
      case 'instructions':
        container(BlockKind.instructions, el, ctx.copyWith(inRubric: true));
      case 'orig-statement-para':
        container(BlockKind.prayer, el, ctx);

      // ── The siddur ──
      case 'cong-response':
        final rubric = ctx.copyWith(style: ctx.style | RunStyle.muted | RunStyle.smaller);
        if (interlinearSiddur && el.childElements.any((c) => c.tag == 'interlinear')) {
          for (final c in el.childElements.where((c) => c.tag == 'instructions-inline')) {
            text(' \u2068${collapse(c.innerText).replaceAll(' ', '\u00a0')}\u2069 ', rubric);
          }
          widget(_cell(el, null));
          text(' ', ctx);
          return;
        }
        text(' ', ctx);
        children(el, ctx.copyWith(style: ctx.style | RunStyle.muted));
        text(' ', ctx);
      case 'orig-statement-title':
        container(BlockKind.subtitle, el, ctx);
      case 'instructions-on' || 'special-reading' || 'haftarah-marker':
        container(BlockKind.instructions, el, ctx.copyWith(inRubric: true));
      case 'verse-nbr':
        final n = collapse(el.innerText);
        if (n.isNotEmpty) text(' \u2068$n\u2069 ', ctx.copyWith(style: RunStyle.bold | RunStyle.muted | RunStyle.smaller));

      // ── The Chumash ──
      case 'chapter-nbr' || 'orig-chapter-nbr':
        final n = collapse(el.innerText);
        if (n.isEmpty) return;
        final latin = tag == 'chapter-nbr';
        text('\u2068$n\u2069 ', ctx.copyWith(style: latin ? RunStyle.lead | RunStyle.larger : RunStyle.bold | RunStyle.larger));
      case 'side-heading':
        // Printed in the margin beside its verse; here, a line over it. A
        // chapter number already begun waits below the heading.
        final carry = _current;
        final number = carry != null && carry.runs.every((r) => r.style & (RunStyle.lead | RunStyle.larger) != 0 || r.text.trim().isEmpty);
        if (number) _current = null;
        container(BlockKind.sideHeading, el, ctx, dir: Dir.ltr);
        if (number) _current = carry;
      case 'tran-source' || 'eop-annotation':
        container(BlockKind.count, el, ctx);
      case 'chazak':
        container(BlockKind.h2Title, el, ctx);

      // ── Shared ──
      case 'dialogue' || 'br':
        // A new speaker, or a forced line: a new paragraph of the same kind.
        flush();
        children(el, ctx);
      case 'superscript':
        final t = el.innerText.trim();
        if (_reAllDigits.hasMatch(t)) {
          text(superscript(t), ctx);
        } else {
          children(el, ctx.copyWith(style: ctx.style | RunStyle.smaller));
        }
      case 'epigraph':
        flush();
        children(el, ctx);
        flush();
      case 'original-verse':
        container(BlockKind.epigraph, el, ctx.copyWith(style: ctx.style | RunStyle.original), dir: Dir.rtl);
      case 'translation-verse':
        if (options.mode == 'hebrew') return;
        container(BlockKind.epigraph, el, ctx, dir: Dir.ltr);
      case 'insight-group':
        flush();
        children(el, ctx);
        flush();
      case 'insight':
        container(BlockKind.insight, el, ctx.copyWith(keepLabels: true), dir: Dir.ltr);
      case 'schedule-day' || 'orig-schedule-day':
        container(BlockKind.h2Title, el, ctx);
      case 'schedule-calendar' || 'orig-schedule-calendar':
        container(BlockKind.boxed, el, ctx);
      case 'notes':
        // Paragraphs here are divided by U+2029, not by elements; make each
        // a break the walk knows.
        if (collapse(el.innerText).isEmpty && el.firstNamed('table') == null) return;
        for (final t in el.descendants.whereType<XmlText>().where((t) => t.value.contains('\u2029')).toList()) {
          final parts = t.value.split('\u2029');
          final parent = t.parent!;
          final at = parent.children.indexOf(t);
          parent.children.replaceRange(at, at + 1, [
            for (var i = 0; i < parts.length; i++) ...[if (i > 0) XmlElement.tag('br'), XmlText(parts[i])],
          ]);
        }
        flush();
        _kindStack.add(BlockKind.insight);
        children(el, ctx);
        _kindStack.removeLast();
        flush();
      case 'law-group':
        flush();
        final saved = _forceDir;
        _forceDir = Dir.auto;
        children(el, ctx);
        flush();
        _forceDir = saved;
      case 'list':
        flush();
        children(el, ctx);
        flush();
      case 'list-item':
        container(_kindStack.isEmpty ? BlockKind.paragraph : _kindStack.last, el, ctx);

      // ── Tables ──
      case 'table':
        if (el.firstNamed('tgroup') != null) {
          _table(el, ctx);
        } else {
          _default(el, ctx);
        }
      case 'tgroup' || 'thead' || 'tbody' || 'row':
        // Reached only for a table part outside a CALS table.
        _default(el, ctx);
      case 'colspec':
        return;

      // ── An index ── (a table's `entry` is a cell, read by [_table])
      case 'entry' when el.parentElementOrNull?.tag == 'row':
        _default(el, ctx);
      case 'entry':
        container(BlockKind.indexEntry, el, ctx, dir: Dir.ltr);
      case 'term':
        final head = el.parentElementOrNull?.tag == 'entry';
        children(el, head && bold ? ctx.copyWith(style: ctx.style | RunStyle.bold) : ctx);
        text(' ', ctx);
      case 'locators':
        text('  ', ctx);
        var first = true;
        for (final c in el.children) {
          if (c is XmlElement && c.tag == 'locator') {
            if (!first) text(', ', ctx);
            first = false;
            children(c, ctx);
          } else {
            walk(c, ctx);
          }
        }
      case 'locator':
        children(el, ctx);
      case 'subentries':
        flush();
        children(el, ctx);
        flush();
      case 'subentry':
        container(BlockKind.indexSub, el, ctx, dir: Dir.ltr);
      case 'note':
        container(BlockKind.aside, el, ctx, dir: Dir.ltr);

      default:
        _default(el, ctx);
    }
  }

  void _default(XmlElement el, _Ctx ctx) {
    if (_holdsBlock(el)) {
      flush();
      children(el, ctx);
      flush();
    } else {
      children(el, ctx);
    }
  }

  /// A CALS table (`tgroup` > `thead`/`tbody` > `row` > `entry`) as one
  /// block, each cell rendered as a paragraph of its own and then lifted in.
  void _table(XmlElement table, _Ctx ctx) {
    flush();
    final ids = [..._pendingIds];
    _pendingIds.clear();
    final rows = <List<List<Run>>>[];
    var header = 0;
    void emitTable() {
      if (rows.isEmpty) return;
      _add(Block(BlockKind.table, unitId: _unit)
        ..rows = [...rows]
        ..headerRows = header
        ..ids.addAll(ids));
      ids.clear();
      rows.clear();
      header = 0;
    }

    for (final row in table.descendants.whereType<XmlElement>().where((e) => e.tag == 'row')) {
      final entries = row.childElements.where((e) => e.tag == 'entry').toList();
      // A cell spanning the whole width ("IF THE FIRST DAY OF SUCCOS FALLS
      // ON THURSDAY") is the grid's caption: set over it, not squeezed into
      // its first column.
      if (entries.length == 1 && entries.first.getAttribute('namest') != null && entries.first.getAttribute('namest') != entries.first.getAttribute('nameend')) {
        emitTable();
        container(BlockKind.count, entries.first, ctx);
        continue;
      }
      final cells = <List<Run>>[];
      // A cell is laid out as blocks and lifted into the table; the
      // statement's head is the table, not a cell that is taken away again.
      final headPending = _statementHeadPending;
      for (final entry in entries) {
        final start = blocks.length;
        _kindStack.add(BlockKind.paragraph);
        children(entry, ctx);
        _kindStack.removeLast();
        flush();
        final runs = <Run>[];
        for (final b in blocks.sublist(start)) {
          if (runs.isNotEmpty) runs.add(Run(' '));
          runs.addAll(b.runs);
          ids.addAll(b.ids);
        }
        blocks.removeRange(start, blocks.length);
        cells.add(runs);
      }
      _statementHeadPending = headPending;
      if (cells.every((c) => c.isEmpty)) continue;
      if (row.parentElementOrNull?.tag == 'thead' && header == rows.length) header++;
      rows.add(cells);
    }
    ids.addAll(_pendingIds);
    _pendingIds.clear();
    emitTable();
    _pendingIds.addAll(ids);
  }

  /// One cell of the interlinear siddur, gathered from its three parts.
  Run _cell(XmlElement phrase, String? id) {
    final hebrew = StringBuffer();
    var gloss = '';
    var arrow = '';
    for (final c in phrase.children) {
      if (c is XmlElement && c.tag == 'interlinear') {
        gloss = collapse(c.innerText);
      } else if (c is XmlElement && c.tag == 'interlinear-arrow') {
        final t = c.innerText;
        arrow = t.contains('«') || t.contains('»') ? '«' : '‹';
      } else if (c is XmlElement && c.tag == 'extref' && isSeparator(c)) {
        continue;
      } else if (c is XmlElement && (c.tag == 'xref' || c.tag == 'instructions-inline' || _isSkipped(c.tag))) {
        continue;
      } else if (c is XmlElement && _cellWords.contains(c.tag)) {
        // A number or mark beside the word, not part of it.
        hebrew.write(' ${c.innerText} ');
      } else {
        hebrew.write(c is XmlElement ? c.innerText : (c.value ?? ''));
      }
    }
    return Run('', phraseId: id, cell: InterlinearCell(collapse(hebrew.toString()), gloss, arrow));
  }
}

/// Children of an interlinear phrase that stand apart from its word.
const _cellWords = {'verse-nbr', 'aliya', 'aliyah', 'chazzan-mark', 'hebrew-smallest', 'orig-above'};
