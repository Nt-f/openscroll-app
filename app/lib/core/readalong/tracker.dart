/// The read-along tracker: which word of a known text the reader is on.
///
/// A port of Mishniac's `tracker/stream.py` (Tracker.step) over the slot
/// decoder of `tracker/slots.py`. `test/readalong_test.dart` replays the
/// owner's readings through both and requires the same events. Keep the
/// parameters in step with TrackerParams there.
///
/// In short: every [TrackerParams.hop] seconds the model scores the last 3 s
/// of audio, and a Viterbi decode — anchored at the lit word, forward only,
/// free end, with a filler state for anything that is not the text — says how
/// far the reader has got. A word lights only once enough of its sounds were
/// really heard; repeats and asides are absorbed as filler.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'words.dart';

const sampleRate = 16000;
const frameSeconds = 0.02;
const frameSamples = 320;

class TrackerParams {
  const TrackerParams({
    this.hop = 0.3,
    this.look = 6,
    this.maxWin = 8.0,
    this.pre = 0.3,
    this.star = 3.0,
    this.blankPenalty = 0.0,
    this.inferWin = 3.0,
    this.keepLeft = 1.0,
    this.tokFloor = -8.0,
    this.minCov = 0.5,
    this.minCovMid = 0.3,
    this.minTokens = 2,
    this.settle = 0.06,
    this.stable = 1,
    this.offHold = 1.2,
    this.speechDb = -42.0,
  });

  /// Seconds between decodes. 0.3 suits the k8n model best (84% against 74%
  /// at 0.2); a slow device raises it.
  final double hop;
  final int look;
  final double maxWin, pre, star, blankPenalty, inferWin, keepLeft, tokFloor, minCov, minCovMid;
  final int minTokens;
  final double settle;
  final int stable;
  final double offHold, speechDb;

  /// The settings, as Mishniac's tracker names them (stream.py Params).
  Map<String, Object> toJson() => {
        'hop': hop, 'look': look, 'max_win': maxWin, 'pre': pre, 'star': star, 'blank_penalty': blankPenalty, //
        'infer_win': inferWin, 'keep_left': keepLeft, 'tok_floor': tokFloor, 'min_cov': minCov,
        'min_cov_mid': minCovMid, 'min_tokens': minTokens, 'settle': settle, 'stable': stable,
        'off_hold': offHold, 'speech_db': speechDb,
      };

  TrackerParams withHop(double h) => TrackerParams(
        hop: h, look: look, maxWin: maxWin, pre: pre, star: star, blankPenalty: blankPenalty, inferWin: inferWin, //
        keepLeft: keepLeft, tokFloor: tokFloor, minCov: minCov, minCovMid: minCovMid, minTokens: minTokens,
        settle: settle, stable: stable, offHold: offHold, speechDb: speechDb,
      );
}

/// Frame log-probs from the acoustic model: [frames] rows of [classes].
class Emissions {
  Emissions(this.data, this.frames, this.classes);
  final Float32List data;
  final int frames, classes;
}

/// The acoustic model: log-probs, one row per 20 ms, for [audio], which
/// starts at absolute sample [start] of the session (16 kHz mono).
abstract class AcousticModel {
  int get blank;
  Future<Emissions> run(Float32List audio, int start);
}

enum ReadStatus {
  /// The lit word has not been heard yet.
  wait,

  /// Following the reader.
  on,

  /// The reader is saying something that is not the next words.
  off,

  /// Quiet.
  pause,
}

class TrackerEvent {
  TrackerEvent(this.word, this.status, this.t, this.done);
  final int word;
  final ReadStatus status;
  final double t;
  final bool done;

  @override
  String toString() => '[$t, $word, ${status.name}, $done]';
}

class Visit {
  Visit(this.word, this.start, this.end);
  final int word;
  int start, end;
  final List<double> spans = [];
  double cov = 0;
}

