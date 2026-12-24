// Read-along parity with the Python reference (Mishniac tracker/stream.py +
// tracker/slots.py, text/romanize.py). Fixtures: Mishniac's
// `python -m tracker.export_fixtures app/test/fixtures/readalong`. They hold
// the model's emissions and frame energies of the owner's readings of
// Berakhot 1:1-1:3 ("jumps": 1:1 gone back over and skipped in), never the
// audio.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:openscroll/core/readalong/coreml_model.dart';
import 'package:openscroll/core/readalong/romanize.dart';
import 'package:openscroll/core/readalong/segment_follow.dart';
import 'package:openscroll/core/readalong/tracker.dart';
import 'package:openscroll/core/readalong/words.dart';

const _dir = 'test/fixtures/readalong';

double _half(int h) {
  final s = (h >> 15) & 1, e = (h >> 10) & 0x1f, f = h & 0x3ff;
  double v;
  if (e == 0) {
    v = f / 1024 * 6.103515625e-05;
  } else if (e == 31) {
    v = f == 0 ? double.infinity : double.nan;
  } else {
    v = (1 + f / 1024) * (1 << e) / 32768.0;
  }
  return s == 1 ? -v : v;
}

Float32List _readF16(String path) {
  final b = File(path).readAsBytesSync();
  final u = Uint16List.sublistView(b);
  return Float32List.fromList([for (final h in u) _half(h)]);
}

/// The model as the fixture saw it: a window reads frames start/320 ...
class _Lookup implements AcousticModel {
  _Lookup(this.full, this.frames, this.classes);
  final Float32List full;
  final int frames, classes;
  @override
  int get blank => 0;
  @override
  Future<Emissions> run(Float32List audio, int start) async {
    final fa = start ~/ frameSamples;
    var f = (audio.length - 400) ~/ frameSamples + 1;
    if (fa + f > frames) f = frames - fa;
    return Emissions(Float32List.sublistView(full, fa * classes, (fa + f) * classes), f, classes);
  }
}

List<Slot> _slots(List<dynamic> j) => [for (final s in j) Slot((s[0] as List).cast<int>(), s[1] as bool)];

