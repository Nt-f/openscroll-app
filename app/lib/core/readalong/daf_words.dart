/// The printed Vilna page's words, each with how it is read.
///
/// The page is printed without vowels, and with abbreviations (ק"ש, קמ"ל),
/// so what is on it does not say how it sounds. The elucidation beside it
/// has the same words pointed and written out, and the publisher links the
/// two phrase by phrase; within a phrase they are paired here, word by word,
/// by their letters.
library;

import 'dart:math' as math;

import '../../render/model.dart';
import '../../render/tzuras_hadaf.dart';
import 'words.dart';

/// Printed words (indexes into the phrase's own) and the words they are read
/// as: usually one and one; an abbreviation is several read as one is
/// printed, and now and then two printed are one in the other text.
class DafReading {
  const DafReading(this.printed, this.read);
  final List<int> printed;
  final List<ReadWord> read;
}

bool _isLetter(int c) => c >= 0x05D0 && c <= 0x05EA;
const _finals = {0x05DA: 0x05DB, 0x05DD: 0x05DE, 0x05DF: 0x05E0, 0x05E3: 0x05E4, 0x05E5: 0x05E6};

/// The letters alone, final forms as the ordinary ones: a word cut short or
/// joined to another changes which it ends in.
List<int> _letters(String s) => [
      for (final c in s.codeUnits)
        if (_isLetter(c)) _finals[c] ?? c,
    ];

bool _isMark(int c) => c == 0x22 || c == 0x27 || c == 0x05F3 || c == 0x05F4 || c == 0x2019 || c == 0x201D;

/// ו, י and א come and go between two spellings of one word.
bool _light(int c) => c == 0x05D5 || c == 0x05D9 || c == 0x05D0;

/// How unlike two words' letters are: 0 the same, 1 nothing in common.
double _unlike(List<int> a, List<int> b) {
  if (a.isEmpty || b.isEmpty) return 1;
  double cost(int c) => _light(c) ? 0.35 : 1;
  var row = List<double>.filled(b.length + 1, 0);
  for (var j = 0; j < b.length; j++) {
    row[j + 1] = row[j] + cost(b[j]);
  }
  for (var i = 0; i < a.length; i++) {
    final next = List<double>.filled(b.length + 1, 0)..[0] = row[0] + cost(a[i]);
    for (var j = 0; j < b.length; j++) {
      next[j + 1] = [
        row[j] + (a[i] == b[j] ? 0 : math.max(cost(a[i]), cost(b[j]))),
        row[j + 1] + cost(a[i]),
        next[j] + cost(b[j]),
      ].reduce(math.min);
    }
    row = next;
  }
  return math.min(1, row[b.length] / math.max(a.length, b.length));
}

/// Whether [short]'s letters are the beginnings of [words], in order, some
/// letters of every one: קמל of קמשמע לן.
bool _abbreviates(List<int> short, List<List<int>> words, [int at = 0, int word = 0]) {
  if (word == words.length) return at == short.length;
  final w = words[word];
  for (var n = 1; n <= w.length && at + n <= short.length && short[at + n - 1] == w[n - 1]; n++) {
    if (_abbreviates(short, words, at + n, word + 1)) return true;
  }
  return false;
}

const _skip = 0.75;
const _mostRead = 6;