/// Viterbi over the slot graph of [seqs], free end. [em]: [T] rows of [c].
/// Mirrors slots.viterbi_slots bit for bit (float32 sums, first maximum wins).
List<Visit> viterbiSlots(Float32List em, int T, int c, List<List<Slot>> seqs, int blank, TrackerParams p) {
  // -- graph: tok -1 filler, -2 in-word blank; preds in order
  final toks = <List<int>?>[]; // null for filler/blank
  final kind = <int>[]; // 0 slot, -1 filler, -2 blank
  final owner = <int>[];
  final preds = <List<int>>[];
  int add(int k, List<int>? tk, int ow, List<int> pr) {
    kind.add(k);
    toks.add(tk);
    owner.add(ow);
    preds.add(pr);
    return kind.length - 1;
  }

  bool sameSlot(int s, List<int> tk) {
    final o = toks[s]!;
    return o.length == 1 && tk.length == 1 && o[0] == tk[0];
  }

  var entry = <int>[add(-1, null, -1, [])];
  for (var wi = 0; wi < seqs.length; wi++) {
    final s = seqs[wi];
    var prev = -1;
    for (var k = 0; k < s.length; k++) {
      final slot = s[k];
      int st;
      int? b;
      if (k == 0) {
        st = add(0, slot.tokens, wi, List.of(entry));
      } else {
        b = add(-2, null, wi, [prev]);
        final same = slot.tokens.length == 1 && sameSlot(prev, slot.tokens);
        st = add(0, slot.tokens, wi, [b, if (!same) ...entry]);
      }
      entry = slot.optional ? [st, ...entry, ?b] : [st];
      prev = st;
    }
    final f = add(-1, null, -1, List.of(entry));
    entry = [f, ...entry.where((e) => kind[e] == 0)];
  }
  final S = kind.length;

  // -- emissions per state
  final e = Float32List(T * S);
  for (var t = 0; t < T; t++) {
    final o = t * c;
    final eb = em[o + blank];
    for (var s = 0; s < S; s++) {
      double v;
      switch (kind[s]) {
        case -1:
          v = math.max(eb, -p.star);
        case -2:
          v = eb - p.blankPenalty;
        default:
          final tk = toks[s]!;
          var m = em[o + tk[0]];
          for (var j = 1; j < tk.length; j++) {
            final x = em[o + tk[j]];
            if (x > m) m = x;
          }
          v = math.max(m, p.tokFloor);
      }
      e[t * S + s] = v;
    }
  }

  // -- forward
  const neg = -1e30;
  var delta = Float32List(S)..fillRange(0, S, neg);
  var nd = Float32List(S);
  delta[0] = 0;
  for (var s = 1; s < S; s++) {
    if (kind[s] == 0 && preds[s].contains(0)) delta[s] = 0;
  }
  for (var s = 0; s < S; s++) {
    delta[s] = delta[s] + e[s];
  }
  final bp = Int32List(T * S);
  for (var t = 1; t < T; t++) {
    for (var s = 0; s < S; s++) {
      var best = delta[s];
      var arg = s;
      for (final q in preds[s]) {
        if (delta[q] > best) {
          best = delta[q];
          arg = q;
        }
      }
      bp[t * S + s] = arg;
      nd[s] = best + e[t * S + s];
    }
    final tmp = delta;
    delta = nd;
    nd = tmp;
  }
  var s = 0;
  for (var j = 1; j < S; j++) {
    if (delta[j] > delta[s]) s = j;
  }
  final path = Int32List(T);
  for (var t = T - 1; t >= 0; t--) {
    path[t] = s;
    if (t > 0) s = bp[t * S + s];
  }

  // -- collapse into visits
  final visits = <Visit>[];
  Visit? cur;
  var t = 0;
  while (t < T) {
    final s0 = path[t];
    var t1 = t;
    while (t1 + 1 < T && path[t1 + 1] == s0) {
      t1++;
    }
    final w = owner[s0];
    if (w >= 0) {
      if (cur == null || cur.word != w) {
        cur = Visit(w, t, t1 + 1);
        visits.add(cur);
      }
      if (kind[s0] == 0) {
        final tk = toks[s0]!;
        var sum = 0.0;
        for (var u = t; u <= t1; u++) {
          var m = em[u * c + tk[0]];
          for (var j = 1; j < tk.length; j++) {
            final x = em[u * c + tk[j]];
            if (x > m) m = x;
          }
          sum += math.exp(m);
        }
        cur.spans.add(sum / (t1 + 1 - t));
        if (cur.spans.length == 1) cur.start = t;
      }
      cur.end = t1 + 1;
    } else {
      cur = null;
    }
    t = t1 + 1;
  }
  final out = <Visit>[];
  for (final v in visits) {
    if (v.spans.isEmpty) continue;
    v.cov = v.spans.where((x) => x >= 0.1).length / v.spans.length;
    out.add(v);
  }
  return out;
}

/// Follows one reader through [words]. Feed it 16 kHz audio; it calls the
/// model itself, every hop, and reports display changes.
class Tracker {
  Tracker(this.model, List<List<Slot>> words, {this.p = const TrackerParams()}) : seqs = List.of(words) {
    reset(0);
  }

