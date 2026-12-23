import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart' show rootBundle;

import 'catalog.dart';
import 'toc.dart';

/// Today's reading for one daily-learning programme.
class DailyReading {
  DailyReading({
    required this.calendar,
    required this.label,
    required this.reference,
    required this.book,
    required this.position,
    this.amud,
    this.end,
  });

  final String calendar;
  final String label;

  /// As printed: "Chullin 120", "Kelim 27:6-7".
  final String reference;
  final String book;
  final int? position;
  final String? amud;
  final ({String book, int position, String? amud})? end;
}

/// Where a reading resolved to, as precisely as the library allowed.
sealed class ReadingTarget {}

class FileTarget extends ReadingTarget {
  FileTarget({required this.sku, required this.file, required this.files, required this.title, required this.book, required this.cat});
  final String sku, file, title, book, cat;
  final List<String> files;
}

class VolumeTarget extends ReadingTarget {
  VolumeTarget({required this.sku, required this.book, required this.cat});
  final String sku, book, cat;
}

class CategoryTarget extends ReadingTarget {
  CategoryTarget(this.cat);
  final String cat;
}

/// The hebcal daily-learning calendars, precomputed.
///
/// The schedules (Daf Yomi, Mishnah Yomi, Rambam, Kitzur, Chofetz Chaim, …)
/// are the `@hebcal/learning` package's, run once over 2025–2045 by
/// `tool/build-learning.mjs` and shipped as a 100 KB table, so every platform
/// gets exactly the readings the web app showed, with no network.
class LearningTable {
  LearningTable._(this._start, this._hebrew, this._calendars);

  final DateTime _start;
  final List<String> _hebrew;
  final Map<String, ({List<String> dict, List<int> idx})> _calendars;

  static Future<LearningTable> load() async {
    // Not `.gz`: Android's packager unzips a `.gz` asset and drops the
    // extension, so the APK had no file by that name.
    final data = await rootBundle.load('assets/data/learning.json.gzip');
    final bytes = const GZipDecoder().decodeBytes(Uint8List.sublistView(data));
    final json = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    final calendars = <String, ({List<String> dict, List<int> idx})>{};
    (json['calendars'] as Map<String, dynamic>).forEach((key, value) {
      final v = value as Map<String, dynamic>;
      calendars[key] = (dict: (v['dict'] as List).cast<String>(), idx: (v['idx'] as List).cast<int>());
    });
    final start = DateTime.parse(json['start'] as String);
    return LearningTable._(DateTime.utc(start.year, start.month, start.day), (json['hebrew'] as List).cast<String>(), calendars);
  }

  int? _day(DateTime date) {
    final d = DateTime.utc(date.year, date.month, date.day).difference(_start).inDays;
    return d < 0 || d >= _hebrew.length ? null : d;
  }

  /// e.g. "28th of Cheshvan, 5787".
  String hebrewDate([DateTime? date]) {
    final d = _day(date ?? DateTime.now());
    return d == null ? '' : _hebrew[d];
  }

  String? lookup(String calendar, DateTime date) {
    final table = _calendars[calendar];
    final d = _day(date);
    if (table == null || d == null) return null;
    final s = table.dict[table.idx[d]];
    return s.isEmpty ? null : s;
  }

  List<DailyReading> readingsFor(Category category, [DateTime? date]) {
    final day = date ?? DateTime.now();
    final out = <DailyReading>[];
    for (final program in category.yomi) {
      if (program.type == 'oraysa') {
        final r = oraysaReading(day);
        if (r == null) continue;
        out.add(DailyReading(
          calendar: program.type,
          label: program.label,
          reference: r.reference,
          book: r.masechta,
          position: r.daf,
          amud: r.amud,
          end: (book: r.end.masechta, position: r.end.daf, amud: r.end.amud),
        ));
        continue;
      }
      final reference = lookup(program.type, day);
      if (reference == null) continue;
      final m = RegExp(r'^(.*?)\s*(\d+)\s*[:.-]?').firstMatch(reference.trim());
      final amud = program.type == 'dirshuamudyomi' ? (RegExp(r'\d+([ab])\b').firstMatch(reference)?.group(1)) : null;
      out.add(DailyReading(
        calendar: program.type,
        label: program.label,
        reference: reference,
        book: m == null ? reference : m[1]!.replaceFirst(RegExp(r'[,;]$'), '').trim(),
        position: m == null ? null : int.tryParse(m[2]!),
        amud: amud,
      ));
    }
    return out;
  }
}

/// Today's readings across every shelf, in shelf order.
List<(Category, DailyReading)> todaysReadings(LearningTable table, [DateTime? day]) => [
      for (final c in categories)
        for (final r in table.readingsFor(c, day)) (c, r),
    ];

