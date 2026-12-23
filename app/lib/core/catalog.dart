import 'api.dart' show ArtScrollApi;
import 'free_texts.dart' show FreeTexts;
import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

/// How a shelf is read.
enum ViewMode {
  hebrew('Hebrew', 'עב'),
  translation('English', 'En'),
  both('Side by side', '⇆'),
  interlinear('Interlinear', '≡'),
  tzurasHadaf('Tzuras HaDaf', 'דף'),

  /// The Hebrew page with a gloss under every word not yet learned
  /// (core/learn_model.dart). Offered on every shelf with a Hebrew view.
  learn('Learn', 'אב');

  const ViewMode(this.label, this.glyph);
  final String label;
  final String glyph;

  static ViewMode parse(String? value) =>
      ViewMode.values.firstWhere((m) => m.name == value, orElse: () => ViewMode.interlinear);
}

class YomiProgram {
  const YomiProgram(this.type, this.label);
  final String type;
  final String label;
}

/// One shelf of the library. See the original `src/lib/data/categories.js`:
/// the same list, the same rules.
class Category {
  const Category({
    required this.id,
    required this.title,
    required this.description,
    required this.viewModes,
    this.yomi = const [],
    this.position,
    this.titleRules = const [],
    this.tractates = false,
    this.inlineNotes = false,
  });

  final String id;
  final String title;
  final String description;
  final List<ViewMode> viewModes;
  final List<YomiProgram> yomi;

  /// Pulls a printed place ("12b:4") out of an element id.
  final RegExp? position;

  /// Boilerplate stripped from contents entries, applied in order. Strip
  /// premises, never predicates.
  final List<(RegExp, String)> titleRules;

  /// Each book on this shelf is a tractate, and finishing one is a siyum.
  final bool tractates;

  /// One file is one passage here, and its notes are short enough to read
  /// under the text rather than from the notes panel.
  final bool inlineNotes;

  /// The first view mode this shelf supports, preferring [wanted].
  ViewMode modeFor(ViewMode wanted) => viewModes.contains(wanted) ? wanted : viewModes.first;
}

final categories = <Category>[
  const Category(
    id: 'siddur',
    title: 'Siddur',
    description: 'Daily, Shabbat & Yom Tov prayer texts',
    viewModes: [ViewMode.hebrew, ViewMode.learn],
  ),
  const Category(
    id: 'torah-chumash',
    title: 'Torah / Chumash',
    description: 'Five Books of Moshe with commentaries',
    viewModes: [ViewMode.hebrew, ViewMode.translation, ViewMode.both, ViewMode.interlinear, ViewMode.learn],
  ),
  Category(
    id: 'talmud-bavli',
    title: 'Talmud Bavli',
    description: 'The Babylonian Talmud',
    viewModes: const [ViewMode.translation, ViewMode.hebrew, ViewMode.interlinear, ViewMode.both, ViewMode.tzurasHadaf, ViewMode.learn],
    tractates: true,
    yomi: const [
      YomiProgram('dafyomi', 'Daf Yomi'),
      YomiProgram('dirshuamudyomi', 'Amud Yomi'),
      YomiProgram('oraysa', 'Oraysa'),
      YomiProgram('dafweekly', 'Daf Weekly'),
    ],
    position: RegExp(r'(\d+[ab]?)\D+(\d+)'),
  ),
  const Category(
    id: 'talmud-yerushalmi',
    title: 'Talmud Yerushalmi',
    description: 'The Jerusalem Talmud',
    viewModes: [ViewMode.translation, ViewMode.hebrew, ViewMode.interlinear, ViewMode.both, ViewMode.tzurasHadaf, ViewMode.learn],
    tractates: true,
    yomi: [YomiProgram('yerushalmi-schottenstein', 'Yerushalmi Yomi')],
  ),
  Category(
    id: 'mishnios',
    title: 'Mishnios',
    description: 'Six orders of the Mishnah',
    viewModes: const [ViewMode.hebrew, ViewMode.translation, ViewMode.both, ViewMode.interlinear, ViewMode.tzurasHadaf, ViewMode.learn],
    tractates: true,
    inlineNotes: true,
    yomi: const [YomiProgram('mishnayomi', 'Mishnah Yomi'), YomiProgram('perekyomi', 'Perek Yomi')],
    position: RegExp(r'\D+([0-9]+)\D+([0-9]+)'),
  ),
  Category(
    id: 'halachah',
    title: 'Halachah',
    description: 'Jewish law and practical guidance',
    viewModes: const [ViewMode.hebrew, ViewMode.translation, ViewMode.both, ViewMode.interlinear, ViewMode.learn],
    yomi: const [YomiProgram('kitzurshulchanaruch', 'Kitzur Yomi')],
    titleRules: [
      (
        RegExp(
          r'^(?:the\s+)?(?:laws?|halachos)\s+(?:of|governing|concerning|regarding|pertaining\s+to)\s+(?:the\s+|an?\s+)?',
          caseSensitive: false,
        ),
        '',
      ),
      (
        RegExp(
          r'(,?\s+and\s+)(?:the\s+)?(?:laws?|halachos)\s+(?:of|governing|concerning|regarding|pertaining\s+to)\s+',
          caseSensitive: false,
        ),
        r'$1',
      ),
    ],
    position: RegExp(r'\D+([0-9]+)\D+([0-9]+)'),
  ),
  const Category(
    id: 'jewish-thought',
    title: 'Jewish Thought',
    description: 'Hashkafa, Mussar & philosophy',
    viewModes: [ViewMode.hebrew, ViewMode.translation, ViewMode.both, ViewMode.interlinear, ViewMode.learn],
    yomi: [
      YomiProgram('chofetzchaim', 'Chofetz Chaim'),
      YomiProgram('shemirathalashon', 'Shemiras HaLashon'),
    ],
  ),
  const Category(
    id: 'daily-dose-of-torah',
    title: 'Daily Dose Of Torah',
    description: 'Short daily Torah insights',
    viewModes: [ViewMode.hebrew, ViewMode.translation, ViewMode.learn],
  ),
  const Category(
    id: 'rambam',
    title: 'Rambam',
    description: 'Mishneh Torah & Moreh Nevuchim',
    viewModes: [ViewMode.translation, ViewMode.interlinear, ViewMode.both],
    yomi: [
      YomiProgram('rambam1', 'Rambam (1 ch/day)'),
      YomiProgram('rambam3', 'Rambam (3 ch/day)'),
      YomiProgram('seferhamitzvot', 'Sefer HaMitzvos'),
    ],
  ),
  const Category(
    id: 'ebooks',
    title: 'Ebooks',
    description: 'Downloadable Judaica ebooks',
    viewModes: [ViewMode.hebrew, ViewMode.translation, ViewMode.learn],
  ),
];

