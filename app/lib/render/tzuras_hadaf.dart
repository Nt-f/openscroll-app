import 'package:xml/xml.dart';

import '../core/xml_utils.dart';

/// Every Vilna page ArtScroll ships is typeset on the same sheet (A3, in PDF
/// points). Knowing it up front lets a daf that has not loaded yet hold
/// exactly the room it will take, so nothing below it moves when it arrives.
const vilnaPageWidth = 841.68;
const vilnaPageHeight = 1190.88;

/// The Yerushalmi's Vilna pages are a smaller sheet: 612 × 855.36 pt.
const yerushalmiPageWidth = 612.0;
const yerushalmiPageHeight = 855.36;

/// The printed page's proportions for a daf file, known before it loads, so
/// its placeholder is the size the page will be.
double dafAspect(String filename) =>
    filename.startsWith('tal-yer-') ? yerushalmiPageWidth / yerushalmiPageHeight : vilnaPageWidth / vilnaPageHeight;

/// A rectangle on the printed page, in PDF points from the top-left.
class PageRect {
  PageRect(this.top, this.right, this.bottom, this.left);
  final double top, right, bottom, left;
}

/// One phrase of the traditional page: where it is printed, which phrase of
/// the elucidated translation (`rid`) it corresponds to, and which comments
/// (Rashi, Tosafos…) the publisher marks as written on its words, and which
/// margin notes (Mesoras HaShas, Ein Mishpat…) its markers point to.
class PagePhrase {
  PagePhrase(this.id, this.rid, this.rects, [this.comments = const [], this.notes = const [], this.words = const [], this.text = '']);
  final String id;

  /// The printed Hebrew of the phrase, its words only (no margin markers):
  /// what a screen reader says for it, and what the whole-amud panel shows
  /// where the elucidation has no Hebrew of its own. Taken from every `<w>`,
  /// not only those [PageWord] keeps, so a word without a box still reads.
  final String text;
  final String rid;
  final List<PageRect> rects;

  /// Ids of [PageComment]s on these words, in the order they are marked.
  final List<String> comments;

  /// Ids of [PageNote]s whose markers stand in these words, in page order.
  final List<String> notes;

  /// Ids of the [PageWord]s the phrase is printed in, in reading order.
  final List<String> words;
}

/// One printed word of the Gemara: what bookmarks, notes and highlights made
/// on the Vilna page are anchored to (`…-talmud-w347`).
class PageWord {
  PageWord(this.id, this.text, this.rects);
  final String id;
  final String text;
  final List<PageRect> rects;
}

/// One comment printed around the Gemara: its kind (`rashi`, `tosefos`,
/// `rach`…), where each of its lines sits, and its dibur hamaschil.
class PageComment {
  PageComment(this.id, this.kind, this.rects, this.startingWords);
  final String id;
  final String kind;
  final List<PageRect> rects;
  final String startingWords;
}

/// One entry of the marginal apparatus: Mesoras HaShas, Ein Mishpat, Torah
/// Ohr, Gilyon HaShas and the rest a Vilna page prints down its sides.
///
/// Kept apart from [PageComment] because it is a different kind of thing: a
/// comment is a body of text that is read, a note is a *reference* — where
/// else this appears in Shas, which verse is quoted, which halachah in the
/// Rambam. Short, and worth having to hand when a phrase is tapped, which is
/// why notes go in the tooltip while comments are lit on the page.
class PageNote {
  PageNote(this.id, this.kind, this.label, this.text, this.rects);
  final String id;

  /// The note group's `content-type`: `MesoresHashas`, `EinMishpat`… See
  /// [apparatusName] for what is shown.
  final String kind;

  /// The printed sign — "א)", "1." — that ties it to its marker in the text.
  final String label;

  /// The note without its sign.
  final String text;
  final List<PageRect> rects;
}

/// Everything tappable on a daf, and how its parts are linked.
class DafLayout {
  DafLayout(this.phrases, this.comments, this.citedBy, [this.notes = const {}, this.words = const {}]);
  final List<PagePhrase> phrases;
  final Map<String, PageComment> comments;

  /// Comment id → the ids of the Gemara phrases that mark it.
  final Map<String, List<String>> citedBy;

  /// The margin notes, for a phrase's [PagePhrase.notes] to resolve against.
  final Map<String, PageNote> notes;

  /// The Gemara's words by id, in reading order (a map literal keeps it).
  final Map<String, PageWord> words;

