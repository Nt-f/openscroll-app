import 'dart:math';

import 'package:xml/xml.dart';

import 'xml_utils.dart';

/// Bump when passage extraction changes, so stale indexes are rebuilt rather
/// than silently kept.
const indexVersion = 3;

final _hebrewMarks = RegExp('[֑-ׇ]');
const _finals = {'ך': 'כ', 'ם': 'מ', 'ן': 'נ', 'ף': 'פ', 'ץ': 'צ'};
final _hebrewPrefixes = RegExp('^[ובלכמשה]');
final _hebrewLetter = RegExp('[א-ת]');

bool _isHebrew(String token) => _hebrewLetter.hasMatch(token);

const _diacritics = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ä': 'a', 'ã': 'a', 'å': 'a', 'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e',
  'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i', 'ò': 'o', 'ó': 'o', 'ô': 'o', 'ö': 'o', 'õ': 'o', 'ù': 'u',
  'ú': 'u', 'û': 'u', 'ü': 'u', 'ç': 'c', 'ñ': 'n', 'ý': 'y', 'ÿ': 'y',
};

String normalise(String text) {
  final lower = text.toLowerCase().replaceAll(_hebrewMarks, '');
  final out = StringBuffer();
  for (final ch in lower.split('')) {
    if ('"\'׳״‘’“”'.contains(ch)) continue;
    out.write(_diacritics[ch] ?? ch);
  }
  return out.toString();
}

List<String> tokenise(String text) =>
    normalise(text).split(RegExp('[^0-9a-zא-ת]+')).where((t) => t.length > 1).toList();

/// A word reduced to the consonants competing transliterations agree on —
/// *shabbos*, *shabbat* and *shabbes* meet here.
String skeleton(String token) {
  if (_isHebrew(token)) {
    final folded = token.split('').map((c) => _finals[c] ?? c).join();
    final stripped = folded.replaceAll(RegExp('[אהוי]'), '');
    return stripped.isEmpty ? folded : stripped;
  }
  var t = token;
  if (t.length > 2 && t.endsWith('h')) t = t.substring(0, t.length - 1);
  t = t.replaceFirst(RegExp('^h'), 'X');
  t = t
      .replaceAll('sh', 'S')
      .replaceAll(RegExp('ch|kh|gh'), 'X')
      .replaceAll(RegExp('ts|tz'), 'C')
      .replaceAll('th', 'T')
      .replaceAll(RegExp('[bv]'), 'B')
      .replaceAll(RegExp('[kqc]'), 'K')
      .replaceAll(RegExp('[pf]'), 'P')
      .replaceAll(RegExp('[st]'), 'T')
      .replaceAll(RegExp('[wy]'), '')
      .replaceAll(RegExp('[aeiou]'), '')
      .replaceAllMapped(RegExp(r'(.)\1+'), (m) => m[1]!);
  return t.isEmpty ? token : t;
}

/// Both readings of a word whose first letter may be a prefix or a root letter.
List<String> variants(String token) {
  final primary = skeleton(token);
  if (_isHebrew(token) && token.length > 3 && _hebrewPrefixes.hasMatch(token)) {
    final stripped = skeleton(token.substring(1));
    if (stripped.isNotEmpty && stripped != primary) return [primary, stripped];
  }
  return [primary];
}

