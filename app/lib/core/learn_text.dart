import 'dart:convert';

import 'package:crypto/crypto.dart' as crypto;

/// Learn mode's text handling: splitting the publisher's Hebrew into the
/// words a reader reads, the key a word is counted by, and folding a model's
/// annotations onto those words.
///
/// The safety property of the whole feature lives here. The client splits
/// the text and the model only annotates positions in the client's array
/// (`{i, lemma, gloss, hint}`), and [mergeWords] places annotations by index
/// and by index only. Whatever the model says, the words drawn are the
/// publisher's own, in the publisher's order: a model that hallucinates costs
/// a wrong gloss, never a wrong word of Talmud.

/// Points and accents (and the punctuation that lives among them), stripped
/// before a word is counted.
final _marks = RegExp('[֑-ׇ]');

/// Anything that is not a Hebrew letter, once the marks are gone.
final _notLetters = RegExp('[^א-ת]');
const _finals = {'ך': 'כ', 'ם': 'מ', 'ן': 'נ', 'ף': 'פ', 'ץ': 'צ'};
final _finalForms = RegExp('[ךםןףץ]');

/// The maqaf: a hyphen that joins two words into one printed run.
const maqaf = '־';

/// The counting key for a token: bare letters, finals folded.
///
/// Two printings of one word count as one word however they are pointed:
/// a reader who has met it five times has met it five times either way.
/// Empty for a token that is only punctuation — which is also how a caller
/// tells "not a word" from "a word nothing is known about". Presentation
/// forms (ﬠ, שּׁ…), which some older files spell letters with, are
/// decomposed first so they count as the letters they are.
String wordForm(String token) => token
    .replaceAllMapped(RegExp('[יִ-ﭏ]'), (m) => _decompose(m[0]!))
    .replaceAll(_marks, '')
    .replaceAll(_notLetters, '')
    .replaceAllMapped(_finalForms, (m) => _finals[m[0]!]!);

/// The base letter of a Hebrew presentation form. Dart has no Unicode
/// normaliser in core, and only this block matters here.
String _decompose(String c) {
  const table = {
    0xFB1D: 'י', 0xFB1F: 'ײ', 0xFB20: 'ע', 0xFB21: 'א', 0xFB22: 'ד', 0xFB23: 'ה', 0xFB24: 'כ', 0xFB25: 'ל', //
    0xFB26: 'ם', 0xFB27: 'ר', 0xFB28: 'ת', 0xFB2A: 'ש', 0xFB2B: 'ש', 0xFB2C: 'ש', 0xFB2D: 'ש', 0xFB2E: 'א',
    0xFB2F: 'א', 0xFB30: 'א', 0xFB31: 'ב', 0xFB32: 'ג', 0xFB33: 'ד', 0xFB34: 'ה', 0xFB35: 'ו', 0xFB36: 'ז',
    0xFB38: 'ט', 0xFB39: 'י', 0xFB3A: 'ך', 0xFB3B: 'כ', 0xFB3C: 'ל', 0xFB3E: 'מ', 0xFB40: 'נ', 0xFB41: 'ס',
    0xFB43: 'ף', 0xFB44: 'פ', 0xFB46: 'צ', 0xFB47: 'ק', 0xFB48: 'ר', 0xFB49: 'ש', 0xFB4A: 'ת', 0xFB4B: 'ו',
    0xFB4C: 'ב', 0xFB4D: 'כ', 0xFB4E: 'פ', 0xFB4F: 'אל',
  };
  return table[c.codeUnitAt(0)] ?? '';
}

/// A lemma reduced the same way, so the model's spelling of one compares.
String lemmaKey(String lemma) => wordForm(lemma);

/// Splits a phrase into the units a reader reads.
///
/// Whitespace, then the maqaf: the hyphen joining two words is printed as
/// one run but is two words, and glossing it as one would hide the
/// commonest words in the language inside the rarer ones they attach to.
/// The maqaf stays on the token to its left, so the line still prints as
/// the publisher set it.
List<String> tokenize(String hebrew) {
  final tokens = <String>[];
  for (final run in hebrew.split(RegExp(r'\s+'))) {
    if (run.isEmpty) continue;
    var start = 0;
    for (var i = 0; i < run.length; i++) {
      if (run[i] != maqaf) continue;
      tokens.add(run.substring(start, i + 1));
      start = i + 1;
    }
    if (start < run.length) tokens.add(run.substring(start));
  }
  return tokens;
}

