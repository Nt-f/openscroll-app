import '../render/model.dart';
import '../state/library.dart';

/// A tapped phrase as it goes out of the app: its words, a short line saying
/// where they are from, and a link back when the app has a public address.
///
/// Only the one phrase, never the section around it: a citation travels with
/// a quotation, not a copy of the book.
class Passage {
  const Passage({required this.text, required this.citation, this.link});
  final String text;
  final String citation;
  final String? link;

  /// Anything longer than this is cut, so a phrase that is in fact a whole
  /// paragraph (some books make one segment of one) is still a quotation.
  static const maxChars = 600;

  @override
  String toString() => [text, citation, ?link].join('\n');
}

/// The plain words of [runs]: no footnote markers, diagrams or interlinear
/// cells, one space where the runs had any run of whitespace.
String plainText(List<Run> runs) {
  final b = StringBuffer();
  for (final r in runs) {
    if (r.isWidget || r.noteId != null || r.style & RunStyle.marker != 0) continue;
    b.write(r.text);
  }
  final text = b.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  if (text.length <= Passage.maxChars) return text;
  final cut = text.substring(0, Passage.maxChars);
  final space = cut.lastIndexOf(' ');
  return '${space > Passage.maxChars * 0.8 ? cut.substring(0, space) : cut}…';
}

/// "Sanhedrin 19b — ArtScroll Talmud Bavli".
///
/// [location] is the section's printed name and [book] the book's title. A
/// daf's name already starts with its tractate, which is the book, so the
/// shelf names the work instead of the tractate twice.
///
/// [free] is the free edition's own credit, in ArtScroll's place.
String passageCitation({required String location, required String book, required String shelf, String? free}) {
  if (free != null) {
    final loc = location.trim(), title = book.trim();
    final at = loc.isEmpty || loc.toLowerCase().startsWith(title.toLowerCase()) ? (loc.isEmpty ? title : loc) : '$title, $loc';
    return '$at — $free, Sefaria';
  }
  final loc = location.trim(), title = book.trim(), work = shelf.trim();
  if (loc.isEmpty) return title.isEmpty ? 'ArtScroll' : '$title — ArtScroll';
  final repeats = title.isEmpty || loc.toLowerCase().startsWith(title.toLowerCase());
  if (repeats) return work.isEmpty ? '$loc — ArtScroll' : '$loc — ArtScroll $work';
  return '$loc — $title, ArtScroll';
}

/// The reader's own link to [place], on the app's public address [base].
///
/// The web build's is its own (Uri.base), and its routes
/// sit after a '#' (no URL strategy is set); the installed apps give the
/// public one. A page served from this machine has nothing another reader
/// could open: null.
String? passageLink(Uri? base, Place place) {
  if (base == null || !(base.scheme == 'https' || base.scheme == 'http')) return null;
  final host = base.host;
  if (host.isEmpty || host == 'localhost' || host == '::1' || host.startsWith('127.')) return null;
  final root = Uri(scheme: base.scheme, host: host, port: base.hasPort ? base.port : null, path: base.path.isEmpty ? '/' : base.path);
  return '$root#${place.route}';
}

/// The words to send for [pair]: the Hebrew, the translation, or both, as
/// the reader is showing them.
String passageWords(PhrasePair pair, {required bool hebrew, required bool translation}) {
  final parts = [
    if (hebrew) plainText(pair.original),
    if (translation) plainText(pair.translation),
  ].where((s) => s.isNotEmpty).toList();
  // A phrase with only one side still says something.
  if (parts.isEmpty) parts.add(plainText(pair.translation.isNotEmpty ? pair.translation : pair.original));
  return parts.join('\n');
}