const _concepts = [
  ['sabbath', 'shabbos', 'shabbat', 'shabbes'],
  ['blessing', 'blessings', 'berachah', 'berachos', 'berachot', 'bracha', 'brocho'],
  ['prayer', 'prayers', 'tefillah', 'tefillos', 'davening'],
  ['phylacteries', 'tefillin'],
  ['fringes', 'tzitzis', 'tzitzit', 'tallis', 'tallit'],
  ['doorpost', 'mezuzah', 'mezuzos'],
  ['synagogue', 'shul', 'beis knesses'],
  ['mourning', 'mourner', 'aveilus', 'aveilut', 'shiva', 'shivah'],
  ['festival', 'holiday', 'yom tov', 'chag', 'moed'],
  ['new moon', 'rosh chodesh'],
  ['fast', 'fasting', 'taanis', 'taanit'],
  ['ritual bath', 'mikveh', 'mikvah'],
  ['charity', 'tzedakah'],
  ['repentance', 'teshuvah'],
  ['circumcision', 'bris', 'brit', 'milah'],
  ['marriage', 'wedding', 'kiddushin', 'nisuin', 'chupah'],
  ['divorce', 'get', 'gittin'],
  ['kosher', 'kashrus', 'kashrut'],
  ['leaven', 'leavened', 'chametz', 'chometz'],
  ['unleavened', 'matzah', 'matzos'],
  ['passover', 'pesach'],
  ['new year', 'rosh hashanah'],
  ['atonement', 'yom kippur'],
  ['booths', 'tabernacles', 'sukkos', 'sukkot', 'succah'],
  ['purim', 'lots'],
  ['chanukah', 'hanukkah', 'dedication'],
  ['washing', 'netilas yadayim', 'netilat yadayim'],
  ['grace after meals', 'birkas hamazon', 'bentching'],
  ['ram horn', 'shofar'],
  ['four species', 'lulav', 'esrog', 'etrog'],
  ['omer', 'sefirah'],
  ['ninth of av', 'tisha bav'],
  ['vow', 'oath', 'neder', 'nedarim', 'shevuah'],
  ['interest', 'usury', 'ribbis', 'ribbit'],
  ['theft', 'stealing', 'gezel', 'geneivah'],
  ['damages', 'nezikin'],
  ['witness', 'witnesses', 'eidus', 'eidut'],
  ['court', 'beis din'],
  ['priest', 'kohen', 'kohanim'],
  ['levite', 'levi'],
  ['firstborn', 'bechor'],
  ['redemption', 'pidyon'],
  ['tithe', 'maaser'],
  ['sacrifice', 'offering', 'korban', 'korbanos'],
  ['temple', 'beis hamikdash', 'mikdash'],
  ['torah reading', 'krias hatorah', 'leining'],
  ['candle', 'candles', 'lamp', 'lamps', 'ner', 'neros'],
  ['meal', 'meals', 'seudah', 'seudos'],
  ['bread', 'challah', 'hamotzi'],
  ['wine', 'kiddush', 'havdalah'],
  ['sick', 'illness', 'choleh', 'cholim'],
  ['death', 'died', 'meis', 'niftar'],
  ['idolatry', 'avodah zarah'],
  ['gentile', 'nochri', 'akum'],
  ['scroll', 'sefer torah'],
  ['tractate', 'masechta'],
  ['chapter', 'perek', 'perakim'],
  ['law', 'laws', 'halachah', 'halachos', 'halacha'],
];

List<String> keysFor(String token) => ['=$token', ...variants(token)];

final Map<String, Set<String>> _expansions = () {
  final map = <String, Set<String>>{};
  for (final group in _concepts) {
    final words = group.expand(tokenise).toSet();
    for (final word in words) {
      for (final key in variants(word)) {
        final set = map.putIfAbsent(key, () => <String>{});
        set.addAll(words.where((o) => o != word));
      }
    }
  }
  return map;
}();

final _stop = {
  'the', 'and', 'that', 'for', 'with', 'his', 'her', 'from', 'not', 'but', 'are', 'was',
  'this', 'they', 'you', 'has', 'have', 'who', 'one', 'all', 'may', 'can', 'its',
}.map(skeleton).toSet();

class Passage {
  Passage({required this.file, required this.anchor, required this.section, required this.heading, required this.en, required this.he});

  factory Passage.fromJson(Map<String, dynamic> j) => Passage(
        file: j['f'] as String,
        anchor: j['a'] as String,
        section: j['s'] as String,
        heading: j['h'] as String,
        en: j['e'] as String,
        he: j['w'] as String,
      );

  final String file, anchor, section, heading, en, he;

  Map<String, dynamic> toJson() => {'f': file, 'a': anchor, 's': section, 'h': heading, 'e': en, 'w': he};
}

const _passageWords = 45;
const _headings = {'chapter-title', 'h1-title', 'h2-title', 'h3-title', 'h4-title', 'h5-title', 'h6-title'};