/// One token of a phrase, as it is drawn and as it is counted.
class LearnWord {
  const LearnWord({required this.text, required this.form, this.lemma = '', this.gloss = '', this.hint = ''});

  /// The publisher's token, exactly as printed — pointing, punctuation and all.
  final String text;

  /// [wordForm] of [text]: what an exact repeat means.
  final String form;

  /// The dictionary form, per the model, reduced the same way; empty if none.
  final String lemma;

  /// A short English gloss for this token in this context.
  final String gloss;

  /// A nudge that points at the meaning without giving it.
  final String hint;

  bool get isWord => form.isNotEmpty;

  /// The key spaced repetition schedules by, and [bandOf] looks up: the
  /// lemma when the model gave one (every form of a root shares a
  /// schedule), else the form.
  String get key => lemma.isNotEmpty ? 'l:$lemma' : 'f:$form';

  Map<String, Object> toJson() => {'l': lemma, 'g': gloss, if (hint.isNotEmpty) 'h': hint};
}

/// One annotation as the server sends it.
class Annotation {
  const Annotation(this.i, {this.lemma = '', this.gloss = '', this.hint = ''});
  final int i;
  final String lemma, gloss, hint;

  /// Null for anything that is not an annotation at all.
  static Annotation? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final i = raw['i'];
    if (i is! int) return null;
    String s(Object? v) => v is String ? v.trim() : '';
    return Annotation(i, lemma: s(raw['lemma']), gloss: s(raw['gloss']), hint: s(raw['hint']));
  }
}

/// Folds annotations onto the tokens the client sent.
///
/// By index, and only by index. An entry pointing outside the array is
/// dropped, the first answer for an index wins, a token nobody annotated
/// keeps an empty gloss — and the result has exactly the tokens' length and
/// the tokens' text, whatever came back.
List<LearnWord> mergeWords(List<String> tokens, Iterable<Annotation?> annotations) {
  final byIndex = <int, Annotation>{};
  for (final a in annotations) {
    if (a == null || a.i < 0 || a.i >= tokens.length) continue;
    byIndex.putIfAbsent(a.i, () => a);
  }
  return [
    for (var i = 0; i < tokens.length; i++)
      LearnWord(
        text: tokens[i],
        form: wordForm(tokens[i]),
        lemma: lemmaKey(byIndex[i]?.lemma ?? ''),
        gloss: byIndex[i]?.gloss ?? '',
        hint: byIndex[i]?.hint ?? '',
      ),
  ];
}

/// Restores words saved with [LearnWord.toJson] onto the same tokens.
List<LearnWord> restoreWords(List<String> tokens, Object? saved) {
  final list = saved is List ? saved : const [];
  return [
    for (var i = 0; i < tokens.length; i++)
      if (i < list.length && list[i] is Map)
        LearnWord(
          text: tokens[i],
          form: wordForm(tokens[i]),
          lemma: '${(list[i] as Map)['l'] ?? ''}',
          gloss: '${(list[i] as Map)['g'] ?? ''}',
          hint: '${(list[i] as Map)['h'] ?? ''}',
        )
      else
        LearnWord(text: tokens[i], form: wordForm(tokens[i])),
  ];
}

/// A stable digest of what decides an analysis: so a stored one is used
/// only while the text it was made for is still the text.
String learnDigest(Iterable<(String, List<String>, String)> segments) {
  final canonical = jsonEncode([for (final (id, tokens, english) in segments) [id, tokens, english]]);
  return crypto.sha256.convert(utf8.encode(canonical)).toString().substring(0, 32);
}

/// A number in [0, 1) that is fixed for a given word.
///
/// Which eligible words lose their gloss first must not change between two
/// draws of the same page: a gloss that flickered on and off as the reader
/// scrolled past would be worse than either state. So it is a hash of the
/// word (FNV-1a, as the web app used), not a coin toss.
double spread(String key) {
  var hash = 0x811c9dc5;
  for (final unit in key.codeUnits) {
    hash ^= unit;
    // × 0x01000193 as (× 0x193) + (<< 24), each part small enough to stay
    // exact where integers are doubles (the JS web build).
    hash = (hash * 0x193 + ((hash << 24) & 0xFFFFFFFF)) & 0xFFFFFFFF;
  }
  return hash / 0x100000000;
}