/// Pairs one phrase's [printed] words with [pointed], the same phrase in the
/// elucidation (empty when that is not to be had). Every printed word that
/// is read is in the answer, once, in order; one with no counterpart is read
/// from its letters alone.
///
/// A whole amud can be paired at once with [slack]: how far, in words, the
/// two may drift from keeping pace with each other.
List<DafReading> pairDafWords(List<String> printed, List<ReadWord> pointed, {int? slack}) {
  // What is in parentheses is a reference or a crossed-out reading: not said.
  final said = <int>[];
  var depth = 0;
  for (final (i, w) in printed.indexed) {
    final opens = w.contains('('), closes = w.contains(')');
    if (depth == 0 && !opens && _letters(w).isNotEmpty) said.add(i);
    if (opens) depth = 1;
    if (closes) depth = 0;
  }
  final a = [for (final i in said) _letters(printed[i])];
  final short = [for (final i in said) printed[i].codeUnits.any(_isMark)];
  final b = [for (final w in pointed) _letters(w.text)];
  final n = a.length, m = b.length;

  // The least costly pairing of the first i printed with the first j pointed.
  final cost = [for (var i = 0; i <= n; i++) List<double>.filled(m + 1, double.infinity)];
  final from = [for (var i = 0; i <= n; i++) List<(int, int)>.filled(m + 1, (0, 0))];
  cost[0][0] = 0;
  for (var i = 0; i <= n; i++) {
    final pace = n == 0 ? 0 : i * m ~/ n;
    for (var j = slack == null ? 0 : math.max(0, pace - slack); j <= (slack == null ? m : math.min(m, pace + slack)); j++) {
      final here = cost[i][j];
      if (here == double.infinity) continue;
      void step(int di, int dj, double c) {
        if (here + c < cost[i + di][j + dj]) {
          cost[i + di][j + dj] = here + c;
          from[i + di][j + dj] = (di, dj);
        }
      }

      // One word here printed as two there: only when the two together are
      // that word, or a word the other text lacks is hung on its neighbour.
      void joined(int di, int dj, double unlike) {
        if (unlike <= 0.2) step(di, dj, 0.15 + unlike * 1.5);
      }

      if (i < n) step(1, 0, _skip);
      if (j < m) step(0, 1, _skip);
      if (i == n || j == m) continue;
      // Words with little in common are not one word spelled two ways; but a
      // numeral (ד' for ארבעה) stands for one that looks nothing like it.
      final unlike = _unlike(a[i], b[j]);
      if (short[i] && _abbreviates(a[i], [b[j]])) {
        step(1, 1, 0.1);
      } else if (unlike <= 0.6) {
        step(1, 1, unlike * 1.5);
      } else if (short[i] && a[i].length <= 2) {
        step(1, 1, 1.3);
      }
      for (var k = 2; k <= _mostRead && j + k <= m; k++) {
        final words = b.sublist(j, j + k);
        if (short[i] && _abbreviates(a[i], words)) {
          step(1, k, 0.1);
        } else if (k == 2) {
          joined(1, k, _unlike(a[i], [...words[0], ...words[1]]));
        }
      }
      if (i + 2 <= n && !short[i] && !short[i + 1]) joined(2, 1, _unlike([...a[i], ...a[i + 1]], b[j]));
    }
  }

  final out = <DafReading>[];
  // Drifted further apart than was allowed for: nothing can be said.
  if (cost[n][m] == double.infinity) return [for (final i in said) DafReading([i], _plain(printed[i]))];
  var i = n, j = m;
  while (i > 0 || j > 0) {
    final (di, dj) = from[i][j];
    if (di > 0) {
      final mine = [for (var k = i - di; k < i; k++) said[k]];
      if (dj > 0) {
        out.add(DafReading(mine, pointed.sublist(j - dj, j)));
      } else {
        out.add(DafReading(mine, _plain(printed[mine.first])));
      }
    }
    i -= di;
    j -= dj;
  }
  return out.reversed.toList();
}

/// What the commonest abbreviations stand for, for a page read without the
/// elucidation (the free Vilna edition alone): counted over the Hebrew
/// edition's own writing out of them.
const _writtenOut = {
  'אל': 'אמר ליה', 'אר': 'אמר רבי', 'תר': 'תנו רבנן', 'מט': 'מאי טעמא', 'תש': 'תא שמע', 'רשבג': 'רבן שמעון בן גמליאל', //
  'רש': 'רבי שמעון', 'הקבה': 'הקדוש ברוך הוא', 'קמל': 'קא משמע לן', 'שמ': 'שמע מינה', 'אכ': 'אם כן', 'אעפ': 'אף על פי',
  'רמ': 'רבי מאיר', 'תל': 'תלמוד לומר', 'רא': 'רבי אליעזר', 'למד': 'למאן דאמר', 'אעג': 'אף על גב', 'הנ': 'הכי נמי',
  'רע': 'רבי עקיבא', 'חכא': 'חכמים אומרים', 'קש': 'קריאת שמע', 'רל': 'ריש לקיש', 'כע': 'כולי עלמא', 'הק': 'הכי קאמר',
  'הא': 'הוה אמינא', 'ממ': 'מכל מקום', 'אחכ': 'אחר כך', 'רבשע': 'רבונו של עולם', 'קו': 'קל וחומר', 'רנ': 'רב נחמן',
  'בש': 'בית שמאי', 'בה': 'בית הלל', 'כש': 'כל שכן', 'סד': 'סלקא דעתך', 'עכ': 'עד כאן', 'יא': 'יש אומרים', 'עפ': 'על פי',
  'עג': 'על גבי', 'אנ': 'אי נמי', 'כת': 'כי תימא', 'בדא': 'במה דברים אמורים', 'דה': 'דברי הכל', 'עי': 'על ידי', 'אה': 'אי הכי',
  'הד': 'היכי דמי', 'המ': 'הני מילי', 'לל': 'למה לי', 'הבע': 'הכא במאי עסקינן', 'עמ': 'על מנת', 'לק': 'לא קשיא', 'ר': 'רבי',
};