/// A book name reduced to what Ashkenazi and Sephardi spellings share:
/// *Shabbat* / *Shabbos*, *Ketubot* / *Kesubos*, *Sukkah* / *Succah*.
String _skeleton(String name) {
  final s = name
      .toLowerCase()
      .replaceAll(RegExp('[^a-z]'), '')
      .replaceAll(RegExp(r'h$'), '')
      .replaceAll('kh', 'ch')
      .replaceAll('th', 's')
      .replaceAll('t', 's')
      .replaceAll('v', 'b')
      .replaceAll('k', 'c')
      .replaceAll('tz', 'z')
      .replaceAllMapped(RegExp(r'(.)\1+'), (m) => m[1]!);
  if (s.length < 2) return s;
  return s[0] + s.substring(1).replaceAll(RegExp('[aeiouy]'), '');
}

/// Matches hebcal's spelling of a book ("Shabbat") to the catalog's
/// ("Shabbos").
CatalogBook? pickBook(List<CatalogBook> books, String name) {
  if (books.isEmpty) return null;
  if (books.length == 1) return books.first;
  final wanted = _skeleton(name);
  if (wanted.isEmpty) return null;
  for (final test in <bool Function(CatalogBook)>[
    (b) => _skeleton(b.title) == wanted,
    (b) => _skeleton(b.title).startsWith(wanted),
    (b) => wanted.startsWith(_skeleton(b.title)),
    (b) => b.title.split(RegExp('[/,]')).any((part) => _skeleton(part) == wanted),
  ]) {
    for (final b in books) {
      if (test(b)) return b;
    }
  }
  return null;
}

int? _leadingNumber(String value) {
  final m = RegExp(r'\d+').firstMatch(value);
  return m == null ? null : int.tryParse(m[0]!);
}

List<TocEntry> _dafEntries(List<TocEntry> readable, int position, String? amud) {
  final daf = RegExp('^pg0*$position[ab]?\$', caseSensitive: false);
  final sides = readable.where((e) => daf.hasMatch(cleanLabel(e.name2))).toList();
  if (sides.isEmpty || amud == null) return sides;
  final exact = sides.where((e) => cleanLabel(e.name2).toLowerCase().endsWith(amud)).toList();
  return exact.isNotEmpty ? exact : sides;
}

/// The contents entries a reading covers, by daf, then page range, then label.
List<TocEntry> findEntries(List<TocEntry> toc, DailyReading reading, {bool sameBookEnd = true}) {
  final readable = toc.where((e) => e.readable).toList();
  final position = reading.position;
  if (readable.isEmpty || position == null) return const [];
  final sides = _dafEntries(readable, position, reading.amud);
  if (sides.isNotEmpty) {
    final end = reading.end;
    if (end == null || !sameBookEnd) return sides;
    final last = _dafEntries(readable, end.position, end.amud);
    final from = readable.indexOf(sides.first);
    final to = last.isNotEmpty ? readable.indexOf(last.last) : readable.length - 1;
    return to > from ? readable.sublist(from, to + 1) : sides;
  }
  for (final e in readable) {
    final from = _leadingNumber(e.startPage);
    final to = _leadingNumber(e.endPage) ?? from;
    if (from != null && to != null && position >= from && position <= to) return [e];
  }
  for (final e in readable) {
    if (_leadingNumber(e.name1) == position || _leadingNumber(e.name2) == position) return [e];
  }
  TocEntry? last;
  for (final e in readable) {
    final at = _leadingNumber(e.name1);
    if (at != null && at <= position) last = e;
  }
  return last == null ? const [] : [last];
}

bool sameBook(String a, String b) => _skeleton(a) == _skeleton(b);

/// Whether [title], a book of the catalog, is the one a schedule calls
/// [name]: the matches [pickBook] makes, for one book already in hand.
bool bookIs(String title, String name) {
  final wanted = _skeleton(name), have = _skeleton(title);
  if (wanted.isEmpty || have.isEmpty) return false;
  return have == wanted ||
      have.startsWith(wanted) ||
      wanted.startsWith(have) ||
      title.split(RegExp('[/,]')).any((part) => _skeleton(part) == wanted);
}

/// The day's reading among [readings] (each with its shelf) that [file] of
/// [bookTitle], on the shelf [categoryId], is part of, with the files it
/// covers in [toc] that are among [files]; null when it is part of none.
///
/// The shelf must be the reading's own: Mishnah Yomi's "Berachos 2" is a
/// chapter of the Mishnah, not daf 2 of the Bavli, and the Yerushalmi's daf
/// is not the Bavli's.
({DailyReading reading, List<TocEntry> entries})? dailyReadingAt({
  required Iterable<(Category, DailyReading)> readings,
  required String? categoryId,
  required String bookTitle,
  required List<TocEntry> toc,
  required List<String> files,
  required String file,
}) {
  for (final (category, reading) in readings) {
    if (category.id != categoryId || !bookIs(bookTitle, reading.book)) continue;
    final end = reading.end;
    final entries = findEntries(toc, reading, sameBookEnd: end != null && sameBook(end.book, reading.book)).where((e) => files.contains(e.filename)).toList();
    if (entries.any((e) => e.filename == file)) return (reading: reading, entries: entries);
  }
  return null;
}

