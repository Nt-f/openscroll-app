/// Forgiving title search for the library.
///
/// Titles are transliterated Hebrew, so one book has many spellings:
/// Shabbos/Shabbat, Succah/Sukkah, Kesubos/Ketubot, Taanis/Ta'anit. Both the
/// query and the title are folded to one spelling before they are compared,
/// and what still differs is forgiven by subsequence and edit-distance
/// matching, so a typo or a half-typed word still finds the book.
library;

/// One spelling for the many ways a Hebrew word is written in English.
String foldTranslit(String s) {
  var t = s.toLowerCase().replaceAll(RegExp(r"['’`״׳\-]"), '');
  t = t
      .replaceAll('sh', 's')
      .replaceAll('ch', 'h')
      .replaceAll('kh', 'h')
      .replaceAll('tz', 'z')
      .replaceAll('ts', 'z')
      .replaceAll('ph', 'f')
      .replaceAll('ck', 'k')
      .replaceAll('c', 'k')
      .replaceAll('q', 'k')
      .replaceAll('th', 't')
      .replaceAll('t', 's') // the sav/tav: Kesubos and Ketubot alike
      .replaceAll('y', 'i')
      .replaceAll('ei', 'e')
      .replaceAll('ai', 'e')
      .replaceAll('w', 'v');
  t = t.replaceAllMapped(RegExp(r'(.)\1+'), (m) => m[1]!); // doubled letters
  t = t.replaceAllMapped(RegExp(r'([aeiou])h\b'), (m) => m[1]!); // final -ah/-eh
  t = t.replaceAll(RegExp(r'[aeiou]s\b'), 's'); // -os, -as, -is: Shabbos and Shabbat
  return t.replaceAll(RegExp(r'[^a-z0-9֐-׿ ]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
}

int _distance(String a, String b) {
  if (a == b) return 0;
  if (a.isEmpty) return b.length;
  if (b.isEmpty) return a.length;
  var prev = List<int>.generate(b.length + 1, (i) => i);
  for (var i = 0; i < a.length; i++) {
    final cur = List<int>.filled(b.length + 1, 0)..[0] = i + 1;
    for (var j = 0; j < b.length; j++) {
      final cost = a.codeUnitAt(i) == b.codeUnitAt(j) ? 0 : 1;
      cur[j + 1] = [prev[j + 1] + 1, cur[j] + 1, prev[j] + cost].reduce((x, y) => x < y ? x : y);
    }
    prev = cur;
  }
  return prev[b.length];
}

/// How well [query] matches [candidates] (a title, its Hebrew name…): 0 for
/// no match, higher for better. Hebrew queries are matched as written.
double fuzzyScore(String query, Iterable<String> candidates) {
  final hebrew = RegExp(r'[֐-׿]').hasMatch(query);
  final q = hebrew ? query.replaceAll(RegExp(r'[֑-ׇ״׳"\x27]'), '').trim() : foldTranslit(query);
  if (q.isEmpty) return 0;
  var best = 0.0;
  for (final raw in candidates) {
    if (raw.isEmpty) continue;
    final t = hebrew ? raw.replaceAll(RegExp(r'[֑-ׇ״׳"\x27]'), '') : foldTranslit(raw);
    if (t.isEmpty) continue;
    double score = 0;
    if (t == q) {
      score = 100;
    } else if (t.startsWith(q)) {
      score = 92;
    } else if (t.split(' ').any((w) => w.startsWith(q))) {
      score = 84;
    } else if (t.contains(q)) {
      score = 76;
    } else {
      final qs = q.split(' ');
      final ws = t.split(' ');
      if (qs.every((x) => ws.any((w) => w.startsWith(x)))) {
        score = 70;
      } else {
        // A typo: the closest word within an edit or two.
        if (!hebrew && q.length >= 3) {
          for (final w in ws) {
            final head = w.length > q.length ? w.substring(0, q.length) : w;
            // A dropped vowel (brachos, Berachos) is one edit from the whole
            // word; a half-typed one is close to its beginning.
            final whole = _distance(q, w);
            final start = _distance(q, head);
            final d = whole < start ? whole : start;
            final allowed = q.length >= 7 ? 2 : 1;
            if (d <= allowed) score = score < 60 - d * 8 ? 60 - d * 8.0 : score;
          }
        }
      }
    }
    if (score > best) best = score;
  }
  return best;
}