/// A printed word read without the elucidation's help.
List<ReadWord> _plain(String word) {
  final own = readWords(word);
  if (own.length != 1 || own.single.vocalized || !word.codeUnits.any(_isMark)) return own;
  final letters = String.fromCharCodes(word.codeUnits.where(_isLetter));
  if (_writtenOut[letters] case final whole?) return readWords(whole);
  if (letters.length > 1 && 'ודכלבהש'.contains(letters[0])) {
    if (_writtenOut[letters.substring(1)] case final whole?) return readWords('${letters[0]}$whole');
  }
  return own;
}

/// [layout] with its phrases put together line by line as [lines] has them:
/// for the free edition, whose text no one has linked to the printed page's
/// phrases as the publisher has the elucidation's.
///
/// [lines] are the text's own phrases in order, by id. The two are the same
/// Gemara, so the amud is paired word by word from end to end, and each
/// printed phrase goes with the line most of its words are in. A phrase then
/// lights, and is translated, a line at a time.
DafLayout dafByLines(DafLayout layout, Map<String, PhrasePair> lines) {
  final ids = <String>[], pointed = <ReadWord>[], lineOf = <int>[];
  for (final MapEntry(key: id, value: pair) in lines.entries) {
    for (final w in readWords(_original(pair) ?? '')) {
      pointed.add(w);
      lineOf.add(ids.length);
    }
    ids.add(id);
  }
  if (pointed.isEmpty) return layout;
  final at = {for (final (i, w) in pointed.indexed) w: i};
  final printed = <String>[], phraseOf = <int>[];
  for (final (i, p) in layout.phrases.indexed) {
    for (final id in p.words) {
      printed.add(layout.words[id]?.text ?? '');
      phraseOf.add(i);
    }
  }
  final votes = [for (final _ in layout.phrases) <int, int>{}];
  for (final r in pairDafWords(printed, pointed, slack: 90)) {
    final line = r.read.isEmpty ? null : at[r.read.first];
    if (line == null) continue;
    for (final i in r.printed) {
      votes[phraseOf[i]].update(lineOf[line], (n) => n + 1, ifAbsent: () => 1);
    }
  }
  // Never back to an earlier line; a phrase none of whose words were found
  // stays with the one before it.
  final groups = <int, List<PagePhrase>>{};
  var line = 0;
  for (final (i, p) in layout.phrases.indexed) {
    final best = votes[i].entries.fold<MapEntry<int, int>?>(null, (a, b) => a == null || b.value > a.value ? b : a);
    if (best != null && best.key > line) line = best.key;
    (groups[line] ??= []).add(p);
  }
  final phrases = [
    for (final MapEntry(key: line, value: group) in groups.entries)
      PagePhrase(
        group.first.id,
        ids[line],
        [for (final p in group) ...p.rects],
        {for (final p in group) ...p.comments}.toList(),
        {for (final p in group) ...p.notes}.toList(),
        [for (final p in group) ...p.words],
        group.map((p) => p.text).join(' '),
      ),
  ];
  final group = {for (final g in groups.values) for (final p in g) p.id: g.first.id};
  return DafLayout(phrases, layout.comments, {for (final e in layout.citedBy.entries) e.key: {for (final id in e.value) group[id] ?? id}.toList()}, layout.notes, layout.words);
}

/// One word as the reader of a traditional page says it, and where it is
/// printed: which phrase, and which of the page's words ([PageWord] ids;
/// none where the page has no boxes for its words).
class DafSpoken {
  const DafSpoken(this.phrase, this.words, this.word);
  final String phrase;
  final List<String> words;
  final ReadWord word;
}

/// Everything read aloud on a daf, in order.
List<DafSpoken> dafSpoken(DafLayout layout, Map<String, PhrasePair> pairs) => [
      for (final p in layout.phrases)
        if (p.words.isEmpty)
          for (final w in readWords(_original(pairs[p.rid]) ?? p.text)) DafSpoken(p.id, const [], w)
        else
          for (final r in pairDafWords([for (final id in p.words) layout.words[id]?.text ?? ''], readWords(_original(pairs[p.rid]) ?? '')))
            for (final w in r.read) DafSpoken(p.id, [for (final i in r.printed) p.words[i]], w),
    ];

String? _original(PhrasePair? pair) => pair == null || pair.original.isEmpty ? null : pair.original.map((r) => r.text).join();
