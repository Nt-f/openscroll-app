import 'package:xml/xml.dart';

import '../core/xml_utils.dart';

/// The traditional Mishnah page, as the publisher's "original" files carry it:
/// one `mis-org-<tractate>-<perek>-<mishnah>.xml` per mishnah, the Hebrew
/// text in phrases and the commentaries (Bartenura, `rav`) beside it, linked
/// as on the Vilna Talmud page — a `comment-sep` inside a phrase names the
/// comment on those words. There is no printed page image: the app sets it.

/// The files that make a mishnah's traditional page: its original (the page
/// itself) and the English it is keyed to (for the tooltip), or null when
/// [filename] is not a mishnah.
({String original, String translation})? mishnahCompanions(String filename) {
  final m = RegExp(r'^mis-(?:eng|heb|org)-(\d+-\d+-\d+)\.xml$').firstMatch(filename);
  if (m == null) return null;
  return (original: 'mis-org-${m[1]}.xml', translation: 'mis-eng-${m[1]}.xml');
}

/// Whether [filename] is a page of the traditional Mishnah edition itself.
bool isMishnahOriginal(String filename) => RegExp(r'^mis-org-\d+-\d+-\d+\.xml$').hasMatch(filename);

/// A run of the mishnah's text: a tappable phrase, or text between phrases.
class MishnahPiece {
  MishnahPiece(this.text, {this.id, this.rid, this.comments = const [], this.lead = ''});
  final String text;

  /// The mishnah's opening words (`starting-words`), set large and bold at
  /// the head of the text; [text] is the rest of the phrase.
  final String lead;

  /// The phrase's id, and the English phrase it translates.
  final String? id, rid;

  /// The comments on these words.
  final List<String> comments;
  bool get isPhrase => id != null;
}

class MishnahComment {
  MishnahComment(this.id, this.kind, this.startingWords, this.body);
  final String id, kind, startingWords, body;
}

class MishnahPage {
  MishnahPage({
    required this.tractate,
    required this.perek,
    required this.mishnah,
    required this.chapterName,
    required this.label,
    required this.pieces,
    required this.comments,
    required this.citedBy,
    this.groupNames = const {},
  });

  /// In Hebrew, as the page prints them: ברכות, א, א, מאימתי.
  final String tractate, perek, mishnah, chapterName;

  /// The mishnah's own number in the text, "[א]".
  final String label;
  final List<MishnahPiece> pieces;

  /// By kind (`rav`, …), in order.
  final Map<String, List<MishnahComment>> comments;

  /// A group's own Hebrew name (`content-type-hebrew`), where the file has one.
  final Map<String, String> groupNames;

  /// Comment id -> the phrases it is on.
  final Map<String, List<String>> citedBy;

  List<MishnahPiece> get phrases => pieces.where((p) => p.isPhrase).toList();

  static final empty = MishnahPage(tractate: '', perek: '', mishnah: '', chapterName: '', label: '', pieces: const [], comments: const {}, citedBy: const {});
}

/// The commentaries' names as a printed page heads them.
String commentaryTitle(String kind) => switch (kind) {
      'rav' => 'ברטנורא',
      'tyt' || 'tosafos-yom-tov' => 'תוספות יום טוב',
      _ => kind,
    };

/// A node's text; the object-replacement marks the files carry are dropped.
String _text(XmlNode n) => (n is XmlText ? n.value : n.innerText).replaceAll('\uFFFC', '');

MishnahPage parseMishnahPage(String xml) {
  final doc = tryParseXml(xml);
  if (doc == null) return MishnahPage.empty;
  final root = doc.rootElement;

  final comments = <String, List<MishnahComment>>{};
  final groupNames = <String, String>{};
  final known = <String>{};
  final commentaries = root.firstNamed('commentaries');
  if (commentaries != null) {
    for (final group in commentaries.elementsNamed({'comment-group'})) {
      final kind = group.getAttribute('content-type') ?? '';
      final hebrew = group.getAttribute('content-type-hebrew');
      if (hebrew != null && hebrew.isNotEmpty) groupNames[kind] = hebrew;
      for (final c in group.elementsNamed({'comment'})) {
        final id = c.getAttribute('id');
        if (id == null) continue;
        final words = c.firstNamed('starting-words');
        final start = words == null ? '' : collapse(_text(words));
        final body = collapse(c.children.where((n) => n != words).map(_text).join());
        comments.putIfAbsent(kind, () => []).add(MishnahComment(id, kind, start, body));
        known.add(id);
      }
    }
  }

  final pieces = <MishnahPiece>[];
  final citedBy = <String, List<String>>{};
  var label = '';
  for (final para in root.descendants.whereType<XmlElement>().where((e) => e.localName == 'orig-statement-para')) {
    for (final node in para.children) {
      if (node is XmlElement && node.localName == 'statement-label') {
        label = collapse(_text(node));
        continue;
      }
      if (node is XmlElement && node.localName == 'orig-phrase') {
        final id = node.getAttribute('id');
        final linked = <String>[];
        for (final sep in node.descendants.whereType<XmlElement>()) {
          if (sep.localName != 'comment-sep' && sep.localName != 'comment-sepx') continue;
          final target = sep.getAttribute('rid');
          if (target == null || !known.contains(target) || linked.contains(target)) continue;
          linked.add(target);
          if (id != null) citedBy.putIfAbsent(target, () => []).add(id);
        }
        final sw = node.firstNamed('starting-words');
        final lead = sw == null ? '' : collapse(_text(sw));
        final text = node.children.where((n) => n != sw).map(_text).join().replaceAll(RegExp(r'\s+'), ' ');
        if (text.trim().isEmpty && lead.isEmpty) continue;
        pieces.add(MishnahPiece(text, id: id, rid: node.getAttribute('rid'), comments: linked, lead: lead));
        continue;
      }
      final text = _text(node).replaceAll(RegExp(r'\s+'), ' ');
      if (text.isNotEmpty) pieces.add(MishnahPiece(text));
    }
  }

  String a(String name) => root.getAttribute(name) ?? '';
  return MishnahPage(
    tractate: a('orig-tractate'),
    perek: a('orig-chapter-nbr'),
    mishnah: a('orig-statement-nbr'),
    chapterName: a('orig-chapter-name'),
    label: label,
    pieces: pieces,
    comments: comments,
    citedBy: citedBy,
    groupNames: groupNames,
  );
}