/// Cuts a file into passages of about forty-five words, breaking at headings
/// so no passage straddles two chapters.
List<Passage> passagesFromXml(String xml, String file, String section) {
  final doc = tryParseXml(xml);
  if (doc == null) return const [];
  final passages = <Passage>[];
  var heading = '';
  String? anchor;
  final en = StringBuffer();
  final he = StringBuffer();
  var words = 0;

  void flush() {
    if (anchor != null && (en.isNotEmpty || he.isNotEmpty)) {
      passages.add(Passage(file: file, anchor: anchor!, section: section, heading: heading, en: collapse(en.toString()), he: collapse(he.toString())));
    }
    anchor = null;
    en.clear();
    he.clear();
    words = 0;
  }

  for (final node in doc.descendants.whereType<XmlElement>()) {
    final tag = node.tag;
    if (_headings.contains(tag)) {
      flush();
      heading = collapse(node.innerText);
      continue;
    }
    if (tag != 'phrase' && tag != 'orig-phrase') continue;
    final clone = node.copy();
    clone.descendants.whereType<XmlElement>().where((e) => e.tag == 'xref' || e.tag == 'extref').toList().forEach((e) => e.remove());
    final translation = clone.firstNamed('translation');
    final original = clone.firstNamed('original');
    final e = collapse(translation != null ? readableText(translation) : '');
    final h = collapse(tag == 'orig-phrase' ? readableText(clone) : (original != null ? readableText(original) : ''));
    if (e.isEmpty && h.isEmpty) continue;
    anchor ??= node.getAttribute('id') ?? '';
    en.write(' $e');
    he.write(' $h');
    words += e.isEmpty ? 0 : e.split(' ').length;
    if (words >= _passageWords) flush();
  }
  flush();
  return passages;
}

class _Posting {
  _Posting(this.doc, this.tf);
  final int doc;
  final double tf;
}

/// BM25 over one book's passages.
class Scorer {
  Scorer(this.passages) {
    var total = 0;
    for (var i = 0; i < passages.length; i++) {
      final p = passages[i];
      final terms = [...tokenise(p.en), ...tokenise(p.he)].expand(keysFor).toList();
      final context = [...tokenise(p.heading), ...tokenise(p.section)].expand(keysFor);
      final counts = <String, double>{};
      for (final t in terms) {
        counts[t] = (counts[t] ?? 0) + 1;
      }
      for (final t in context) {
        counts[t] = (counts[t] ?? 0) + 0.5;
      }
      counts.forEach((term, tf) => _postings.putIfAbsent(term, () => []).add(_Posting(i, tf)));
      final length = terms.isEmpty ? 1 : terms.length;
      _lengths.add(length);
      total += length;
    }
    _average = total / max(1, passages.length);
  }

  final List<Passage> passages;
  final _postings = <String, List<_Posting>>{};
  final _lengths = <int>[];
  late final double _average;

  static const _k1 = 1.4;
  static const _b = 0.7;

  /// Every passage that matches any of [terms], ranked: the "any of these
  /// words" search.
  List<Hit> search(List<QueryTerm> terms, {required String sku, required String book}) =>
      find(SearchQuery.of(terms, SearchMode.any), sku: sku, book: book);

