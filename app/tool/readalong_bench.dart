// Scores the read-along tracker on scenarios made from real readings: read
// straight, gone back, skipped ahead, with asides and with speech that is not
// the text. Made by Mishniac's out/bench/back_test/make.py (never committed:
// they come from recordings).
//
//   dart run tool/readalong_bench.dart <dir> [setting=value ...] [mode=vocalized|unvocalized]
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:openscroll/core/readalong/tracker.dart';
import 'package:openscroll/core/readalong/words.dart';

class _Heard implements AcousticModel {
  _Heard(this.runs, this.data);
  final List<int> runs;
  final Float32List data;
  late final List<int> _starts = () {
    var o = 0;
    return [for (final r in runs) (o += r * 28) - r * 28];
  }();
  @override
  int get blank => 0;
  @override
  Future<Emissions> run(Float32List audio, int start) async {
    // which step of the recording this is, by where its audio ends
    final h = math.min((start + audio.length) ~/ 4800, runs.length) - 1;
    return Emissions(Float32List.sublistView(data, _starts[h], _starts[h] + runs[h] * 28), runs[h], 28);
  }
}

Future<void> main(List<String> args) async {
  final dir = args.first;
  final set = {for (final a in args.skip(1)) a.split('=')[0]: a.split('=')[1]};
  final unvocalized = set['mode'] == 'unvocalized';
  final base = const TrackerParams.app();
  num v(String k) => num.parse(set[k] ?? '${base.toJson()[k]}');
  final p = TrackerParams(
    hop: 0.3, look: v('look').toInt(), minCov: v('min_cov').toDouble(), minCovMid: v('min_cov_mid').toDouble(), weakPass: v('weak_pass').toInt(), //
    tailN: v('tail_n').toInt(), tailErr: v('tail_err').toDouble(), tailHold: v('tail_hold').toDouble(), back: v('loc_back').toInt(), ahead: v('loc_ahead').toInt(),
    locWin: v('loc_win').toDouble(), locMin: v('loc_min').toInt(), locMax: v('loc_max').toInt(), locErr: v('loc_err').toDouble(), locErrLong: v('loc_err_long').toDouble(),
    locMargin: v('loc_margin').toDouble(), locStable: v('loc_stable').toInt(), backMin: v('loc_back_min').toInt(), backStable: v('loc_back_stable').toInt(),
  );
  final scenes = jsonDecode(File('$dir/sc.json').readAsStringSync()) as List;
  final bytes = File('$dir/em.bin').readAsBytesSync().buffer;
  final sums = <String, List<double>>{};
  void add(String k, double x) => (sums[k] ??= []).add(x);
  var off = 0, steps = 0;
  final clock = Stopwatch();
  for (final q in scenes.cast<Map<String, dynamic>>()) {
    final head = Int32List.view(bytes, off, 2);
    final hops = head[0], nf = head[1];
    final runs = Int32List.view(bytes, off + 8, hops);
    off += 8 + 4 * hops;
    final energy = Float32List.view(bytes, off, nf);
    off += 4 * nf;
    final total = runs.fold(0, (a, b) => a + b) * 28;
    final model = _Heard(runs, Float32List.view(bytes, off, total));
    off += 4 * total;
    final words = q['words'] != null
        ? [for (final w in q['words'] as List) [for (final t in w as List) Slot([t as int])]]
        : [for (final w in (unvocalized ? q['letters'] : q['texts']) as List) readWords(w as String).single.slots];
    final tr = Tracker(model, words, p: p)..externalEnergy = energy;
    final track = <(double, int)>[];
    clock.start();
    for (var h = 0; h < hops; h++) {
      // a hair past each step, so that rounding never puts a decode off
      await tr.feed(Float32List(h == 0 ? 4808 : 4800));
      track.add((tr.now, tr.c));
      steps++;
    }
    clock.stop();
    int at(double t) {
      var w = 0;
      for (final (u, c) in track) {
        if (u > t + 1e-6) break;
        w = c;
      }
      return w;
    }

    final kind = q['kind'] as String;
    if (q['truth'] case final List truth) {
      var ok = 0, ahead = 0, all = 0;
      final from = (q['jump'] as num?)?.toDouble() ?? 0;
      for (var t = from; t < (q['end'] as num); t += 0.05) {
        var k = -1;
        for (var i = 0; i < truth.length && (truth[i][0] as num) <= t; i++) {
          k = i;
        }
        if (k < 0) continue;
        final want = truth[k][1] as int, s = at(t);
        final late = k > 0 && s == truth[k - 1][1] && t < (truth[k][0] as num) + 0.5;
        if (s == want || late) ok++;
        if (s > want) ahead++;
        all++;
      }
      add('$kind right%', 100 * ok / all);
      if (q['jump'] == null) add('$kind ahead%', 100 * ahead / all);
      if (q['jump'] != null) {
        // found: within a word of the reader for a second
        double? found;
        var run = 0;
        for (final (u, c) in track) {
          if (u <= from + 0.3) continue;
          var k = 0;
          for (var i = 0; i < truth.length && (truth[i][0] as num) <= u; i++) {
            k = i;
          }
          run = ((truth[k][1] as int) - c).abs() <= 1 ? run + 1 : 0;
          if (run == 4) {
            found = u - 0.9 - from;
            break;
          }
        }
        add('$kind found8s%', found != null && found <= 8 ? 100 : 0);
        if (found != null) add('$kind secs', found);
      }
      continue;
    }
    final marks = q['marks'] as List;
    if (kind.startsWith('crawl')) {
      final last = marks.lastWhere((m) => m[1] != null);
      add('$kind words moved', (tr.c - (last[1] as int)).abs().toDouble());
      continue;
    }
    var ok = 0, ahead = 0, all = 0;
    for (final m in marks.skip((q['new'] as int?) ?? 0)) {
      if (m[1] == null) continue;
      final s = at((m[0] as num).toDouble());
      if ((s - (m[1] as int)).abs() <= 3) ok++;
      if (s > (m[1] as int) + 3) ahead++;
      all++;
    }
    add('$kind right%', 100 * ok / math.max(1, all));
    add('$kind ahead%', 100 * ahead / math.max(1, all));
  }
  final by = <String, List<String>>{};
  for (final MapEntry(key: k, value: v) in sums.entries) {
    final i = k.indexOf(' ');
    (by[k.substring(0, i)] ??= []).add('${k.substring(i + 1)} ${(v.fold(0.0, (a, b) => a + b) / v.length).toStringAsFixed(1)}');
  }
  stdout.writeln('${args.skip(1).join(' ')}  (${(clock.elapsedMicroseconds / steps / 1000).toStringAsFixed(1)} ms a step)');
  for (final e in by.entries) {
    stdout.writeln('  ${e.key.padRight(14)} ${e.value.join('  ')}  n=${sums['${e.key} ${e.value.first.substring(0, e.value.first.lastIndexOf(' '))}']!.length}');
  }
}
