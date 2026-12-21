import '../core/references.dart';

/// Style flags for a run of text. Bits, so a run is cheap to compare and merge.
abstract final class RunStyle {
  static const bold = 1;
  static const italic = 2;
  static const smallCaps = 4;
  static const original = 8; // the quoted Hebrew text
  static const muted = 16;
  static const marker = 32; // a footnote marker
  static const link = 64; // a citation
  static const lead = 128; // a se'if number opening a statement
  static const larger = 256;
  static const smaller = 512;
}

/// One cell of the interlinear siddur: a Hebrew word, its English underneath,
/// and an arrow on to the next.
class InterlinearCell {
  InterlinearCell(this.hebrew, this.gloss, this.arrow);
  final String hebrew;
  final String gloss;
  final String arrow;
}

/// A run of text sharing one style and one set of handles.
class Run {
  Run(this.text, {this.style = 0, this.phraseId, this.refIndex, this.noteId, this.image, this.cell});

  String text;
  final int style;

  /// The tappable segment this run belongs to.
  final String? phraseId;

  /// Index into the section's reference list, when this is a citation.
  final int? refIndex;

  /// The footnote this marker cites.
  final String? noteId;

  /// A diagram: the filename of another file of the volume.
  final String? image;

  final InterlinearCell? cell;

  bool get isWidget => image != null || cell != null;

  bool sameHandles(Run other) =>
      style == other.style &&
      phraseId == other.phraseId &&
      refIndex == other.refIndex &&
      noteId == other.noteId &&
      !isWidget &&
      !other.isWidget;
}

enum BlockKind {
  paragraph,
  introduction,
  sectionIntro,
  chapterTitle,
  sectionTitle,
  subtitle,
  subtitleEn,
  h2Title,
  count,
  chapterBreak,
  toc,
  instructions,
  prayer,
  hadran,
  hadranEn,
  inlineNotes,
  figure,
  parallel,

  /// A verse set at the head of a chapter: the Hebrew, then its translation.
  epigraph,

  /// A boxed essay after the text ("Insight A: …").
  insight,

  /// Small print set off from the text: an index note, a closing count.
  aside,

  /// A shaded, centered panel: a learning schedule's calendar.
  boxed,

  /// A Chumash heading set in the margin beside its verse.
  sideHeading,

  /// A grid; its cells are in [Block.rows].
  table,

  /// An index's headword and its page links; [indexSub] is one of its
  /// subentries, set in under it.
  indexEntry,
  indexSub,
}

enum Dir { ltr, rtl, auto }

/// A paragraph-level unit of a section. The reader's list is a flat list of
/// these across every loaded section, so Flutter lays out only what is on
/// screen — no placeholders of guessed height, no jumps when one is measured.
class Block {
  Block(this.kind, {this.dir = Dir.auto, this.unitId = ''});

  final BlockKind kind;
  Dir dir;
  final String unitId;
  final List<Run> runs = [];

  /// Every element id whose content starts in this block.
  final List<String> ids = [];

  /// The Talmud's own reading of the passage this block belongs to, from the
  /// enclosing `<statement type=…>`. Null outside a typed statement —
  /// including a statement `continued` from the previous amud, which the
  /// publisher leaves untyped (and its own app leaves uncoloured).
  StatementType? statementType;

  /// Whether this is the first block of its statement: where its type label
  /// goes, and where one statement's band parts from the last.
  bool statementHead = false;

  /// For an intro: a further paragraph of the intro before it, drawn close
  /// under it as one passage rather than as a new intro.
  bool joined = false;

  /// For a [BlockKind.sectionTitle] that opens a Mishnah or a Gemara of the
  /// Talmud (`mishnah` or `gemara`): drawn as the segment's grand opening
  /// rather than as an ordinary heading. Null for any other heading.
  String? segment;

  /// For [BlockKind.inlineNotes]: the notes printed under the passage.
  List<Note> notes = const [];

  /// For [BlockKind.parallel]: the two sides of one passage.
  List<Block> hebrew = const [];
  List<Block> english = const [];

  /// For [BlockKind.table]: rows of cells, each cell a run list. The first
  /// [headerRows] rows are the table's head.
  List<List<List<Run>>> rows = const [];
  int headerRows = 0;

  String get plainText => runs.map((r) => r.text).join();
  bool get isEmpty =>
      kind != BlockKind.parallel &&
      kind != BlockKind.inlineNotes &&
      kind != BlockKind.chapterBreak &&
      (kind != BlockKind.table || rows.isEmpty) &&
      runs.every((r) => !r.isWidget && r.text.trim().isEmpty);
}

/// The kinds of statement the publisher tags the Gemara's give-and-take with,
/// in the order its settings list them. These five are the only values of
/// `<statement type>` in the corpus.
enum StatementType {
  statement,
  question,
  answer,
  inquiry,
  proof;

  static StatementType? parse(String? name) {
    for (final t in values) {
      if (t.name == name) return t;
    }
    return null;
  }
}