  /// The phrase a word is printed in.
  PagePhrase? phraseOfWord(String wordId) {
    for (final p in phrases) {
      if (p.words.contains(wordId)) return p;
    }
    return null;
  }

  /// The commentaries the Gemara links to on this daf, by kind, in the order
  /// the page's file lists them. Only linked ones: a commentary no phrase
  /// marks (Rabbeinu Chananel, mostly) is never lit, so there is nothing to
  /// switch.
  List<String> get commentKinds => {
        for (final c in comments.values)
          if (citedBy[c.id]?.isNotEmpty ?? false) c.kind,
      }.toList();

  /// The margin's apparatus that some phrase's marker points into.
  List<String> get noteKinds {
    final cited = {for (final p in phrases) ...p.notes};
    return {
      for (final n in notes.values)
        if (cited.contains(n.id)) n.kind,
    }.toList();
  }

  /// [phrase]'s comments that [filter] lets light.
  List<String> commentsOn(PagePhrase phrase, DafFilter filter) => [
        for (final id in phrase.comments)
          if (comments[id] case final c? when filter.comment(c.kind)) id,
      ];

  /// [phrase]'s margin notes that [filter] lets show.
  List<PageNote> notesOn(PagePhrase phrase, DafFilter filter) => [
        for (final id in phrase.notes)
          if (notes[id] case final n? when filter.note(n.kind)) n,
      ];

  static final empty = DafLayout(const [], const {}, const {});
}

/// Which of the page's commentaries and margin notes the reader wants in the
/// interactive layer: lit on a tap, listed in the popover. The printed ink is
/// the PDF's and stays whatever this says; the publisher's app works the same
/// way (its `vilna_highlight_commentaries` / `vilna_highlight_annotations`).
class DafFilter {
  const DafFilter({this.lightComments = true, this.showNotes = true, this.hiddenComments = const {}, this.hiddenNotes = const {}});
  final bool lightComments, showNotes;

  /// Kinds switched off, rather than on: a kind the reader has never seen (a
  /// tractate's one-off commentary) then starts on, as everything did before.
  final Set<String> hiddenComments, hiddenNotes;

  bool comment(String kind) => lightComments && !hiddenComments.contains(kind);
  bool note(String kind) => showNotes && !hiddenNotes.contains(kind);

  static const all = DafFilter();
}

/// The Talmud a daf belongs to, as the page's settings are kept: `bav` or
/// `yer`. By file rather than shelf, since the English, Hebrew and free Vilna
/// shelves all show the same printed page and share its choices.
String? dafShelf(String filename) => switch (RegExp(r'^tal-(bav|yer)-').firstMatch(filename)?[1]) {
      final s? => s,
      _ => null,
    };

/// Every commentary and apparatus some Gemara phrase of the publisher's
/// Vilna files links to, per Talmud, most often first: counted over the
/// whole Bavli and Yerushalmi, a kind only where a `comment-sep` or `c-char`
/// actually resolves into it. (Printed but never linked — Musaf Tosafos,
/// the Hagahos on Rabbeinu Chananel and the like — is never lit, so there is
/// nothing to switch.) What Settings lists, as it has no daf open to ask;
/// the reader's sheet lists only what the daf in front of it has.
const dafCatalogue = {
  'bav': (
    comments: [
      'tosefos', 'rashi', 'musaf_rashi', 'RabbeinuGershom', 'Rashbam', 'Rosh', 'TosefosYeshanim', 'TosafosRid', 'Ran', 'TosafosHaRosh',
      'RavNissimGaon', 'TosafosRiZakein', 'RashiKsavYad', 'TaklinChadtin', 'KorbanHaEida', 'MishnasEliyahu', 'Rivvan', 'Rambam', 'Raavid',
      'TosafosShantz', 'Rivan', 'rach', 'Rash',
    ],
    notes: [
      'MesoresHashas', 'EinMishpat', 'TorahOhr', 'bach', 'gilion', 'Shita', 'gaon', 'ShinuiNusachot', 'Ransberg', 'NuschasBavli',
    ],
  ),
  'yer': (
    comments: [
      'PneiMoshe', 'KorbanHaEida', 'Ridvaz', 'MaharaFulda', 'RashSirilio', 'BiurHagraKY1', 'ShiyareiKorban', 'MarehHaPanim', 'GilionHashas',
      'LikutMiShnosEliyahu', 'BiurHagraKY2', 'Chareidim', 'MaharaFuldaMK', 'TaklinChadtin', 'Rivvan', 'TosafosRid', 'RashSirilioHashlama',
    ],
    notes: [
      'ShinuiNusachot', 'MesoresHashas', 'EinMishpat', 'StandardVilnaLocation', 'TorahOhr', 'gaon', 'HagahosVtziyunim',
    ],
  ),
};