  List<Hit> find(SearchQuery query, {required String sku, required String book}) {
    final terms = query.terms;
    if (terms.isEmpty) return const [];
    final scores = <int, double>{};
    final matched = <int, Set<String>>{};
    final groupsHit = <int, Set<int>>{};
    for (final term in terms) {
      final postings = _postings[term.key];
      if (postings == null) continue;
      final n = passages.length;
      final idf = log(1 + (n - postings.length + 0.5) / (postings.length + 0.5));
      for (final p in postings) {
        final length = _lengths[p.doc];
        final norm = p.tf * (_k1 + 1) / (p.tf + _k1 * (1 - _b + _b * (length / _average)));
        scores[p.doc] = (scores[p.doc] ?? 0) + idf * norm * term.weight;
        if (!term.optional) groupsHit.putIfAbsent(p.doc, () => {}).add(term.group);
        if (term.weight == Weight.literal) matched.putIfAbsent(p.doc, () => {}).add(term.key);
      }
    }
    final required = query.mode == SearchMode.any ? 0 : query.groups;
    bool keep(int doc) {
      if ((groupsHit[doc]?.length ?? 0) < required) return false;
      if (query.mode != SearchMode.exact) return true;
      // The index has no positions, so a passage holding every word is only
      // a candidate: the words must also stand together, in order, on one
      // side of the page. Headings feed the index but not this check.
      final p = passages[doc];
      return containsRun(tokenise(p.en), query.phrase) || containsRun(tokenise(p.he), query.phrase);
    }

    return [
      for (final e in scores.entries)
        if (keep(e.key))
          Hit(passage: passages[e.key], sku: sku, book: book, score: e.value, matched: matched[e.key]?.toList() ?? const []),
    ];
  }
}

/// Whether [phrase] appears as a contiguous run in [tokens].
bool containsRun(List<String> tokens, List<String> phrase) => runStarts(tokens, phrase).isNotEmpty;

/// Where [phrase] begins in [tokens], each time it does.
List<int> runStarts(List<String> tokens, List<String> phrase) {
  if (phrase.isEmpty || phrase.length > tokens.length) return const [];
  final out = <int>[];
  outer:
  for (var i = 0; i + phrase.length <= tokens.length; i++) {
    for (var j = 0; j < phrase.length; j++) {
      if (tokens[i + j] != phrase[j]) continue outer;
    }
    out.add(i);
  }
  return out;
}

abstract final class Weight {
  static const literal = 1.0;
  static const spelling = 0.5;
  static const concept = 0.35;
  static const conceptSpelling = 0.3;
}

class QueryTerm {
  QueryTerm(this.key, this.weight, [this.group = 0, this.optional = false]);
  final String key;
  final double weight;

  /// Which typed word this term stands for. "All these words" wants every
  /// group matched, by the word itself or by anything it expanded to.
  final int group;

  /// A little word ("of", "in") that ranks but is not required: "wife of
  /// David" should find "David's wife".
  final bool optional;
}

/// Words "all these words" does not insist on. Compared as typed, not by
/// skeleton: folded, "in" would also excuse "Noah".
const _optionalWords = {
  'of', 'in', 'to', 'is', 'be', 'on', 'at', 'as', 'by', 'it', 'or', 'so', 'if', 'an', 'do', 'we', 'us',
  'he', 'me', 'my', 'him', 'she', 'our', 'your', 'their', 'them', 'into', 'upon', 'unto', 'then', 'than',
};

/// How the words of a query combine, as the official app offers them.
enum SearchMode { all, exact, any }

/// A query ready for the index: its weighted terms, and for an exact search
/// the folded words that must stand together.
class SearchQuery {
  SearchQuery._(this.mode, this.terms, this.phrase);

  factory SearchQuery(String text, {SearchMode mode = SearchMode.all}) => SearchQuery._(
        mode,
        expandQuery(text, mode: mode),
        mode == SearchMode.exact ? tokenise(text) : const [],
      );

  factory SearchQuery.of(List<QueryTerm> terms, SearchMode mode) => SearchQuery._(mode, terms, const []);

  final SearchMode mode;
  final List<QueryTerm> terms;
  final List<String> phrase;

  bool get isEmpty => terms.isEmpty;

  /// How many typed words must each be matched for "all these words".
  int get groups => terms.where((t) => !t.optional).map((t) => t.group).toSet().length;
}

