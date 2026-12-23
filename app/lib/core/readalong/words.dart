/// Text → the words the read-along listens for.
///
/// Works on any Hebrew text: a word with niqqud is heard as its Ashkenazi
/// romanization ([romanize]); a word without (the Talmud, most commentaries)
/// as its consonant skeleton, each letter a set of sounds (ב b|v, ת t|s …)
/// with optional vowels between. A port of Mishniac's `tracker/slots.py`,
/// where both were scored on the owner's readings: 84% of reading time on the
/// right word with niqqud, 87% with it ignored.
library;

import 'romanize.dart';

/// The model's alphabet (torchaudio MMS_FA labels); blank is 0.
const mmsTokens = {
  '-': 0, 'a': 1, 'i': 2, 'e': 3, 'n': 4, 'o': 5, 'u': 6, 't': 7, 's': 8, 'r': 9, 'm': 10, 'k': 11, 'l': 12, //
  'd': 13, 'g': 14, 'h': 15, 'y': 16, 'b': 17, 'p': 18, 'w': 19, 'c': 20, 'v': 21, 'j': 22, 'z': 23, 'f': 24,
  "'": 25, 'q': 26, 'x': 27,
};

/// One sound position of a word: any of [tokens]; may be skipped if [optional].
class Slot {
  const Slot(this.tokens, [this.optional = false]);
  final List<int> tokens;
  final bool optional;

  @override
  bool operator ==(Object other) =>
      other is Slot && other.optional == optional && other.tokens.length == tokens.length && Iterable.generate(tokens.length).every((i) => other.tokens[i] == tokens[i]);

  @override
  int get hashCode => Object.hash(optional, Object.hashAll(tokens));

  @override
  String toString() => '${optional ? '?' : ''}$tokens';
}

List<int> _t(String s) => [for (final c in s.split('')) mmsTokens[c]!];

final _vowels = _t('aeiou');
const _vowelSlots = 2;
final Map<String, List<Slot>> _skeleton = {
  'א': [], 'ע': [], //
  'ב': [Slot(_t('bv'))], 'ג': [Slot(_t('g'))], 'ד': [Slot(_t('d'))], 'ה': [Slot(_t('h'), true)],
  'ו': [Slot(_t('vou'))], 'ז': [Slot(_t('z'))], 'ח': [Slot(_t('k')), Slot(_t('h'), true)], 'ט': [Slot(_t('t'))],
  'י': [Slot(_t('yie'))], 'כ': [Slot(_t('k')), Slot(_t('h'), true)], 'ך': [Slot(_t('k')), Slot(_t('h'), true)],
  'ל': [Slot(_t('l'))], 'מ': [Slot(_t('m'))], 'ם': [Slot(_t('m'))], 'נ': [Slot(_t('n'))], 'ן': [Slot(_t('n'))],
  'ס': [Slot(_t('s'))], 'פ': [Slot(_t('pf'))], 'ף': [Slot(_t('f'))], 'צ': [Slot(_t('t')), Slot(_t('s'))],
  'ץ': [Slot(_t('t')), Slot(_t('s'))], 'ק': [Slot(_t('k'))], 'ר': [Slot(_t('r'))],
  'ש': [Slot(_t('s')), Slot(_t('h'), true)], 'ת': [Slot(_t('ts'))],
};

/// Number of required slots (at least 1): the commit rule's "tokens heard" floor.
int requiredCount(List<Slot> slots) {
  final n = slots.where((s) => !s.optional).length;
  return n < 1 ? 1 : n;
}

List<Slot> romanSlots(String roman) {
  final out = [for (final c in roman.split('')) if (mmsTokens.containsKey(c)) Slot([mmsTokens[c]!])];
  return out.isEmpty ? [Slot([mmsTokens['a']!])] : out;
}

List<Slot> skeletonSlots(String letters) {
  final out = <Slot>[];
  var i = 0;
  for (final ch in letters.split('')) {
    if (ch == 'א' || ch == 'ע' || i > 0) {
      for (var k = 0; k < _vowelSlots; k++) {
        out.add(Slot(_vowels, true));
      }
    }
    out.addAll(_skeleton[ch] ?? const []);
    i++;
  }
  if (!out.any((s) => !s.optional)) {
    return [Slot(_vowels), ...out.skip(1)];
  }
  return out;
}