/// What each apparatus is called on screen: the publisher's own Hebrew names,
/// from the app's localisation table, so the tooltip names a note the way the
/// head of that margin on the printed page does — in every interface
/// language, since it is the page's name and not the app's.
///
/// A kind with no entry is shown as the publisher spelled it rather than
/// dropped: an unnamed note is still worth reading.
const _apparatusNames = {
  'MesoresHashas': 'מסורת הש״ס',
  'EinMishpat': 'עין משפט נר מצוה',
  'TorahOhr': 'תורה אור השלם',
  'gilion': 'גליון הש״ס',
  'bach': 'הגהות הב״ח',
  'gaon': 'הגהות הגר״א',
  'Shita': 'שיטה מקובצת',
  'H_shita': 'שיטה מקובצת הגהות',
  'ShinuiNusachot': 'שינויי נוסחאות',
  'musaf_tosefos': 'מוסף תוספות',
  'Ransberg': 'הגהות מהר״ב רנשבורג',
  'Rivvan': 'ריב״ן',
  'Gershom_H': 'רבינו גרשום הגהות',
  'Rach_H': 'רבינו חננאל הגהות',
  'HagaTos': 'תוספות הגהות',
  'TosefosYeshanim': 'תוספות ישנים',
  'NuschasBavli': 'נוסחת הבבלי',
  'HagRambam': 'רמב״ם הגהות',
  'Rosh_H': 'הגהות הרא״ש',
  'HagTosSha': 'תוספות שאנץ הגהות',
  'CheshekShlomo': 'חשק שלמה',
  'Lando': 'הגהות מהר״י לנדא',
  'Ran_H': 'ר״ן הגהות',
  'TziunYerushalayim': 'ציון ירושלים',
  'YairKino': 'יעיר קינו',
  // Yerushalmi only.
  'StandardVilnaLocation': 'ציון דפוס וילנא',
  'HagahosVtziyunim': 'הגהות וציונים',
  'HearosMaharaf': 'הערות מהרא״פ',
  // Already Hebrew in the source; listed only to lose the hyphen it is
  // spelled with, which is not how it is printed.
  'שלמי-תודה': 'שלמי תודה',
};

String apparatusName(String kind) => _apparatusNames[kind] ?? kind;

/// The commentaries' names, from the publisher's own table (its iOS
/// `Root.strings`, keyed by the same `content-type`), with its quote marks
/// set as gershayim as the margins' names above are.
///
/// Kept apart from the apparatus because three kinds are both, under one
/// spelling: `Shita`, `TosefosYeshanim` and `Rivvan`. The publisher names
/// `Rivvan` ריבב״ן (Shekalim's commentary); the margin's `Rivvan` (Nazir's)
/// keeps the apparatus table's older ריב״ן until a page is checked.
const _commentaryNames = {
  'rashi': 'רש״י',
  'tosefos': 'תוספות',
  'musaf_rashi': 'מוסף רש״י',
  'rach': 'רבינו חננאל',
  'RabbeinuGershom': 'רבינו גרשום',
  'TosafosRid': 'תוספות רי״ד',
  'Rosh': 'רא״ש',
  'Rashbam': 'רשב״ם',
  'RavNissimGaon': 'רב ניסים גאון',
  'Shita': 'שיטה מקובצת',
  'TosefosYeshanim': 'תוספות ישנים',
  'Ran': 'ר״ן',
  'TosafosHaRosh': 'תוספות הרא״ש',
  'TosafosChadMiKamai': 'תוס׳ חד מקמאי',
  'Likutim': 'ליקוטים',
  'TosafosShantz': 'תוספות שאנץ',
  'RashiKsavYad': 'רש״י כתב יד',
  'TaklinChadtin': 'תקלין חדתין',
  'KorbanHaEida': 'קרבן העדה',
  'Raavid': 'ראב״ד',
  'Rivvan': 'ריבב״ן',
  'MishnasEliyahu': 'משנת אליהו',
  'Rambam': 'רמב״ם',
  'Hagaha': 'הגה״ה',
  'Rivan': 'ריב״ן',
  'RZerachyaHaLevi': 'פי׳ הרז״ה',
  'Rash': 'ר״ש',
  'PneiMoshe': 'פני משה',
  'Ridvaz': 'רידב״ז',
  'MaharaFulda': 'מהר״א פולדא',
  'RashSirilio': 'ר״ש סיריליאו',
  'BiurHagraKY1': 'ביאור הגר״א כת״י א',
  'BiurHagraKY2': 'ביאור הגר״א כת״י ב',
  'MarehHaPanim': 'מראה הפנים',
  'ShiyareiKorban': 'שירי קרבן',
  'GilionHashas': 'גליון הש״ס',
  'LikutMiShnosEliyahu': 'ליקוט משנת אליהו',
  'Chareidim': 'חרדים',
  'MaharaFuldaMK': 'מהר״א פולדא (מהדו״ק)',
  'RashSirilioHashlama': 'השלמה לפי׳ הרש״ס',
  // Not in the publisher's table: the table's own spelling of the first
  // (`TosefosRiZaken`) differs from the files', and the other two have none.
  // Named here by hand, after what the page prints.
  'TosafosRiZakein': 'תוס׳ ר״י הזקן',
  'LoazeiRashi': 'לעזי רש״י',
  'rashbam_ikarei': 'עיקרי הרשב״ם',
};