/// The query's terms, each weighted by how it was reached: typed, a spelling
/// variant, a concept synonym, or a synonym's variant.
///
/// An exact search is the typed words only, stopwords and all: "the" is part
/// of a phrase, and *shabbat* is not the phrase *shabbos*. The other modes
/// let a concept synonym stand in for its word, so "sabbath candles" still
/// finds *Shabbos candles* when all words are wanted.
List<QueryTerm> expandQuery(String query, {SearchMode mode = SearchMode.any}) {
  if (mode == SearchMode.exact) {
    final tokens = tokenise(query);
    return [for (final (i, t) in tokens.toSet().indexed) QueryTerm('=$t', Weight.literal, i)];
  }
  // Keyed by group as well, so a form two typed words share counts for both.
  final terms = <(int, String), double>{};
  final optional = <int>{};
  var group = 0;
  void bump(String key, double w) => terms[(group, key)] = max(terms[(group, key)] ?? 0, w);
  for (final token in tokenise(query)) {
    final forms = variants(token);
    if (forms.every(_stop.contains)) continue;
    group++;
    if (_optionalWords.contains(token)) optional.add(group);
    bump('=$token', Weight.literal);
    for (final k in forms) {
      bump(k, Weight.spelling);
    }
    final related = <String>{};
    for (final k in forms) {
      related.addAll(_expansions[k] ?? const {});
    }
    for (final word in related) {
      bump('=$word', Weight.concept);
      for (final k in variants(word)) {
        bump(k, Weight.conceptSpelling);
      }
    }
  }
  return terms.entries.map((e) => QueryTerm(e.key.$2, e.value, e.key.$1, optional.contains(e.key.$1))).toList();
}

class Hit {
  Hit({required this.passage, required this.sku, required this.book, required this.score, required this.matched});
  final Passage passage;
  final String sku;
  final String book;
  final double score;
  final List<String> matched;
}

class SnippetPart {
  SnippetPart(this.text, this.hit);
  String text;
  final bool hit;
}

/// A window of text around the first literal match. Only typed words are
/// highlighted: lighting up folded forms reads as a bug. With a [phrase]
/// (an exact search) only the phrase itself lights up, not every stray
/// "the" of it elsewhere in the passage.
List<SnippetPart> snippet(String text, List<QueryTerm> terms, {int width = 26, List<String> phrase = const []}) {
  if (text.isEmpty) return const [];
  final wanted = terms.where((t) => t.weight == Weight.literal).map((t) => t.key).toSet();
  final loose = terms.map((t) => t.key).toSet();
  final pieces = <String>[];
  text.splitMapJoin(RegExp(r'\s+'), onMatch: (m) {
    pieces.add(m[0]!);
    return '';
  }, onNonMatch: (s) {
    pieces.add(s);
    return '';
  });
  bool isWord(String p) => RegExp('[0-9a-zא-ת]').hasMatch(normalise(p));
  final marks = pieces.map((p) => isWord(p) && tokenise(p).expand(keysFor).any(loose.contains)).toList();
  var strong = pieces.map((p) => isWord(p) && tokenise(p).expand(keysFor).any(wanted.contains)).toList();
  if (phrase.isNotEmpty) {
    // The passage's words, each remembering the piece it came from, so a
    // run found among the words can be lit piece by piece.
    final tokens = <String>[];
    final owner = <int>[];
    for (var i = 0; i < pieces.length; i++) {
      for (final t in tokenise(pieces[i])) {
        tokens.add(t);
        owner.add(i);
      }
    }
    final runs = runStarts(tokens, phrase);
    if (runs.isNotEmpty) {
      strong = List.filled(pieces.length, false);
      for (final start in runs) {
        for (var i = owner[start]; i <= owner[start + phrase.length - 1]; i++) {
          strong[i] = true;
        }
      }
    }
  }
  var anchor = strong.indexOf(true);
  if (anchor == -1) anchor = marks.indexOf(true);
  final centre = anchor == -1 ? 0 : anchor;
  final span = width * 2;
  final start = max(0, centre - span);
  final end = min(pieces.length, centre + span);
  final parts = <SnippetPart>[];
  if (start > 0) parts.add(SnippetPart('… ', false));
  for (var i = start; i < end; i++) {
    final hit = strong[i];
    if (parts.isNotEmpty && parts.last.hit == hit) {
      parts.last.text += pieces[i];
    } else {
      parts.add(SnippetPart(pieces[i], hit));
    }
  }
  if (end < pieces.length) parts.add(SnippetPart(' …', false));
  return parts;
}
