/// Vocalized Hebrew → Ashkenazi romanization: what the read-along model hears.
///
/// A port of Mishniac's `text/romanize.py` (the "yeshivish" profile and its
/// siblings), kept rule for rule: the acoustic model was fine-tuned on exactly
/// these spellings. `test/readalong_test.dart` checks it against the Python
/// on real and random words (`test/fixtures/readalong/romanize.json`).
library;

const _shva = 'ְ', _hatafSegol = 'ֱ', _hatafPatah = 'ֲ', _hatafQamats = 'ֳ';
const _hiriq = 'ִ', _tsere = 'ֵ', _segol = 'ֶ', _patah = 'ַ', _qamats = 'ָ';
const _holam = 'ֹ', _holamHaserVav = 'ֺ', _qubuts = 'ֻ';
const _dagesh = 'ּ', _shinDot = 'ׁ', _sinDot = 'ׂ', _qamatsQatan = 'ׇ';

const _vowelMarks = {
  _hatafSegol: 'hataf_segol',
  _hatafPatah: 'hataf_patah',
  _hatafQamats: 'hataf_qamats',
  _hiriq: 'hiriq',
  _tsere: 'tsere',
  _segol: 'segol',
  _patah: 'patah',
  _qamats: 'qamats',
  _holam: 'holam',
  _holamHaserVav: 'holam',
  _qubuts: 'qubuts',
  _qamatsQatan: 'qamats_qatan',
};

const _begadkefat = 'בגדכפת';

/// Dialect profiles, as in the Python. Only the Ashkenazi ones are offered.
const Map<String, Map<String, String>> romanProfiles = {
  'yeshivish': {
    'qamats': 'o', 'holam': 'oy', 'tsere': 'ey', 'qubuts': 'u', 'shuruk': 'u', 'patah': 'a', 'segol': 'e', //
    'hiriq': 'i', 'shva': 'e', 'hataf_patah': 'a', 'hataf_segol': 'e', 'hataf_qamats': 'o',
  },
  'litvish': {
    'qamats': 'o', 'holam': 'ey', 'tsere': 'ey', 'qubuts': 'u', 'shuruk': 'u', 'patah': 'a', 'segol': 'e', //
    'hiriq': 'i', 'shva': 'e', 'hataf_patah': 'a', 'hataf_segol': 'e', 'hataf_qamats': 'o',
  },
  'chassidish': {
    'qamats': 'u', 'holam': 'oy', 'tsere': 'ay', 'qubuts': 'i', 'shuruk': 'i', 'patah': 'a', 'segol': 'e', //
    'hiriq': 'i', 'shva': 'e', 'hataf_patah': 'a', 'hataf_segol': 'e', 'hataf_qamats': 'o',
  },
};

bool _isLetter(int c) => c >= 0x05D0 && c <= 0x05EA;
bool _isMark(int c) => c >= 0x0591 && c <= 0x05C7;

/// A letter and the marks that follow it (Python's `_CLUSTER`).
List<(String, String)> _clusters(String word) {
  final out = <(String, String)>[];
  final cps = word.runes.toList();
  for (var i = 0; i < cps.length; i++) {
    if (!_isLetter(cps[i])) continue;
    final m = StringBuffer();
    var j = i + 1;
    while (j < cps.length && _isMark(cps[j])) {
      m.writeCharCode(cps[j]);
      j++;
    }
    out.add((String.fromCharCode(cps[i]), m.toString()));
    i = j - 1;
  }
  return out;
}

String? _vowel(String marks) {
  for (final ch in marks.split('')) {
    final v = _vowelMarks[ch];
    if (v != null) return v;
  }
  return marks.contains(_shva) ? 'shva' : null;
}

const _plain = {
  'ג': 'g', 'ד': 'd', 'ז': 'z', 'ח': 'kh', 'ט': 't', 'ל': 'l', 'מ': 'm', 'ם': 'm', //
  'נ': 'n', 'ן': 'n', 'ס': 's', 'צ': 'ts', 'ץ': 'ts', 'ק': 'k', 'ר': 'r',
};