/// A commentary's name as the page heads it; a kind the table lacks falls
/// back to the apparatus's names, then to its spelling.
String commentaryName(String kind) => _commentaryNames[kind] ?? apparatusName(kind);

/// The signs a note is printed under. Ein Mishpat carries both a `<label>`
/// (the letter matching its marker in the Gemara) and an `<alt-label>` (its
/// Ner Mitzvah number); stripping only one left the other welded to the
/// front of the citation, reading "בב ג מיי׳" — two signs that look like a
/// typo.
const _signs = {'label', 'alt-label'};

/// [node]'s text, leaving out the signs. The space between two `<w>` is a real
/// text node in these files, so plain concatenation reads correctly here.
String _textWithoutSigns(XmlNode node) {
  if (node is XmlText || node is XmlCDATA) return node.value ?? '';
  if (node is XmlElement && _signs.contains(node.tag)) return '';
  return node.children.map(_textWithoutSigns).join();
}

/// A run of references in the margin is printed with a comma after each, so
/// a note on its own ends on a dangling one.
final _trailingComma = RegExp(r'[\s,]+$');

/// Whether [filename] is a page of the Vilna edition itself.
bool isVilnaFile(String filename) => RegExp(r'^tal-(bav|yer)-vil-').hasMatch(filename);

/// The files that together make a daf's traditional page: the Vilna PDF, its
/// coordinate map, and the translation it is keyed to. Tractate names keep
/// the publisher's underscores (`bava_kamma`), which the pattern once refused,
/// leaving every such tractate without a traditional page.
({String pdf, String xml, String translation})? tzurasHadafCompanions(String filename) {
  // Bavli and Yerushalmi alike: each amud has unlisted `tal-{bav,yer}-vil-*`
  // companions beside its `eng`/`heb` file.
  // A Vilna file itself (the free edition lists them) is its own companion.
  final m = RegExp(r'^tal-(bav|yer)-(eng|heb|vil|sef)-([a-z_]+(?:-[a-z_]+)*)-(\d+[ab])\.xml$').firstMatch(filename);
  if (m == null) return null;
  final stem = 'tal-${m[1]}-vil-${m[3]}-${m[4]}';
  // The free edition's page is read with its own text beside it.
  final text = m[2] == 'sef' ? 'sef' : 'eng';
  return (pdf: '$stem.pdf', xml: '$stem.xml', translation: 'tal-${m[1]}-$text-${m[3]}-${m[4]}.xml');
}

/// `[top,right,bottom,left];[…]` → rectangles, skipping any with no width or
/// height (the publisher writes a zero-width box where a line break falls).
List<PageRect> parseRects(String? coordinates) {
  final rects = <PageRect>[];
  for (final g in RegExp(r'\[([^\]]+)\]').allMatches(coordinates ?? '')) {
    final v = g[1]!.split(',').map((s) => double.tryParse(s.trim())).toList();
    if (v.length != 4 || v.any((x) => x == null)) continue;
    final r = PageRect(v[0]!, v[1]!, v[2]!, v[3]!);
    if (r.right - r.left <= 0.5 || r.bottom - r.top <= 0.5) continue;
    rects.add(r);
  }
  return rects;
}