/// The daf a contents entry is a side of ("pg2a" → 2), or null.
int? dafOf(TocEntry entry) {
  final m = RegExp(r'^pg0*(\d+)[ab]?$', caseSensitive: false).firstMatch(cleanLabel(entry.name2));
  return m == null ? null : int.parse(m[1]!);
}

/// The editions of a shelf to try for a reading, best first: [first] (the
/// one the shelf shows), then the others the account is known to open
/// ([owned]), then the rest; and only when none of ArtScroll's with a text to
/// it will open, the free edition, before the Vilna edition's bare pages. A
/// shelf with no editions is tried once, as is.
List<String?> editionOrder(List<String> langs, String? first, Set<String> owned) {
  final seen = <String?>{};
  return [
    for (final l in <String?>[
      ?first,
      for (final o in langs) if (owned.contains(o) && o != freeLang && o != 'vilna') o,
      for (final l in langs) if (l != freeLang && l != 'vilna') l,
      if (langs.contains(freeLang)) freeLang,
      ...langs,
      if (langs.isEmpty) null,
    ])
      if (seen.add(l)) l,
  ];
}

/// Where a reading opens: the edition whose contents opened and the entries
/// it covers, or, when none opened, the first edition that names it.
class ResolvedReading {
  ResolvedReading({this.book, this.volume, this.entries = const [], this.opened = false});
  final CatalogBook? book;
  final CatalogVolume? volume;
  final List<TocEntry> entries;

  /// Whether some edition's contents opened.
  final bool opened;
}

/// Finds the volume and sections that hold [reading], trying [editions] in
/// order. One function for the reader and the prefetcher, so what is fetched
/// ahead is the edition that will open.
///
/// [contents] throws when a volume cannot be had (refused, or unreachable);
/// [onError] hears why, and the next edition is tried. [skip] passes over a
/// volume without asking, as the prefetcher does for one the store refused.
Future<ResolvedReading> resolveReading(
  Catalog catalog,
  Category category,
  DailyReading reading, {
  required List<String?> editions,
  required Future<List<TocEntry>> Function(String sku) contents,
  void Function(String sku)? onOpened,
  void Function(String sku, Object error)? onError,
  bool Function(String sku)? skip,
}) async {
  CatalogBook? book;
  CatalogVolume? volume;
  for (final lang in editions) {
    // Some schedules name a section ("HilchosLH 8.5"), not a book: then the
    // program itself names the book ("Chofetz Chaim").
    final shelf = catalog.inCategory(category.id, lang);
    final b = pickBook(shelf, reading.book) ?? pickBook(shelf, reading.label);
    if (b == null) continue;
    final v = reading.position != null ? Catalog.volumeCovering(b, reading.position!) : b.volumes.firstOrNull;
    if (v == null || (skip?.call(v.sku) ?? false)) continue;
    book ??= b;
    volume ??= v;
    try {
      final toc = await contents(v.sku);
      onOpened?.call(v.sku);
      if (toc.isEmpty) continue;
      final end = reading.end;
      final entries = findEntries(toc, reading, sameBookEnd: end != null && sameBook(end.book, reading.book));
      return ResolvedReading(book: b, volume: v, entries: entries, opened: true);
    } catch (e) {
      onError?.call(v.sku, e);
    }
  }
  return ResolvedReading(book: book, volume: volume);
}

// ── Oraysa ──────────────────────────────────────────────────────────────────

/// Oraysa: one amud a day Sunday–Thursday, with Friday and Shabbos reviewing
/// the week. Not a hebcal calendar, so computed here — a port of the web
/// app's `services/oraysa.ts`.
const _masechtos = <(String, double)>[
  ('Berachos', 62.5), ('Shabbos', 156), ('Eruvin', 103.5), ('Pesachim', 120), ('Rosh Hashanah', 33.5),
  ('Yoma', 86.5), ('Succah', 55), ('Beitzah', 38.5), ('Taanis', 29.5), ('Megillah', 30.5),
  ('Moed Katan', 27.5), ('Chagigah', 25.5), ('Yevamos', 121), ('Kesubos', 111), ('Nedarim', 90),
  ('Nazir', 65), ('Sotah', 48), ('Gittin', 89), ('Kiddushin', 80.5), ('Bava Kamma', 118),
  ('Bava Metzia', 117), ('Bava Basra', 174.5), ('Sanhedrin', 111.5), ('Makkos', 22.5), ('Shevuos', 48),
  ('Avodah Zarah', 75), ('Horayos', 12.5), ('Zevachim', 119), ('Menachos', 109), ('Chullin', 141),
  ('Bechoros', 60), ('Arachin', 33), ('Temurah', 33), ('Kereisos', 27), ('Meilah', 20),
  ('Kinnim', 3), ('Tamid', 9), ('Niddah', 72),
];