  final AcousticModel model;
  TrackerParams p;
  final List<List<Slot>> seqs;
  int get n => seqs.length;

  /// More text to follow (the reader went on into the next section).
  void append(List<List<Slot>> more) => seqs.addAll(more);

  // audio: only the last few seconds are kept; absolute sample = _audioStart + i
  Float32List _audio = Float32List(sampleRate * 16);
  int _audioLen = 0, _audioStart = 0;
  int _samples = 0;

  // per-frame energies (mean square of each 20 ms), absolute frame = _enStart + i
  final List<double> _energy = [];
  int _enStart = 0;
  double _partialSum = 0;
  int _partialN = 0;

  /// Test seam: frame energies given rather than measured (the fixtures keep
  /// no audio).
  List<double>? externalEnergy;

  // emission cache: absolute frame = _emStart + k, rows of [_c]
  Float32List _em = Float32List(0);
  int _emLen = 0, _emStart = 0, _c = 28;

  double _nextHop = 0;
  bool _busy = false;

  int c = 0;
  bool cHeard = false;
  double anchor = 0;
  int? _cand;
  int _candN = 0;
  ReadStatus status = ReadStatus.wait;
  double lastText = 0;
  bool done = false;

  /// The last model run's duration, for the engine chip.
  Duration lastRun = Duration.zero;

  double get now => _samples / sampleRate;

  /// Resync: the reader is (about to start) reading [word].
  void reset(int word, {double? at}) {
    c = n == 0 ? 0 : word.clamp(0, n - 1);
    cHeard = false;
    anchor = at ?? now;
    _cand = null;
    _candN = 0;
    status = ReadStatus.wait;
    lastText = anchor;
    done = false;
    if (_samples == 0) _nextHop = p.hop;
  }

  void _appendAudio(Float32List x) {
    final keep = ((p.inferWin + 2) * sampleRate).ceil();
    if (_audioLen + x.length > _audio.length) {
      final drop = math.max(0, _audioLen - keep);
      final nb = Float32List(math.max(_audio.length, (_audioLen - drop + x.length) * 2));
      nb.setRange(0, _audioLen - drop, _audio, drop);
      _audio = nb;
      _audioLen -= drop;
      _audioStart += drop;
    }
    _audio.setRange(_audioLen, _audioLen + x.length, x);
    _audioLen += x.length;
    if (externalEnergy == null) {
      for (final v in x) {
        _partialSum += v * v;
        if (++_partialN == frameSamples) {
          _energy.add(_partialSum / frameSamples);
          _partialSum = 0;
          _partialN = 0;
        }
      }
      final minFrame = ((now - p.maxWin - p.inferWin - 4) / frameSeconds).floor();
      if (minFrame > _enStart + 2000) {
        _energy.removeRange(0, minFrame - _enStart);
        _enStart = minFrame;
      }
    }
    _samples += x.length;
  }

  /// Append audio and run every decode that is due. Returns the display
  /// changes. While a decode is in progress (the model is slow), audio is
  /// only stored: the running loop takes it up.
  Future<List<TrackerEvent>> feed(Float32List x) async {
    _appendAudio(x);
    final ev = <TrackerEvent>[];
    if (_busy) return ev;
    _busy = true;
    try {
      while (now >= _nextHop) {
        _nextHop = math.max(_nextHop + p.hop, now - p.hop);
        final e = await _step();
        if (e != null) ev.add(e);
      }
    } finally {
      _busy = false;
    }
    return ev;
  }

  Future<void> _updateEmissions(double now) async {
    final a = math.max(0, ((now - p.inferWin) / frameSeconds).truncate() * frameSamples);
    final end = (now * sampleRate).round();
    final from = math.max(a, _audioStart);
    final x = Float32List.sublistView(_audio, from - _audioStart, end - _audioStart);
    final sw = Stopwatch()..start();
    final out = await model.run(x, from);
    lastRun = sw.elapsed;
    _c = out.classes;
    final fa = from ~/ frameSamples;
    final keep = a == 0 ? 0 : (p.keepLeft / frameSeconds).truncate();
    final need = fa + out.frames;
    // drop frames no decode can reach any more
    final minFrame = math.max(0, ((now - p.maxWin - p.inferWin - 4) / frameSeconds).floor());
    if (minFrame > _emStart) {
      final d = math.min(minFrame - _emStart, _emLen);
      _em.setRange(0, (_emLen - d) * _c, _em, d * _c);
      _emLen -= d;
      _emStart += d;
    }
    if ((need - _emStart) * _c > _em.length) {
      final ne = Float32List(math.max(_em.length * 2, (need - _emStart + 500) * _c));
      ne.setRange(0, _emLen * _c, _em);
      _em = ne;
    }
    // frames never written stay 0.0, as in the Python
    if (need - _emStart > _emLen) {
      _em.fillRange(_emLen * _c, (need - _emStart) * _c, 0);
    }
    for (var k = math.max(keep, _emStart - fa); k < out.frames; k++) {
      _em.setRange((fa + k - _emStart) * _c, (fa + k - _emStart + 1) * _c, out.data, k * _c);
    }
    _emLen = need - _emStart;
  }