void main() {
  test('romanize matches the Python on real and random words', () {
    final cases = jsonDecode(File('$_dir/romanize.json').readAsStringSync()) as List;
    final bad = <String>[];
    for (final c in cases) {
      final got = romanize(c[0] as String);
      if (got != c[1]) bad.add('${c[0]}: $got != ${c[1]}');
    }
    expect(bad, isEmpty, reason: bad.take(10).join('\n'));
    expect(cases.length, greaterThan(3000));
  });

  for (final stem in ['berakhot_1_1', 'berakhot_1_2', 'berakhot_1_3', 'jumps']) {
    final fx = jsonDecode(File('$_dir/$stem.json').readAsStringSync()) as Map<String, dynamic>;
    for (final mode in ['vocalized', 'unvocalized']) {
      test('$stem $mode: words become the same slots', () {
        final want = [for (final w in (fx['modes'][mode]['slots'] as List)) _slots(w as List)];
        final words = fx['words'] as List;
        for (var i = 0; i < words.length; i++) {
          final w = words[i] as Map;
          final text = mode == 'vocalized' ? w['display'] as String : w['letters'] as String;
          final got = readWords(text);
          expect(got.length, 1, reason: 'word $i "$text" -> $got');
          expect(got.single.slots, want[i], reason: 'word $i "$text"');
        }
      });

      test('$stem $mode: the tracker emits the same events', () async {
        final full = _readF16('$_dir/$stem.em.f16');
        final frames = fx['frames'] as int, classes = fx['classes'] as int;
        final energy = Float32List.sublistView(File('$_dir/$stem.energy.f32').readAsBytesSync());
        final seqs = [for (final w in (fx['modes'][mode]['slots'] as List)) _slots(w as List)];
        final tr = Tracker(_Lookup(full, frames, classes), seqs, p: const TrackerParams.app())..externalEnergy = energy.toList();
        final got = <TrackerEvent>[];
        final samples = fx['samples'] as int;
        for (var i = 0; i < samples; i += 1600) {
          got.addAll(await tr.feed(Float32List(i + 1600 <= samples ? 1600 : samples - i)));
        }
        final want = fx['modes'][mode]['events'] as List;
        final a = [for (final e in got) '${e.word} ${e.status.name} ${e.done}'];
        final b = [for (final e in want) '${e[1]} ${e[2]} ${e[3]}'];
        expect(a, b);
        for (var i = 0; i < want.length; i++) {
          expect(got[i].t, closeTo((want[i][0] as num).toDouble(), 0.006), reason: 'event $i');
        }
      });
    }
  }

  test('a reader who goes back, and one who skips, is followed', () {
    // read to word 40, again from word 24 to 50, then on from word 74
    final fx = jsonDecode(File('$_dir/jumps.json').readAsStringSync()) as Map<String, dynamic>;
    for (final mode in ['vocalized', 'unvocalized']) {
      final at = [for (final e in fx['modes'][mode]['events'] as List) e[1] as int];
      final back = [for (var i = 1; i < at.length; i++) if (at[i] < at[i - 1]) at[i]];
      expect(back, hasLength(1), reason: 'back once, where the reader did ($mode)');
      expect(back.single, inInclusiveRange(24, 31));
      expect([for (var i = 1; i < at.length; i++) if (at[i] > at[i - 1] + 10) at[i]], [inInclusiveRange(74, 80)]);
      expect(at.last, 93);
    }
    expect((const TrackerParams.app().back, const TrackerParams.app().ahead), (20, 30));
  });

  test('the phrase shown catches at the start of the next', () {
    // phrases of 3, 3, 1, 2 and 6 words
    const of = ['a', 'a', 'a', 'b', 'b', 'b', 'c', 'd', 'd', 'e', 'e', 'e', 'e', 'e', 'e'];
    final f = SegmentFollow<String>();
    String? at(int w, {bool sure = false}) => f.at(w, (i) => of[i], sure: sure);
    expect([at(0), at(1), at(2)], ['a', 'a', 'a']);
    expect(at(3), 'a', reason: 'one word in may be a step too soon');
    expect(at(3), 'a', reason: 'and staying there says no more');
    expect(at(2), 'a', reason: 'which it was');
    expect([at(3), at(4), at(5)], ['a', 'b', 'b']);
    expect(at(6), 'b');
    expect(at(7), 'c', reason: 'a phrase of one word, once it is passed');
    expect(at(8), 'd');
    expect(at(1), 'a', reason: 'gone back');
    expect(at(9), 'e', reason: 'skipped');
    expect(at(3), 'b');
    expect(at(6, sure: true), 'c', reason: 'tapped');
  });

  test('readWords: offsets, ketiv, maqaf, English, divine name', () {
    const text = 'Rabbi said: הָיְתָה שָׂדֵהוּ (קנבוס) [קַרְבָּס] עַל־גַּבֵּיהֶם, ה\' אֱלֹקֵינוּ';
    final w = readWords(text);
    expect([for (final x in w) x.text], ['הָיְתָה', 'שָׂדֵהוּ', 'קַרְבָּס', 'עַל', 'גַּבֵּיהֶם', "ה'", 'אֱלֹקֵינוּ']);
    for (final x in w) {
      expect(text.substring(x.start, x.end), x.text);
    }
    expect(w[5].slots, romanSlots('hashem'));
    // unvocalized text (the Talmud) gets the skeleton
    final g = readWords('אמר רבי יוחנן');
    expect(g.every((x) => !x.vocalized), isTrue);
    expect(g[0].slots, skeletonSlots('אמר'));
  });

  test('modelWindow: 3 s, normalised, padded by whole frames', () {
    for (final n in [16000, 16100, 47999, 48000, 48300]) {
      final x = Float32List.fromList([for (var i = 0; i < n; i++) 0.2 + 0.8 * ((i * 7919) % 101) / 101]);
      final w = modelWindow(x);
      expect(w.input.length, modelSamples);
      // the padding's frames and the real ones fill at most the model's 149 frames
      expect(w.dropFrames + w.frames, lessThanOrEqualTo(framesFor(modelSamples)), reason: 'n=$n');
      final start = w.dropFrames * frameSamples;
      expect(w.input.sublist(0, start).every((v) => v == 0), isTrue);
      final real = w.input.sublist(start, start + (n < modelSamples ? n : modelSamples));
      final mean = real.reduce((a, b) => a + b) / real.length;
      final variance = real.map((v) => (v - mean) * (v - mean)).reduce((a, b) => a + b) / real.length;
      expect(mean, closeTo(0, 1e-3));
      expect(variance, closeTo(1, 1e-2));
    }
    expect(framesFor(modelSamples), 149);
  });
}