/// One `<statement>` of a Talmud section, for the sugya outline and for the
/// traditional page's shading. Captured before the view strips a language, so
/// the Hebrew view's outline still has the English to quote.
class StatementInfo {
  StatementInfo({required this.id, required this.type, required this.preview, this.continued = false, this.newSugya = false, this.phrases = const []});
  final String id;
  final StatementType? type;

  /// Its first words: the English (the translation) when there is one, the
  /// original otherwise.
  final String preview;

  /// Carried over from the previous amud; untyped in the data.
  final bool continued;

  /// The publisher's own mark that a new sugya begins here.
  final bool newSugya;

  /// The ids of its phrases, which the Vilna page's `rid`s point to.
  final List<String> phrases;
}

/// A footnote, ready to draw in the notes panel or under its passage.
class Note {
  Note({required this.id, required this.label, required this.paragraphs, required this.text, this.isSubnote = false, this.subnotes = const []});
  final String id;
  final String label;

  /// An iyun (a Mishnah's deeper note) or a textual variant (the
  /// Yerushalmi's): a note of the `subnotes` group, cited from inside
  /// another note rather than from the text.
  final bool isSubnote;

  /// The subnotes this note cites, in the order it cites them.
  final List<String> subnotes;

  /// Each paragraph is a list of runs; citations index into the section's refs.
  final List<List<Run>> paragraphs;
  final String text;
}

/// Both sides of a tapped segment, for the translation card.
class PhrasePair {
  PhrasePair(this.original, this.translation);
  final List<Run> original;
  final List<Run> translation;
}

/// One rendered file of a volume.
class SectionDoc {
  SectionDoc({
    required this.file,
    required this.docType,
    required this.subType,
    required this.blocks,
    required this.notes,
    required this.refs,
    required this.pairs,
    this.statements = const [],
  }) {
    for (var i = 0; i < blocks.length; i++) {
      final b = blocks[i];
      void index(Block x) {
        for (final id in x.ids) {
          idIndex.putIfAbsent(id, () => i);
        }
        for (final r in x.runs) {
          if (r.noteId != null) noteIndex.putIfAbsent(r.noteId!, () => i);
          if (r.phraseId != null && !phraseIndex.containsKey(r.phraseId)) {
            phraseIndex[r.phraseId!] = i;
            phraseOrder.add(r.phraseId!);
          }
        }
      }

      index(b);
      for (final x in [...b.hebrew, ...b.english]) {
        index(x);
      }
    }
  }

  final String file;
  final String docType;
  final String subType;
  final List<Block> blocks;
  final List<Note> notes;
  final List<Reference> refs;
  final Map<String, PhrasePair> pairs;

  /// The section's statements in reading order; empty outside the Talmud.
  final List<StatementInfo> statements;

  /// Phrase id → the type of the statement it is in, for the Vilna page.
  late final Map<String, StatementType> statementTypeOfPhrase = {
    for (final st in statements)
      if (st.type != null)
        for (final p in st.phrases) p: st.type!,
  };

  final Map<String, int> idIndex = {};

  /// Footnote id -> the block that first cites it. Notes are drawn apart from
  /// the body, so a jump to one (a search hit in a footnote) lands where it
  /// is cited.
  final Map<String, int> noteIndex = {};

  /// The block an id lands on: its own element, or the citation of a note.
  int? blockOf(String id) => idIndex[id] ?? noteIndex[id];
  final Map<String, int> phraseIndex = {};
  final List<String> phraseOrder = [];

  bool get isTalmud => docType == 'translation';
  bool get isSiddur => docType == 'siddur';
  bool get isInterlinearSiddur => isSiddur && subType == 'interlinear';

  Note? note(String id) {
    for (final n in notes) {
      if (n.id == id) return n;
    }
    return null;
  }
}

/// What the renderer is asked to draw. Value-comparable so a section is only
/// re-rendered when something that changes its output does.
class RenderOptions {
  const RenderOptions({
    required this.mode,
    this.italics = true,
    this.bold = true,
    this.footnotes = true,
    this.inlineNotes = true,
    this.sourceLinks = true,
    this.translationSeparator = true,
    this.showIntros = true,
  });

  /// One of hebrew / translation / both / interlinear.
  final String mode;
  final bool italics, bold, footnotes, inlineNotes, sourceLinks, translationSeparator, showIntros;

  @override
  bool operator ==(Object other) =>
      other is RenderOptions &&
      other.mode == mode &&
      other.italics == italics &&
      other.bold == bold &&
      other.footnotes == footnotes &&
      other.inlineNotes == inlineNotes &&
      other.sourceLinks == sourceLinks &&
      other.translationSeparator == translationSeparator &&
      other.showIntros == showIntros;

  @override
  int get hashCode => Object.hash(mode, italics, bold, footnotes, inlineNotes, sourceLinks, translationSeparator, showIntros);

  RenderOptions withMode(String m) => RenderOptions(
        mode: m,
        italics: italics,
        bold: bold,
        footnotes: footnotes,
        inlineNotes: inlineNotes,
        sourceLinks: sourceLinks,
        translationSeparator: translationSeparator,
        showIntros: showIntros,
      );
}