List<PagePhrase> parseTzurasHadaf(String xml) => parseDafLayout(xml).phrases;

/// Reads a `tal-{bav,yer}-vil-*.xml` coordinate map.
///
/// The commentary links live inside each Gemara `<phrase>`: a `<comment-sep>`
/// whose `rid` names the comment beginning on those words, and
/// `<comment-sepx>` naming one again further on. Both count, once.
///
/// So do the margin's: a `<c-char>` in the phrase — the printed marker, "ד)"
/// — whose `rid` names a `<note>` under `<annotations>`. These are the
/// publisher's links, not matched here, and one note may be marked from two
/// phrases (an Ein Mishpat entry covering two spans of Gemara). A link to a
/// comment or note the file does not have is dropped, so an incomplete file
/// costs that link and never the page.
DafLayout parseDafLayout(String xml) {
  final doc = tryParseXml(xml);
  if (doc == null) return DafLayout.empty;
  final root = doc.rootElement;

  final comments = <String, PageComment>{};
  final commentaries = root.firstNamed('commentaries');
  if (commentaries != null) {
    for (final group in commentaries.elementsNamed({'comment-group'})) {
      final kind = group.getAttribute('content-type') ?? '';
      for (final c in group.elementsNamed({'comment'})) {
        final id = c.getAttribute('id');
        if (id == null) continue;
        final rects = parseRects(c.getAttribute('coordinates'));
        if (rects.isEmpty) continue;
        final words = c.firstNamed('starting-words');
        comments[id] = PageComment(id, kind, rects, words == null ? '' : collapse(words.innerText));
      }
    }
  }

  final notes = <String, PageNote>{};
  final annotations = root.firstNamed('annotations');
  if (annotations != null) {
    for (final group in annotations.elementsNamed({'note-group'})) {
      // The group's kind, not the note's own: the note's is missing on some
      // apparatus and a free-text description on others.
      final kind = group.getAttribute('content-type') ?? '';
      for (final n in group.elementsNamed({'note'})) {
        final id = n.getAttribute('id');
        if (id == null) continue;
        // `<label>` is the sign that matches the marker, so it is the one shown.
        final sign = n.firstNamed('label') ?? n.firstNamed('alt-label');
        final label = sign == null ? '' : collapse(sign.innerText);
        final text = collapse(_textWithoutSigns(n)).replaceFirst(_trailingComma, '');
        // A Yerushalmi `StandardVilnaLocation` is nothing but its sign (the
        // daf of the Vilna edition), so only a note with neither is empty.
        if (label.isEmpty && text.isEmpty) continue;
        notes[id] = PageNote(id, kind, label, text, parseRects(n.getAttribute('coordinates')));
      }
    }
  }

  final phrases = <PagePhrase>[];
  final citedBy = <String, List<String>>{};
  final words = <String, PageWord>{};
  final talmud = root.firstNamed('talmud');
  if (talmud != null) {
    for (final el in talmud.elementsNamed({'phrase'})) {
      final id = el.getAttribute('id');
      final rid = el.getAttribute('rid');
      if (id == null || rid == null) continue;
      final rects = parseRects(el.getAttribute('coordinates'));
      if (rects.isEmpty) continue;
      final linked = <String>[];
      final marked = <String>[];
      final wordIds = <String>[];
      final text = <String>[];
      for (final sep in el.descendants.whereType<XmlElement>()) {
        final tag = sep.tag;
        if (tag == 'w') {
          text.add(sep.innerText);
          // Words carry their own box in `c`; a word without an id or a box
          // cannot hold a mark, so it is left to the phrase.
          final wid = sep.getAttribute('id');
          final box = parseRects(sep.getAttribute('c'));
          if (wid != null && box.isNotEmpty) {
            words[wid] = PageWord(wid, collapse(sep.innerText), box);
            wordIds.add(wid);
          }
          continue;
        }
        final target = sep.getAttribute('rid');
        if (target == null) continue;
        if (tag == 'c-char') {
          if (notes.containsKey(target) && !marked.contains(target)) marked.add(target);
          continue;
        }
        if (tag != 'comment-sep' && tag != 'comment-sepx') continue;
        if (!comments.containsKey(target) || linked.contains(target)) continue;
        linked.add(target);
        citedBy.putIfAbsent(target, () => []).add(id);
      }
      phrases.add(PagePhrase(id, rid, rects, linked, marked, wordIds, collapse(text.join(' '))));
    }
  }
  return DafLayout(phrases, comments, citedBy, notes, words);
}