  Future<TrackerEvent?> _step() async {
    final now = this.now;
    final before = (c, status);
    final w0 = [0.0, anchor - p.pre, now - p.maxWin].reduce(math.max);
    if (now - w0 < 0.4 || n == 0) return null;
    final includeC = !cHeard || anchor - 0.05 >= w0;
    final first = includeC ? c : c + 1;
    if (first >= n) {
      _setStatus(now, false);
      return _event(before, now);
    }
    final last = math.min(n, first + p.look);
    await _updateEmissions(now);
    final f0 = (w0 / frameSeconds).truncate();
    final from = math.max(0, f0 - _emStart);
    final T = _emLen - from;
    if (T <= 0) return null;
    final em = Float32List.sublistView(_em, from * _c, _emLen * _c);
    final visits = viterbiSlots(em, T, _c, seqs.sublist(first, last), model.blank, p);
    final cov = <int, double>{}, onset = <int, double>{}, end = <int, double>{};
    final ntok = <int, int>{};
    for (final v in visits) {
      final j = first + v.word;
      cov[j] = math.max(cov[j] ?? 0, v.cov);
      onset.putIfAbsent(j, () => w0 + v.start * frameSeconds);
      ntok[j] = (ntok[j] ?? 0) + v.spans.length;
      end[j] = w0 + v.end * frameSeconds;
    }
    int? prop;
    for (var j = c + 1; j < last; j++) {
      if (!cov.containsKey(j)) break;
      final good = cov[j]! >= p.minCov && ntok[j]! >= math.min(p.minTokens, requiredCount(seqs[j]));
      if (cov[j]! < p.minCovMid) break;
      if (good && onset[j]! <= now - p.settle) prop = j;
    }
    if (prop != null) {
      _candN = prop == _cand ? _candN + 1 : 1;
      _cand = prop;
      if (_candN >= p.stable) {
        c = prop;
        cHeard = true;
        anchor = onset[prop]!;
        _cand = null;
        _candN = 0;
      }
    } else {
      _cand = null;
      _candN = 0;
    }
    if (includeC && cov.containsKey(c) && cov[c]! >= p.minCov && !cHeard) {
      cHeard = true;
      anchor = onset[c]!;
    }
    for (final MapEntry(key: j, value: t) in end.entries) {
      if (cov[j]! >= p.minCovMid) lastText = math.max(lastText, t);
    }
    _setStatus(now, prop != null);
    if (c == n - 1 && cHeard && now - lastText > 0.8) done = true;
    return _event(before, now);
  }

  void _setStatus(double now, bool heardText) {
    if (heardText || now - lastText < p.offHold) {
      status = cHeard ? ReadStatus.on : ReadStatus.wait;
      return;
    }
    final k0 = (math.max(lastText, now - 1.0) / frameSeconds).truncate();
    final k1 = (now / frameSeconds).truncate();
    final en = externalEnergy;
    var sum = 0.0;
    var cnt = 0;
    for (var k = k0; k < k1; k++) {
      final v = en != null ? (k < en.length ? en[k] : null) : (k - _enStart >= 0 && k - _enStart < _energy.length ? _energy[k - _enStart] : null);
      if (v == null) continue;
      sum += v;
      cnt++;
    }
    final db = cnt == 0 ? -99.0 : 10 * math.log(sum / cnt + 1e-10) / math.ln10;
    status = db > p.speechDb ? ReadStatus.off : ReadStatus.pause;
  }

  TrackerEvent? _event((int, ReadStatus) before, double now) {
    if ((c, status) == before) return null;
    return TrackerEvent(c, status, (now * 100).round() / 100, done);
  }
}