final _cycleStart = DateTime.utc(2020, 1, 5);
final int _totalAmudim = _masechtos.fold<double>(0, (s, m) => s + m.$2 * 2).round();

class OraysaAmud {
  OraysaAmud(this.masechta, this.daf, this.amud);
  final String masechta;
  final int daf;
  final String amud;
  String get label => '$masechta $daf$amud';
}

class OraysaReading extends OraysaAmud {
  OraysaReading(OraysaAmud at, this.reference, this.review, this.end) : super(at.masechta, at.daf, at.amud);
  final String reference;
  final bool review;
  final OraysaAmud end;
}

OraysaAmud? _amudAt(int index) {
  if (index < 1 || index > _totalAmudim) return null;
  var passed = 0;
  for (final (masechta, dafim) in _masechtos) {
    final amudim = (dafim * 2).round();
    passed += amudim;
    if (passed >= index) {
      final into = amudim - (passed - index);
      final daf = (into / 2).ceil() + 1;
      return OraysaAmud(masechta, daf, into % 2 == 0 ? 'b' : 'a');
    }
  }
  return null;
}

int _studyIndex(DateTime dayUtc) {
  final elapsed = dayUtc.difference(_cycleStart).inDays;
  return elapsed - (elapsed ~/ 7) * 2 + 1 - 1;
}

OraysaReading? oraysaReading(DateTime date) {
  final day = DateTime.utc(date.year, date.month, date.day);
  if (day.isBefore(_cycleStart)) return null;
  final weekday = day.weekday % 7; // Sunday = 0
  if (weekday <= 4) {
    final at = _amudAt(_studyIndex(day));
    return at == null ? null : OraysaReading(at, at.label, false, at);
  }
  final (firstBack, lastBack) = weekday == 5 ? (5, 4) : (4, 2);
  final first = _amudAt(_studyIndex(day.subtract(Duration(days: firstBack))));
  final last = _amudAt(_studyIndex(day.subtract(Duration(days: lastBack))));
  if (first == null || last == null) return null;
  final range = first.masechta == last.masechta
      ? '${first.masechta} ${first.daf}${first.amud}–${last.daf}${last.amud}'
      : '${first.label}–${last.label}';
  return OraysaReading(first, 'Review: $range', true, last);
}

/// A number in Hebrew letters, with the geresh/gershayim a luach uses:
/// 9 → ט׳, 15 → ט״ו, 787 → תשפ״ז.
String gematria(int n) {
  const ones = ['', 'א', 'ב', 'ג', 'ד', 'ה', 'ו', 'ז', 'ח', 'ט'];
  const tens = ['', 'י', 'כ', 'ל', 'מ', 'נ', 'ס', 'ע', 'פ', 'צ'];
  const hundreds = ['', 'ק', 'ר', 'ש', 'ת'];
  var s = '';
  var h = n ~/ 100;
  while (h > 4) {
    s += 'ת';
    h -= 4;
  }
  s += hundreds[h];
  final rest = n % 100;
  if (rest == 15) {
    s += 'טו';
  } else if (rest == 16) {
    s += 'טז';
  } else {
    s += tens[rest ~/ 10] + ones[rest % 10];
  }
  if (s.length == 1) return '$s׳';
  return '${s.substring(0, s.length - 1)}״${s.substring(s.length - 1)}';
}

const _hebrewMonths = {
  'Nisan': 'ניסן', 'Iyyar': 'אייר', 'Sivan': 'סיון', 'Tamuz': 'תמוז', 'Av': 'אב', 'Elul': 'אלול',
  'Tishrei': 'תשרי', 'Cheshvan': 'חשון', 'Kislev': 'כסלו', 'Teves': 'טבת', 'Sh’vat': 'שבט',
  'Adar': 'אדר', 'Adar I': 'אדר א׳', 'Adar II': 'אדר ב׳',
};

/// "9th of Kislev, 5787" → (day: 'ט׳', month: 'כסלו', year: 'תשפ״ז').
({String day, String month, String year})? hebrewParts(String english) {
  final m = RegExp(r'^(\d+)\D* of (.+), (\d+)$').firstMatch(english);
  if (m == null) return null;
  return (day: gematria(int.parse(m[1]!)), month: _hebrewMonths[m[2]] ?? m[2]!, year: gematria(int.parse(m[3]!) % 1000));
}