Category? categoryById(String? id) {
  for (final c in categories) {
    if (c.id == id) return c;
  }
  return null;
}

class CatalogVolume {
  CatalogVolume({
    required this.sku,
    required this.label,
    required this.seq,
    required this.range,
    required this.span,
    required this.subtitle,
  });

  factory CatalogVolume.fromJson(Map<String, dynamic> j) {
    final span = j['span'];
    return CatalogVolume(
      sku: j['sku'] as String,
      label: (j['label'] ?? '') as String,
      seq: (j['seq'] as num?)?.toInt(),
      range: (j['range'] ?? '') as String,
      span: span is List && span.length == 2 ? ((span[0] as num).toInt(), (span[1] as num).toInt()) : null,
      subtitle: (j['subtitle'] ?? '') as String,
    );
  }

  final String sku;
  final String label;
  final int? seq;
  final String range;
  final (int, int)? span;
  final String subtitle;

  String get displayName {
    final parts = [if (label.isNotEmpty) label, if (range.isNotEmpty) range];
    if (parts.isNotEmpty) return parts.join(' · ');
    return subtitle.isNotEmpty ? subtitle : sku;
  }
}

class CatalogBook {
  CatalogBook({
    required this.id,
    required this.slug,
    required this.category,
    required this.cat1,
    required this.lang,
    required this.title,
    required this.description,
    required this.volumes,
  });

  factory CatalogBook.fromJson(Map<String, dynamic> j) => CatalogBook(
        id: j['id'] as String,
        slug: j['slug'] as String,
        category: j['category'] as String,
        cat1: (j['cat1'] ?? '') as String,
        lang: (j['lang'] ?? '') as String,
        title: j['title'] as String,
        description: (j['description'] ?? '') as String,
        volumes: (j['volumes'] as List).map((v) => CatalogVolume.fromJson(v as Map<String, dynamic>)).toList(),
      );

  final String id, slug, category, cat1, lang, title, description;
  final List<CatalogVolume> volumes;

  /// The book page's address. Editions share a slug, so all but English
  /// carry their language: going from a Hebrew spine lands on the Hebrew book.
  String get path => '/library/$category/$slug${lang == 'english' || lang.isEmpty ? '' : '@$lang'}';
}

/// The library: ~291 books, volumes merged and ordered, built offline from the
/// raw store dump (see `scripts/build-books.mjs` in the web app).
/// A language's name for the edition menus.
/// (In the interface's language: English until the interface is translated.)
String languageName(String lang) => switch (lang) {
      'english' => 'English',
      'hebrew' => 'Hebrew',
      'french' => 'French',
      'yiddish' => 'Yiddish',
      freeLang => 'Free',
      _ => lang.isEmpty ? lang : lang[0].toUpperCase() + lang.substring(1),
    };

/// The picture of a volume's cover, among the publisher's files: its SKU in
/// small letters, as every volume in the catalogue has it. Null for a free
/// volume, which has none.
String? coverFile(String sku) => isFreeSku(sku) ? null : '${sku.toLowerCase()}.png';

/// The free edition's `lang`, and its volumes' (core/free_texts.dart).
const freeLang = 'free';
bool isFreeSku(String sku) => sku.startsWith('SEF-');

class Catalog {
  Catalog(this._all) {
    for (final book in _all) {
      for (final volume in book.volumes) {
        _bySku[volume.sku] = (book, volume);
      }
    }
  }

