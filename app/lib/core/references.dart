import 'package:xml/xml.dart';

import 'xml_utils.dart';

/// [local] is a link within the section being read, such as a siman's
/// summary pointing at its own se'ifim.
enum ReferenceKind { artscroll, scripture, sefaria, pdf, local, unknown }

/// A citation (`<extref>`), parsed into somewhere the reader can go.
///
/// ArtScroll citations are unusually complete: they carry the target volume's
/// sku, the XML page, and the exact element ids to land on — so most can be
/// followed inside the app with no lookup at all.
class Reference {
  Reference({
    required this.kind,
    required this.label,
    this.sku,
    this.file,
    this.ids = const [],
    this.contentType,
    this.volumeName,
    this.volumeId,
    this.chapter,
    this.verse,
    this.url,
    this.sefariaRef,
    this.verified = false,
  });

  final ReferenceKind kind;
  final String label;
  final String? sku;
  final String? file;
  final List<String> ids;
  final String? contentType;
  final String? volumeName;
  final String? volumeId;
  final String? chapter;
  final String? verse;
  final String? url;
  final String? sefariaRef;
  final bool verified;

  /// Whether this can open inside the app.
  bool get followable =>
      (kind == ReferenceKind.artscroll || kind == ReferenceKind.scripture) &&
      (sku?.isNotEmpty ?? false) &&
      (file?.isNotEmpty ?? false);

  String get description {
    switch (kind) {
      case ReferenceKind.sefaria:
        return sefariaRef != null && sefariaRef!.isNotEmpty ? sefariaRef!.replaceAll('_', ' ') : 'Sefaria';
      case ReferenceKind.scripture:
        final place = [chapter, verse].whereType<String>().where((s) => s.isNotEmpty).join(':');
        return [volumeName, place].whereType<String>().where((s) => s.isNotEmpty).join(' ');
      case ReferenceKind.pdf:
        return 'Appendix';
      case ReferenceKind.local:
        return label;
      case ReferenceKind.artscroll:
        final type = contentType;
        final named = type != null && type.isNotEmpty && type != 'ph' && type != 'sec'
            ? type[0].toUpperCase() + type.substring(1)
            : '';
        return [named, volumeName ?? ''].where((s) => s.isNotEmpty).join(' ');
      case ReferenceKind.unknown:
        return '';
    }
  }
}

/// Invisible segment separators share the tag but are not links.
bool isSeparator(XmlElement el) {
  final type = el.getAttribute('ref-type');
  return type == 'eng-sep' || type == 'heb-sep';
}

String _decode(String value) {
  try {
    return Uri.decodeComponent(value);
  } catch (_) {
    return value;
  }
}

Map<String, String> _queryOf(String uri) {
  final start = uri.indexOf('?');
  if (start == -1) return const {};
  final out = <String, String>{};
  for (final part in uri.substring(start + 1).split('&')) {
    if (part.isEmpty) continue;
    final eq = part.indexOf('=');
    final key = eq == -1 ? part : part.substring(0, eq);
    final value = eq == -1 ? '' : part.substring(eq + 1);
    out.putIfAbsent(_decode(key.replaceAll('+', ' ')), () => _decode(value.replaceAll('+', ' ')));
  }
  return out;
}

const _scriptureSets = {
  'tanach': (sku: 'TANACH', prefix: 'tan'),
  'rambam': (sku: 'RAMBAM', prefix: 'rmbm'),
};

List<int> _verseNumbers(String? verse) {
  if (verse == null) return const [];
  final range = RegExp(r'^(\d+)\s*[-–]\s*(\d+)$').firstMatch(verse);
  if (range != null) {
    final from = int.parse(range[1]!);
    final to = int.parse(range[2]!);
    if (to >= from && to - from < 40) return [for (var i = from; i <= to; i++) i];
  }
  return RegExp(r'^\d+$').hasMatch(verse) ? [int.parse(verse)] : const [];
}

/// Parses one `<extref>`. Defensive throughout: a malformed citation must
/// never throw mid-render — it keeps its printed text and loses only the tap.
Reference? parseReference(XmlElement el) {
  try {
    return _parse(el);
  } catch (_) {
    return null;
  }
}

Reference? _parse(XmlElement el) {
  if (isSeparator(el)) return null;
  return _fromAttributes(el.getAttribute, collapse(el.innerText));
}

/// [parseReference]'s reading of an `<extref>` known only by its attributes
/// — a tag found by scanning a stored section's text, which is far cheaper
/// than parsing the whole page to find its citations (core/extras.dart).
/// Attribute values must already be unescaped.
Reference? referenceFromTag(Map<String, String> attributes) {
  try {
    final type = attributes['ref-type'];
    if (type == 'eng-sep' || type == 'heb-sep') return null;
    return _fromAttributes((name) => attributes[name], '');
  } catch (_) {
    return null;
  }
}

