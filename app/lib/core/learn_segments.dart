import '../render/model.dart';
import '../render/tzuras_hadaf.dart';
import 'learn_client.dart';
import 'learn_text.dart';

/// What Learn mode sends for analysis, taken from a rendered section or a
/// Vilna page, and how drawn words find their place in it. Pure (no
/// Flutter), so tool/learn_corpus_check.dart can measure it on real text.

final _sectionSegments = Expando<List<LearnSegment>>();

String _plain(List<Run> runs) =>
    runs.where((r) => r.style & RunStyle.marker == 0 && !r.isWidget).map((r) => r.text).join().replaceAll(RegExp(r'\s+'), ' ').trim();

/// One segment per phrase of a rendered section that has Hebrew: its tokens,
/// and its published English (sent so a gloss fits the sentence; never kept
/// by the server).
///
/// From the section's phrase pairs, which are captured from the file before
/// the view strips anything, and not from the rendered blocks: the segments
/// (and so the shared cache's key) must not depend on a reader's settings —
/// introductions shown or not, footnotes on or off — or two readers of the
/// same daf would each pay for their own analysis of it.
List<LearnSegment> sectionSegments(SectionDoc doc) => _sectionSegments[doc] ??= [
      for (final MapEntry(key: id, value: pair) in doc.pairs.entries)
        if (tokenize(_plain(pair.original)) case final tokens when tokens.any((t) => wordForm(t).isNotEmpty))
          LearnSegment(id, tokens, _plain(pair.translation)),
    ];

final _dafSegments = Expando<List<LearnSegment>>();

/// The Vilna page's segments: each Gemara phrase's printed words (`<w>`,
/// those with a box), as tokens in the page's own order, so a gloss's index
/// is the index of a word whose position on the page is known. The English
/// is the elucidation's phrase the page points to (`rid`).
List<LearnSegment> dafSegments(DafLayout layout, Map<String, PhrasePair> pairs) => _dafSegments[layout] ??= [
      for (final p in layout.phrases)
        if (p.words.isNotEmpty)
          LearnSegment(p.id, [for (final w in p.words) layout.words[w]?.text ?? ''], _plain(pairs[p.rid]?.translation ?? const [])),
    ];

/// Whether a block is drawn word by word in Learn mode: one with the
/// publisher's Hebrew phrases in it.
bool learnable(Block block) =>
    (block.kind == BlockKind.paragraph || block.kind == BlockKind.prayer || block.kind == BlockKind.epigraph) &&
    block.runs.any((r) => r.phraseId != null && r.style & RunStyle.original != 0);

/// Matches the tokens drawn in one block to the indices of the phrase's
/// tokens, by counting form.
///
/// A phrase is almost always inside one block and the two lists are then the
/// same; when a phrase is split across blocks, each part finds its place in
/// order. A token that cannot be placed gets no gloss — never another word's.
List<int> alignTokens(List<String> drawn, List<LearnWord> phrase) {
  final out = <int>[];
  var cursor = 0;
  for (final token in drawn) {
    final form = wordForm(token);
    var found = -1;
    for (var j = cursor; j < phrase.length && j < cursor + 8; j++) {
      if (phrase[j].text == token || (form.isNotEmpty && phrase[j].form == form)) {
        found = j;
        break;
      }
    }
    out.add(found);
    if (found >= 0) cursor = found + 1;
  }
  return out;
}