  static Future<Catalog> load() async {
    final raw = await rootBundle.loadString('assets/data/books.json');
    final json = jsonDecode(raw) as Map<String, dynamic>;
    final free = ArtScrollApi.free = FreeTexts.parse(await rootBundle.loadString('assets/data/free_books.json'));
    return Catalog([
      for (final b in json['books'] as List) CatalogBook.fromJson(b as Map<String, dynamic>),
      for (final b in free.books) b.onShelf,
    ]);
  }

  final List<CatalogBook> _all;
  late List<CatalogBook> _shown = _all;

  /// Every book on the shelves.
  List<CatalogBook> get books => _shown;

  /// Whether the free edition is on them (Settings.fetchSefaria: it is read
  /// from Sefaria). Its books are still known by sku, for places kept in them.
  set showFree(bool show) => _shown = show ? _all : [for (final b in _all) if (b.lang != freeLang) b];

  /// Every book but the free edition's: what an account can hold.
  List<CatalogBook> get licensed => [for (final b in _all) if (b.lang != freeLang) b];

  final Map<String, (CatalogBook, CatalogVolume)> _bySku = {};

  List<CatalogBook> _inCategoryRaw(String categoryId, [String? lang]) =>
      books.where((b) => b.category == categoryId && (lang == null || b.lang == lang)).toList();

  /// A shelf's books in reading order. Other editions follow the English
  /// edition's order (the catalog lists them alphabetically otherwise, which
  /// put Bava Basra before Berachos).
  List<CatalogBook> inCategory(String categoryId, [String? lang]) {
    final books = _inCategoryRaw(categoryId, lang);
    if (lang == null || lang == 'english') return books;
    String fold(String t) => t.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
    final order = <String, int>{};
    final english = _inCategoryRaw(categoryId, 'english');
    for (var i = 0; i < english.length; i++) {
      order.putIfAbsent(fold(english[i].title), () => i);
    }
    if (order.isEmpty) return books;
    final indexed = [for (var i = 0; i < books.length; i++) (i, books[i])];
    indexed.sort((a, b) {
      final x = order[fold(a.$2.title)] ?? (1 << 20) + a.$1;
      final y = order[fold(b.$2.title)] ?? (1 << 20) + b.$1;
      return x.compareTo(y);
    });
    return [for (final (_, b) in indexed) b];
  }

  List<String> languagesIn(String categoryId) =>
      (books.where((b) => b.category == categoryId).map((b) => b.lang).toSet().toList()..sort());

  /// A volume of every book sold as part of the library, to ask an account
  /// for: what tells one that holds the whole of it (state/ownership.dart).
  /// Not the free edition, which is everyone's, nor the e-books, novels and
  /// biographies sold one at a time.
  List<String> get librarySample => [
        for (final b in books)
          if (b.cat1 != 'AEB' && b.lang != freeLang)
            if (b.volumes.firstOrNull case final v?) v.sku,
      ];

  CatalogBook? bookBySku(String sku) => _bySku[sku]?.$1;

  /// The editions of a shelf this account is known to open, given what the
  /// store has served or refused ([access], by sku). The free edition is
  /// everyone's.
  Set<String> ownedLangs(String categoryId, Map<String, bool> access) => {
        for (final b in books)
          if (b.category == categoryId && (b.lang == freeLang || b.volumes.any((v) => access[v.sku] == true))) b.lang,
      };

  /// The same book in another edition: same shelf, same title.
  CatalogBook? sibling(CatalogBook book, String lang) {
    if (book.lang == lang) return book;
    String fold(String s) => s.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
    final title = fold(book.title);
    for (final b in books) {
      if (b.category == book.category && b.lang == lang && fold(b.title) == title) return b;
    }
    return null;
  }
  CatalogVolume? volumeBySku(String sku) => _bySku[sku]?.$2;

  /// [slug] may carry its edition, `berachos@hebrew` (see [CatalogBook.path]);
  /// a bare slug is the English edition, else whichever comes first.
  CatalogBook? bookBySlug(String categoryId, String slug) {
    final at = slug.indexOf('@');
    final bare = at < 0 ? slug : slug.substring(0, at);
    final lang = at < 0 ? 'english' : slug.substring(at + 1);
    CatalogBook? any;
    for (final b in books) {
      if (b.category != categoryId || (b.slug != bare && b.id != slug)) continue;
      if (b.id == slug || b.lang == lang) return b;
      any ??= b;
    }
    return any;
  }

  List<String> skusIn(String categoryId, [String? lang]) =>
      inCategory(categoryId, lang).expand((b) => b.volumes.map((v) => v.sku)).toList();

  /// The volume whose printed span holds [position], else the last one that
  /// starts before it, else the first.
  static CatalogVolume? volumeCovering(CatalogBook book, int position) {
    for (final v in book.volumes) {
      if (v.span != null && position >= v.span!.$1 && position <= v.span!.$2) return v;
    }
    for (final v in book.volumes.reversed) {
      if (v.span != null && v.span!.$1 <= position) return v;
    }
    return book.volumes.isEmpty ? null : book.volumes.first;
  }
}