/// The same reading for a citation that arrives as bare attributes rather
/// than an element — an ArtScroll link carries an `<extref>`'s attributes as
/// `key=value` pairs (core/links.dart). A link has no printed text, and need
/// not carry a `uri`: its `rxmlpage` alone says where to go.
Reference? referenceFromAttributes(Map<String, String> attributes) {
  try {
    return _fromAttributes((name) => attributes[name], '', fromLink: true);
  } catch (_) {
    return null;
  }
}

Reference? _fromAttributes(String? Function(String) attr, String label, {bool fromLink = false}) {
  final uri = _decode(attr('uri') ?? '');
  if (uri.isEmpty && !fromLink) return null;

  final linkType = attr('link-type');
  final category = attr('category') ?? '';
  final verified = attr('verified') == 'yes';

  if (linkType == 'sefaria') {
    final match = RegExp(r'/api/texts/([^?]+)').firstMatch(uri);
    final ref = match?[1] ?? '';
    return Reference(
      kind: ReferenceKind.sefaria,
      label: label,
      sefariaRef: ref,
      url: ref.isNotEmpty ? 'https://www.sefaria.org/$ref' : uri,
      verified: verified,
    );
  }

  if (category == 'apppdf') {
    return Reference(
      kind: ReferenceKind.pdf,
      label: label,
      sku: attr('book'),
      file: uri.replaceFirst(RegExp('^/'), ''),
      verified: verified,
    );
  }

  final query = _queryOf(uri);
  final page = attr('rxmlpage') ?? query['XMLID'] ?? '';
  final sku = attr('book') ?? '';

  // A link naming its page outright goes there, even for a verse: the page
  // is all the official app reads from one, and it may carry no vol-name.
  final scripture = category == 'tanach' || category == 'rambam' || page.isEmpty;
  if (scripture && !(fromLink && page.isNotEmpty)) {
    if ((attr('vol-name') ?? '').isEmpty && !fromLink) return null;
    // A link may spell these as the publisher's tanachpage.aspx query does.
    final volumeId = attr('vol-id') ?? (fromLink ? attr('volume-id') : null);
    final chapter = attr('chapter-id') ?? (fromLink ? attr('chapter') : null);
    final verse = attr('verse-id') ?? (fromLink ? attr('verse') : null);
    final set = _scriptureSets[category];
    String? refSku;
    String? file;
    var ids = const <String>[];
    if (set != null && volumeId != null && chapter != null) {
      final stem = '${set.prefix}-$volumeId-$chapter';
      refSku = set.sku;
      file = '$stem.xml';
      ids = _verseNumbers(verse).expand((n) => ['$stem-eng-s-$n', '$stem-heb-s-$n']).toList();
    }
    if (fromLink && file == null) return null;
    return Reference(
      kind: ReferenceKind.scripture,
      label: label,
      sku: refSku,
      file: file,
      ids: ids,
      volumeName: collapse(attr('vol-name') ?? ''),
      volumeId: volumeId,
      chapter: chapter,
      verse: verse,
      verified: verified,
    );
  }

  final listed = (query['id'] ?? '').split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList();
  var ids = listed;
  if (ids.isEmpty) {
    final rid = attr('rid') ?? '';
    if (rid.isNotEmpty && attr('idformat') != 'range') {
      // An element's rid is one id; a link's may list several, as `id=` does.
      ids = fromLink ? rid.split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList() : [rid];
    }
  }
  final volumeName = collapse(attr('vol-name') ?? '');
  return Reference(
    kind: ReferenceKind.artscroll,
    label: label,
    sku: sku.isEmpty ? null : sku,
    file: '$page.xml',
    ids: ids,
    contentType: attr('content-type'),
    volumeName: volumeName.isEmpty ? null : volumeName,
    chapter: attr('chapter-id'),
    verse: attr('verse-id'),
    verified: verified,
  );
}

enum IdLanguage { english, hebrew, either }

IdLanguage idLanguage(String id) {
  if (id.contains('-eng-')) return IdLanguage.english;
  if (id.contains('-heb-')) return IdLanguage.hebrew;
  return IdLanguage.either;
}

/// Candidate ids ordered by what the current view mode actually draws.
List<String> preferredIds(List<String> ids, {required bool hebrew}) {
  final wanted = hebrew ? IdLanguage.hebrew : IdLanguage.english;
  return [
    ...ids.where((id) => idLanguage(id) == wanted),
    ...ids.where((id) => idLanguage(id) == IdLanguage.either),
    ...ids.where((id) => idLanguage(id) != wanted && idLanguage(id) != IdLanguage.either),
  ];
}