/// Romanize one vocalized word (letters and niqqud; other characters are
/// ignored).
String romanize(String word, [String profile = 'yeshivish']) {
  final p = romanProfiles[profile]!;
  final cl = _clusters(word);
  final n = cl.length;
  final out = StringBuffer();
  final vowels = [for (final c in cl) _vowel(c.$2)];
  // A holam right before a dotted shin is often dropped (the dot doubles as it).
  for (var k = 0; k < n - 1; k++) {
    if (vowels[k] == null &&
        !'אהוי'.contains(cl[k].$1) &&
        cl[k + 1].$1 == 'ש' &&
        cl[k + 1].$2.contains(_shinDot) &&
        !cl[k].$2.contains(_dagesh) &&
        k > 0) {
      vowels[k] = 'holam';
    }
  }
  var i = 0;
  while (i < n) {
    final (l, m) = cl[i];
    final v = vowels[i];
    final last = i == n - 1;
    final dagesh = m.contains(_dagesh);
    final nxt = i + 1 < n ? cl[i + 1] : null;

    if (l == 'ו') {
      final prevHasVowel = i > 0 && vowels[i - 1] != null && vowels[i - 1] != 'shva';
      if (m.contains(_holam) && !prevHasVowel && i > 0) {
        out.write(p['holam']);
        i++;
        continue;
      }
      if (dagesh && v == null && (i == 0 || !prevHasVowel)) {
        out.write(p['shuruk']);
        i++;
        continue;
      }
    }

    String cons;
    if (l == 'א' || l == 'ע') {
      cons = '';
    } else if (l == 'ה') {
      cons = (last && v == null && !dagesh) ? '' : 'h';
    } else if (l == 'ו') {
      cons = 'v';
    } else if (l == 'י') {
      final pv = i > 0 ? vowels[i - 1] : null;
      if (v == null && (pv == 'hiriq' || pv == 'tsere' || pv == 'segol')) {
        cons = '';
      } else if (v == null &&
          pv == 'qamats' &&
          nxt != null &&
          nxt.$1 == 'ו' &&
          i + 1 == n - 1 &&
          _vowel(nxt.$2) == null &&
          !nxt.$2.contains(_dagesh)) {
        cons = '';
      } else {
        cons = 'y';
      }
    } else if (l == 'ש') {
      cons = m.contains(_sinDot) ? 's' : 'sh';
    } else if (l == 'ת') {
      cons = dagesh ? 't' : (p['tav_rafe'] ?? 's');
    } else if (l == 'ב') {
      cons = dagesh ? 'b' : 'v';
    } else if (l == 'כ') {
      cons = dagesh ? 'k' : 'kh';
    } else if (l == 'ך') {
      cons = 'kh';
    } else if (l == 'פ') {
      cons = dagesh ? 'p' : 'f';
    } else if (l == 'ף') {
      cons = 'f';
    } else {
      cons = l == 'ח' ? (p['het'] ?? 'kh') : _plain[l]!;
    }

    String vow;
    if (v == 'shva') {
      final na = i == 0 || (i > 0 && vowels[i - 1] == 'shva' && !last) || (dagesh && !_begadkefat.contains(l) && !last);
      vow = na && !last ? p['shva']! : '';
    } else if (v == null) {
      vow = '';
    } else if (v == 'qamats_qatan') {
      vow = p['qamats_qatan'] ?? p['qamats']!;
    } else {
      vow = p[v]!;
    }

    if ((last && v == 'patah' && (l == 'ח' || l == 'ע')) || (last && v == 'patah' && l == 'ה' && dagesh)) {
      out
        ..write(vow)
        ..write(cons);
    } else {
      out
        ..write(cons)
        ..write(vow);
    }
    i++;
  }
  return out.toString();
}
