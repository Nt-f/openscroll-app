import 'package:xml/xml.dart';

final whitespace = RegExp(r'\s+');

String collapse(String value) => value.replaceAll(whitespace, ' ').trim();

/// Parses a section's XML, or returns null rather than throwing.
XmlDocument? tryParseXml(String source) {
  try {
    return XmlDocument.parse(source);
  } catch (_) {
    return null;
  }
}

extension XmlElementX on XmlElement {
  String get tag => name.local.toLowerCase();

  Iterable<XmlElement> elementsNamed(Set<String> tags) =>
      descendants.whereType<XmlElement>().where((e) => tags.contains(e.tag));

  XmlElement? firstNamed(String tag) {
    for (final e in descendants.whereType<XmlElement>()) {
      if (e.tag == tag) return e;
    }
    return null;
  }

  XmlElement? get parentElementOrNull {
    final p = parent;
    return p is XmlElement ? p : null;
  }

  XmlElement? closest(bool Function(XmlElement) test) {
    XmlElement? node = this;
    while (node != null) {
      if (test(node)) return node;
      node = node.parentElementOrNull;
    }
    return null;
  }
}

/// Elements whose content the markup separates with an implied space.
const _spaced = {
  'w', 'phrase', 'orig-phrase', 'sentence', 'orig-sentence', 'statement', 'statement-para',
  'orig-statement', 'orig-statement-para', 'section', 'orig-section', 'intro-section',
  'translation', 'original', 'p', 'verse-nbr', 'chapter-nbr', 'side-heading',
};
final _hugsLeft = RegExp(r'^[,.;:!?)\]}»״’”]');
final _endsSpace = RegExp(r'\s$');
final _startsSpace = RegExp(r'^\s');
final _opens = RegExp(r'[(\[{«„“‘]$');

/// Text with the spaces the markup implies — not `innerText`, which welds
/// words together across element boundaries ("theLORDsaid").
String readableText(XmlNode node) {
  if (node is XmlText || node is XmlCDATA) return node.value ?? '';
  if (node is! XmlElement && node is! XmlDocument && node is! XmlDocumentFragment) return '';
  final out = StringBuffer();
  var last = '';
  for (final child in node.children) {
    final piece = readableText(child);
    if (piece.isEmpty) continue;
    if (out.isNotEmpty &&
        child is XmlElement &&
        _spaced.contains(child.tag) &&
        !_endsSpace.hasMatch(last) &&
        !_startsSpace.hasMatch(piece) &&
        !_hugsLeft.hasMatch(piece) &&
        !_opens.hasMatch(last)) {
      out.write(' ');
    }
    out.write(piece);
    last = piece;
  }
  return out.toString();
}

/// The text of the elements a citation points at, trimmed to [limit].
String previewFromXml(String xml, List<String> ids, {int limit = 420}) {
  if (xml.isEmpty || ids.isEmpty) return '';
  final doc = tryParseXml(xml);
  if (doc == null) return '';
  final byId = <String, XmlElement>{};
  for (final e in doc.descendants.whereType<XmlElement>()) {
    final id = e.getAttribute('id');
    if (id != null) byId.putIfAbsent(id, () => e);
  }
  final parts = <String>[];
  for (final id in ids) {
    final el = byId[id];
    if (el == null) continue;
    final clone = el.copy();
    clone.descendants.whereType<XmlElement>().where((e) => e.tag == 'xref' || e.tag == 'extref').toList().forEach((e) => e.remove());
    final text = collapse(readableText(clone));
    if (text.isNotEmpty) parts.add(text);
    if (parts.join(' ').length >= limit) break;
  }
  final joined = collapse(parts.join(' '));
  if (joined.length <= limit) return joined;
  final cut = joined.substring(0, limit);
  final lastSpace = cut.lastIndexOf(' ');
  return '${cut.substring(0, lastSpace > limit * 0.6 ? lastSpace : cut.length)}…';
}
