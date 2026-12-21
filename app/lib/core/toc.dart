import 'catalog.dart';

/// One row of a volume's table of contents, as the API sends it.
class TocEntry {
  TocEntry(this.raw);
  final Map<String, dynamic> raw;

  String _s(String key) => (raw[key] ?? '').toString();

  String get name1 => _s('toc_name1');
  String get name2 => _s('toc_name2');
  String get filename => _s('filename');
  String get pageType => _s('page_type');
  String get startPage => _s('start_page');
  String get endPage => _s('end_page');
  String get tractateName => _s('tractate_name');
  String get sku => _s('sku');
  int? get seq => int.tryParse(_s('seq'));

  bool get readable => filename.isNotEmpty && pageType != 'other';

  static List<TocEntry> listFrom(List<dynamic> json) =>
      json.whereType<Map<String, dynamic>>().map(TocEntry.new).toList();
}

String cleanLabel(String value) => value.replaceAll(RegExp(r'\s+'), ' ').trim();

/// Title-cases a label the publisher shouted in capitals, leaving anything
/// already mixed-case alone.
String softenCaps(String value) {
  if (value != value.toUpperCase() || !RegExp('[A-Z]{4}').hasMatch(value)) return value;
  return value.toLowerCase().replaceAllMapped(
        RegExp(r'(^|[\s(—-])([a-z])'),
        (m) => '${m[1]}${m[2]!.toUpperCase()}',
      );
}

String shortenTitle(String label, String? categoryId) {
  final rules = categoryById(categoryId)?.titleRules ?? const [];
  if (rules.isEmpty || label.isEmpty) return label;
  var short = label;
  for (final (pattern, replacement) in rules) {
    short = short.replaceAllMapped(pattern, (m) {
      return replacement.replaceAllMapped(RegExp(r'\$(\d)'), (g) => m.group(int.parse(g[1]!)) ?? '');
    });
  }
  short = cleanLabel(short);
  return short.length >= 3 ? short : label;
}

String tocHeading(String value) => softenCaps(cleanLabel(value));

const _ones = ['', 'א', 'ב', 'ג', 'ד', 'ה', 'ו', 'ז', 'ח', 'ט'];
const _tens = ['', 'י', 'כ', 'ל', 'מ', 'נ', 'ס', 'ע', 'פ', 'צ'];
const _hundreds = ['', 'ק', 'ר', 'ש', 'ת'];

/// A number in Hebrew letters, with 15 and 16 written טו / טז as printed.
String hebrewNumeral(int value) {
  if (value <= 0) return '';
  var left = value;
  final out = StringBuffer();
  while (left >= 400) {
    out.write('ת');
    left -= 400;
  }
  out.write(_hundreds[left ~/ 100]);
  left %= 100;
  if (left == 15 || left == 16) return '$out${left == 15 ? 'טו' : 'טז'}';
  out.write(_tens[left ~/ 10]);
  out.write(_ones[left % 10]);
  return out.toString();
}

/// A contents entry, shaped for a grid cell.
class TocCell {
  TocCell({required this.entry, required this.index, required this.hebrew, required this.label, required this.full});
  final TocEntry entry;

  /// The short number ("12b", "4") if the entry has one.
  final String index;

  /// The daf in Hebrew letters, printed the way the Talmud prints it (יב: / יב.).
  final String hebrew;
  final String label;
  final String full;
}

TocCell toCell(TocEntry entry, {bool preferName2 = true, String? categoryId}) {
  final raw = cleanLabel(preferName2 ? (entry.name2.isNotEmpty ? entry.name2 : entry.name1) : entry.name1)
      .replaceAll(RegExp(r'\s*\[\d+\]'), '');
  String title(String v) => softenCaps(shortenTitle(v, categoryId));

  final daf = RegExp(r'^pg\s*(\d+)\s*([ab]?)$', caseSensitive: false).firstMatch(raw);
  if (daf != null) {
    final n = int.parse(daf[1]!);
    final side = daf[2]!.toLowerCase();
    final numeral = hebrewNumeral(n);
    final hebrew = side.isEmpty ? numeral : '$numeral${side == 'b' ? ':' : '.'}';
    return TocCell(entry: entry, index: '$n$side', hebrew: hebrew, label: '', full: '$n$side · $hebrew');
  }
  final split = RegExp(r'^(\d+[a-z]?)\s*[-–—.:]\s*(.+)$', caseSensitive: false).firstMatch(raw);
  if (split != null) {
    return TocCell(entry: entry, index: split[1]!, hebrew: '', label: title(split[2]!), full: raw);
  }
  if (RegExp(r'^[\wא-ת]+$').hasMatch(raw) && raw.length <= 12) {
    return TocCell(entry: entry, index: raw, hebrew: '', label: '', full: raw);
  }
  return TocCell(entry: entry, index: '', hebrew: '', label: title(raw), full: raw);
}

/// A chapter of the contents, or a run of single-entry chapters collapsed into
/// one dense grid of names.
sealed class TocSection {}

class TocGroup extends TocSection {
  TocGroup(this.name1, this.intro, this.entries);
  final String name1;
  final TocEntry? intro;
  final List<TocEntry> entries;
}

class TocDense extends TocSection {
  TocDense(this.entries);
  final List<TocEntry> entries;
}

/// Folds a flat contents list into chapters: entries grouped under their
/// `toc_name1`, de-duplicated, an introduction lifted out as a header link,
/// and runs of singleton chapters collapsed together.
List<TocSection> groupToc(List<TocEntry> tocs) {
  final pending = <String, List<TocEntry>>{};
  for (final t in tocs) {
    pending.putIfAbsent(t.name1, () => []).add(t);
  }
  final groups = <TocGroup>[];
  pending.forEach((name1, rawEntries) {
    final seenFiles = <String>{};
    final seenNames = <String>{};
    final entries = rawEntries.where((e) {
      final file = e.filename;
      final name = e.name2.toLowerCase();
      if ((file.isNotEmpty && seenFiles.contains(file)) || seenNames.contains(name)) return false;
      if (file.isNotEmpty) seenFiles.add(file);
      seenNames.add(name);
      return true;
    }).toList();
    TocEntry? intro;
    if (entries.isNotEmpty && entries.first.name2.toLowerCase().contains('introduction')) {
      intro = entries.removeAt(0);
    }
    groups.add(TocGroup(name1, intro, entries));
  });

  final sections = <TocSection>[];
  var run = <TocEntry>[];
  void flush() {
    if (run.isNotEmpty) {
      sections.add(TocDense(run));
      run = [];
    }
  }

  for (final g in groups) {
    final singleton = g.intro == null && g.entries.length == 1 && g.entries.first.name2.isEmpty;
    if (singleton) {
      run.add(g.entries.first);
    } else {
      flush();
      sections.add(g);
    }
  }
  flush();
  return sections;
}

/// What to call one section of a volume in a header or a recents row: the
/// daf for a tractate ("Berachos 3b"), else the chapter name.
String sectionLabel(TocEntry? entry) {
  if (entry == null) return '';
  final page = RegExp(r'^pg(.+)$', caseSensitive: false).firstMatch(cleanLabel(entry.name2));
  if (page != null) {
    final tractate = cleanLabel(entry.tractateName);
    return tractate.isNotEmpty ? '$tractate ${page[1]}' : page[1]!;
  }
  return tocHeading(entry.name1.isNotEmpty ? entry.name1 : entry.name2);
}