bool _isLetter(int c) => c >= 0x05D0 && c <= 0x05EA;
bool _isPoint(int c) => c >= 0x0591 && c <= 0x05C7 && c != 0x05BE && c != 0x05C0 && c != 0x05C3 && c != 0x05C6;
bool _isVowelMark(int c) => (c >= 0x05B0 && c <= 0x05BB) || c == 0x05C7;

/// Readings that differ from the letters (as Mishniac's SPECIAL_READINGS).
/// The geresh, however it is typed, is written `'` here.
const _special = {"ה'": 'hashem', 'יי': 'hashem'};

/// The Name with a prefix (לה', וה'): how the two are said together.
const _withPrefix = {'ל': 'la', 'ב': 'ba', 'ו': 'va', 'כ': 'ka', 'מ': 'mei', 'ש': 'she', 'ד': 'da'};

bool _isGeresh(int c) => c == 0x27 || c == 0x05F3 || c == 0x2019 || c == 0x2018;

String? _specialReading(String word) {
  final key = String.fromCharCodes([
    for (final u in word.codeUnits)
      if (_isLetter(u)) u else if (_isGeresh(u)) 0x27,
  ]);
  if (_special[key] case final said?) return said;
  // Its ה bare: pointed, it is a word (לָהּ) that a quotation ends on.
  if (key.length != 3 || !key.endsWith("ה'") || word.codeUnits[word.length - 2] != 0x05D4) return null;
  return switch (_withPrefix[key[0]]) { final said? => '${said}hashem', _ => null };
}

/// One word of the text, as the reader reads it.
class ReadWord {
  ReadWord(this.text, this.start, this.end, this.slots, {this.vocalized = true});

  /// The word as printed, and its character range in the source string.
  final String text;
  final int start, end;
  final List<Slot> slots;
  final bool vocalized;

  @override
  String toString() => '$text[$start,$end)';
}

/// The words of [text], in order. Parenthesised spans are dropped (a ketiv,
/// a verse citation: not read aloud); brackets are kept; a maqaf separates
/// words; tokens without Hebrew letters (English, numerals) are skipped.
List<ReadWord> readWords(String text) {
  final out = <ReadWord>[];
  final cps = text.codeUnits; // Hebrew is in the BMP: code units are characters
  var depth = 0;
  var i = 0;
  while (i < cps.length) {
    final c = cps[i];
    if (c == 0x28) {
      depth++;
      i++;
      continue;
    }
    if (c == 0x29) {
      if (depth > 0) depth--;
      i++;
      continue;
    }
    if (depth > 0 || !(_isLetter(c) || _isPoint(c))) {
      i++;
      continue;
    }
    // a run of letters, points and in-word geresh/gershayim
    final s = i;
    while (i < cps.length) {
      final d = cps[i];
      final inWordQuote = (_isGeresh(d) || d == 0x22 || d == 0x05F4) && i > s;
      if (_isLetter(d) || _isPoint(d) || inWordQuote) {
        i++;
      } else {
        break;
      }
    }
    var e = i;
    // a trailing quote belongs to the word only as a geresh (ה')
    while (e > s && (cps[e - 1] == 0x22 || cps[e - 1] == 0x05F4)) {
      e--;
    }
    // A single quotation mark closes what it follows, unless it is the ה's.
    while (e > s + 1 && _isGeresh(cps[e - 1]) && _isGeresh(cps[e - 2])) {
      e--;
    }
    if (e > s && (cps[e - 1] == 0x2018 || cps[e - 1] == 0x2019) && _specialReading(text.substring(s, e)) == null) e--;
    final word = text.substring(s, e);
    final letters = String.fromCharCodes(word.codeUnits.where(_isLetter));
    if (letters.isEmpty) continue;
    final special = _specialReading(word);
    if (special != null) {
      out.add(ReadWord(word, s, e, romanSlots(special)));
      continue;
    }
    final vocalized = word.codeUnits.any(_isVowelMark);
    out.add(ReadWord(word, s, e, vocalized ? romanSlots(romanize(word)) : skeletonSlots(letters), vocalized: vocalized));
  }
  return out;
}
