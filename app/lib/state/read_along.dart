/// Read-along: the reader reads aloud and the word being read lights up.
///
/// Apple devices only for now (Core ML on the Neural Engine); the tracker is
/// plain Dart, so another platform needs only an [AcousticModel]. Nothing
/// leaves the device: the microphone feeds the model and the tracker here.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:readalong_coreml/readalong_coreml.dart';

import '../core/readalong/coreml_model.dart';
import '../core/readalong/model_files.dart';
import '../core/readalong/tracker.dart';
import '../core/readalong/words.dart';

enum ReadAlongPhase { idle, downloading, preparing, listening, error }

/// How one compute choice did on the startup check.
class EngineCheck {
  EngineCheck(this.units, this.loadMs, this.runMs, this.frames, this.letters, this.meanDiff);
  final String units;
  final double loadMs, runMs;

  /// % of frames, and of the reference's letter frames, whose best token
  /// matches the reference (torch fp32 on the same clip).
  final int frames, letters;
  final double meanDiff;

  bool get sane => frames >= 85 && letters >= 60;

  @override
  String toString() =>
      '$units: load ${loadMs.round()} ms, run ${runMs.round()} ms, match $frames% frames / $letters% letters, |Δ| ${meanDiff.toStringAsFixed(3)}';
}

class ReadAlong extends ChangeNotifier {
  /// Whether this build can read along at all (the iOS and macOS apps).
  static bool get supported => !kIsWeb && (defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.macOS);

  ReadAlongPhase phase = ReadAlongPhase.idle;
  String? error;
  double downloadFraction = 0;

  /// What the startup found, for the engine chip and a copyable report.
  final List<String> log = [];
  final List<EngineCheck> checks = [];
  Map<String, Object?> plan = const {};
  String? units;
  double hop = 0.3;
  double runMs = 0;

  /// The tracked position: index into the words given to [start].
  int word = 0;
  ReadStatus status = ReadStatus.wait;

  /// The reader reached the end of the words given.
  bool done = false;

  CoreMlAcousticModel? _model;
  String? _compiled;
  Tracker? _tracker;
  StreamSubscription<Float32List>? _mic;
  final _sw = Stopwatch();

  // live numbers for the report
  int _samplesIn = 0;
  double _levelDb = -99;

  bool get active => phase == ReadAlongPhase.listening;

  /// Time since [prepare] began, for the log; and the step it is on.
  final _since = Stopwatch();
  String? stage;

  void _log(String s) {
    if (_since.isRunning) s = '${(_since.elapsedMilliseconds / 1000).toStringAsFixed(1)}s $s';
    log.add(s);
    debugPrint('read-along: $s');
  }

  void _set(ReadAlongPhase p) {
    phase = p;
    notifyListeners();
  }

  Future<bool>? _preparing;

  /// Bumped by [stop]: a start still waiting on [prepare] then does not open
  /// the microphone.
  int _generation = 0;

  /// Why the Neural Engine is not being tried on this device (never asked
  /// for, or it timed out before), or null.
  String? aneSkipped;

  /// Asks for the Neural Engine: the next start tries it.
  Future<void> retryAne() async {
    await stop();
    await setAneFailed(null);
    aneSkipped = null;
    final m = _model;
    _model = null;
    units = null;
    if (m != null) await ReadAlongCoreML.unload(m.id);
    _log('Neural Engine: will be tried at the next start');
    notifyListeners();
  }

  /// Downloads (once), compiles (once) and loads the model, checks it on the
  /// Neural Engine against the CPU and the reference, and times it. One at a
  /// time: a second call waits for the first.
  // ── Watchdog: whether the app was held (the phone locked, the app in the
  // background, the device starved) ──

  Timer? _watch;
  DateTime? _lastTick;
  int _ticks = 0;
  Map<String, Object?> _health = const {};

  void _startWatch() {
    _watch ??= Timer.periodic(const Duration(seconds: 1), (_) {
      final now = DateTime.now();
      final last = _lastTick;
      _lastTick = now;
      if (last != null) {
        final held = now.difference(last).inMilliseconds / 1000 - 1;
        if (held >= 5) _log('stall: nothing ran for ${held.round()} s (the phone locked, the app in the background, or the device busy)');
      }
      if (++_ticks % 10 == 0) ReadAlongCoreML.health().then((h) => _health = h);
    });
  }

  String? get _healthLine {
    final h = _health;
    if (h.isEmpty) return null;
    String secs(Object? v) => v is num ? '${v.toStringAsFixed(1)} s' : '?';
    const thermal = ['nominal', 'fair', 'serious', 'critical'];
    final t = h['thermal'];
    return 'device: main thread late at most ${secs(h['mainLateMax'])}, background ${secs(h['bgLateMax'])}, '
        'thermal ${t is int && t >= 0 && t < 4 ? thermal[t] : '?'}'
        '${h['memMB'] is num ? ', ${(h['memMB']! as num).round()} MB free' : ''}';
  }

  Future<bool> prepare() {
    _startWatch();
    if (_model != null) return Future.value(true);
    return _preparing ??= _prepare().whenComplete(() => _preparing = null);
  }

  /// How long the Neural Engine gets to load and answer before the CPU is
  /// used instead. The first load on a device compiles the model for it,
  /// which can take a while; it carries on in the background and is cached,
  /// so a later start finds it ready.
  static Duration aneTimeout = const Duration(seconds: 90);

  void _stage(String s) {
    stage = s;
    _log(s);
    notifyListeners();
  }

  Future<bool> _prepare() async {
    error = null;
    _since
      ..reset()
      ..start();
    try {
      _stage('checking the device');
      if (!supported || !await ReadAlongCoreML.available()) {
        throw StateError('Read-along needs iOS 17 or macOS 14.');
      }
      if (!await ReadAlongCoreML.micPermission()) {
        throw StateError('Microphone access is off. Turn it on for OpenScroll in Settings.');
      }
      _stage('model files');
      final present = await modelFilesPresent();
      _set(present ? ReadAlongPhase.preparing : ReadAlongPhase.downloading);
      final files = await ensureModelFiles(progress: (d, t) {
        downloadFraction = t > 0 ? d / t : 0;
        notifyListeners();
      });
      _set(ReadAlongPhase.preparing);
      _stage('compiling the model');
      final (compiled, compileMs) = await ReadAlongCoreML.compile(files.package);
      _compiled = compiled;
      _log('model $readAlongModel${compileMs > 0 ? ', compiled in ${compileMs.round()} ms' : ''}');
      final ref = jsonDecode(files.checkJson) as Map<String, dynamic>;
      final pcm = Int16List.sublistView(Uint8List.fromList(files.checkPcm));
      final clip = Float32List.fromList([for (final s in pcm) s / 32768]);

      // the CPU first, as the yardstick and the fallback; then the Neural
      // Engine, for as long as it is worth waiting
      EngineCheck? ane, cpu;
      int? aneId, cpuId;
      try {
        _stage('checking the model on the CPU');
        (cpuId, cpu) = await _check('cpu', compiled, clip, ref);
      } catch (e) {
        _log('CPU check failed: $e');
      }
      final gaveUp = await aneFailed();
      aneSkipped = gaveUp;
      if (gaveUp != null) {
        // never asked for, or it cost the wait for nothing: not until asked
        _log('Neural Engine not tried: $gaveUp');
      } else {
        _stage('checking the model on the Neural Engine');
        final aneCheck = _check('ane', compiled, clip, ref);
        // Held (for the whole process: the load cannot be called off) until
        // it answers, so the probe does not queue behind it.
        _aneBusySince = DateTime.now();
        aneCheck.then((_) {}, onError: (Object _) {}).whenComplete(() => _aneBusySince = null);
        try {
          (aneId, ane) = await aneCheck.timeout(aneTimeout);
        } on TimeoutException {
          final why = 'no answer in ${aneTimeout.inSeconds} s (${DateTime.now().toIso8601String().substring(0, 16)})';
          _log('Neural Engine: $why; using the CPU, and not trying it again until asked');
          aneSkipped = why;
          await setAneFailed(why);
          // if it does load after all, let it go (the device keeps its compile)
          unawaited(aneCheck.then((r) {
            _log('Neural Engine answered late: ${r.$2}');
            return ReadAlongCoreML.unload(r.$1);
          }, onError: (Object e) => _log('Neural Engine failed late: $e')));
        } catch (e) {
          _log('Neural Engine failed: $e');
        }
      }
      final useAne = ane != null && ane.sane && (cpu == null || ane.letters >= cpu.letters - 10);
      if (useAne) {
        await setAneWorked();
        if (cpuId != null) await ReadAlongCoreML.unload(cpuId);
        _model = CoreMlAcousticModel(aneId!, units: 'ane');
        units = 'ane';
        runMs = ane.runMs;
      } else {
        if (aneId != null) await ReadAlongCoreML.unload(aneId);
        if (cpu == null || !cpu.sane) throw StateError('The model gives wrong results on this device (${cpu ?? ane}).');
        _model = CoreMlAcousticModel(cpuId!, units: 'cpu');
        units = 'cpu';
        runMs = cpu.runMs;
      }
      // as fast as the device allows: at least 0.3 s, the step the tracker was tuned at
      hop = math.max(0.3, (runMs * 1.3 / 100).ceil() / 10);
      _log('using ${units == 'ane' ? 'Neural Engine' : 'CPU'}: ${runMs.round()} ms a run, a step every ${hop.toStringAsFixed(1)} s');
      // where each op runs, for the report: not waited for
      if (units == 'ane') {
        unawaited(ReadAlongCoreML.plan(compiled, 'ane').then((p) {
          plan = p;
          _log('compute plan (ane): ${p['byDevice'] ?? p['unavailable']}${p['offAne'] is List && (p['offAne'] as List).isNotEmpty ? ' off the ANE: ${(p['offAne'] as List).join(', ')}' : ''}');
        }, onError: (Object e) => _log('compute plan failed: $e')));
      }
      stage = null;
      _set(ReadAlongPhase.idle);
      return true;
    } catch (e) {
      stage = null;
      error = e is StateError ? e.message : '$e';
      _log('error: $error');
      _set(ReadAlongPhase.error);
      return false;
    }
  }

  Future<(int, EngineCheck)> _check(String units, String compiled, Float32List clip, Map<String, dynamic> ref) async {
    final (id, loadMs) = await ReadAlongCoreML.load(compiled, units);
    _log('$units: loaded in ${loadMs.round()} ms');
    final m = CoreMlAcousticModel(id, units: units);
    final em = await m.run(clip, 0); // first run: warm-up (and the device's own compile)
    _log('$units: first run ${m.lastMs.round()} ms');
    final want = (ref['argmax'] as List).cast<int>();
    final wantLogp = ref['logp'] as List;
    var all = 0, nb = 0, nbOk = 0;
    var diff = 0.0;
    final n = math.min(em.frames, want.length);
    for (var t = 0; t < n; t++) {
      var best = 0;
      for (var c = 1; c < em.classes; c++) {
        if (em.data[t * em.classes + c] > em.data[t * em.classes + best]) best = c;
      }
      if (best == want[t]) all++;
      if (want[t] != 0) {
        nb++;
        if (best == want[t]) nbOk++;
      }
      final row = wantLogp[t] as List;
      for (var c = 0; c < em.classes; c++) {
        diff += (em.data[t * em.classes + c] - (row[c] as num)).abs();
      }
    }
    final times = <double>[];
    for (var i = 0; i < 3; i++) {
      await m.run(clip, 0);
      times.add(m.lastMs);
    }
    times.sort();
    final r = EngineCheck(units, loadMs, times[1], n == 0 ? 0 : (100 * all / n).round(), nb == 0 ? 100 : (100 * nbOk / nb).round(),
        n == 0 ? 99 : diff / (n * em.classes));
    checks.add(r);
    _log('$r');
    return (id, r);
  }

  /// Starts listening, the reader being at [from] of [words].
  Future<void> start(List<List<Slot>> words, {int from = 0, List<String>? texts}) async {
    final gen = ++_generation;
    if (!await prepare() || gen != _generation) return;
    await _stopListening();
    final params = TrackerParams(hop: hop);
    final tr = Tracker(_model!, words, p: params);
    tr.reset(from);
    _rec = _Recording(params, from, [...?texts]);
    _tracker = tr;
    word = tr.c;
    status = tr.status;
    done = false;
    _samplesIn = 0;
    _sw
      ..reset()
      ..start();
    unawaited(ReadAlongCoreML.keepAwake(true));
    _mic = ReadAlongCoreML.microphone().listen(
      (chunk) async {
        if (_tracker != tr) return;
        _rec?.audio(chunk);
        _samplesIn += chunk.length;
        if (chunk.isNotEmpty) {
          var e = 0.0;
          for (final v in chunk) {
            e += v * v;
          }
          _levelDb = 10 * math.log(e / chunk.length + 1e-10) / math.ln10;
        }
        final events = await tr.feed(chunk);
        if (_tracker != tr || events.isEmpty) return;
        _rec?.events.addAll(events);
        final e = events.last;
        word = e.word;
        status = e.status;
        done = e.done;
        runMs = _model?.lastMs ?? runMs;
        notifyListeners();
      },
      onError: (Object e) {
        error = '$e';
        _log('microphone: $e');
        stop();
        _set(ReadAlongPhase.error);
      },
    );
    _set(ReadAlongPhase.listening);
  }

  /// More text after the words given (the reader is reading on).
  void append(List<List<Slot>> more, {List<String>? texts}) {
    _tracker?.append(more);
    _rec?.texts.addAll(texts ?? const []);
  }

  /// The reader is at [index] (a tap on a word).
  void resync(int index) {
    final tr = _tracker;
    if (tr == null) return;
    _rec?.taps.add((_rec!.seconds, index));
    tr.reset(index);
    word = tr.c;
    status = tr.status;
    done = false;
    notifyListeners();
  }

  /// Stops listening, and cancels a start still preparing (a download in
  /// progress carries on, for next time).
  Future<void> stop() async {
    _generation++;
    await _stopListening();
  }

  Future<void> _stopListening() async {
    _tracker = null;
    await _mic?.cancel();
    if (_mic != null && !probing) unawaited(ReadAlongCoreML.keepAwake(false));
    _mic = null;
    _sw.stop();
    if (phase == ReadAlongPhase.listening) _set(ReadAlongPhase.idle);
  }

  _Recording? _rec;

  /// Whether a session's audio is at hand to share (the last one, kept until
  /// the next start; in memory only, never written unless shared).
  bool get hasRecording => (_rec?.samples ?? 0) > 0;

  /// The last session as a zip: its audio (16 kHz mono WAV, as the model
  /// heard it) and what the tracker did with it (session.json: the words,
  /// every step's word and state, the taps, the settings, this report), to
  /// replay against the tracker off the device.
  Uint8List? recording() {
    final r = _rec;
    if (r == null || r.samples == 0) return null;
    final json = utf8.encode(const JsonEncoder.withIndent(' ').convert({
      'model': readAlongModel,
      'units': units,
      'runMs': runMs,
      'from': r.from,
      'params': r.params.toJson(),
      'words': r.texts,
      'events': [for (final e in r.events) [e.t, e.word, e.status.name, e.done]],
      'taps': [for (final (t, i) in r.taps) [t, i]],
      'seconds': r.seconds,
      'report': report(),
    }));
    final wav = r.wav();
    final z = Archive()
      ..add(ArchiveFile.bytes('session.wav', wav))
      ..add(ArchiveFile.bytes('session.json', json));
    return Uint8List.fromList(ZipEncoder().encode(z));
  }

  /// The Neural Engine probe is running.
  bool probing = false;

  /// How long the probe gives each cut of the model to load on the Neural
  /// Engine (they are small: a working one takes seconds).
  static Duration probeLoadTimeout = const Duration(seconds: 90);
  static Duration probePlanTimeout = const Duration(seconds: 60);

  /// Tries each of the probe pack's small cuts of the model on the Neural
  /// Engine (compile, compute plan, load, one run), each with a time limit,
  /// and logs what happened: which part of the model it cannot take.
  /// When the full model's Neural Engine load began, while it has not yet
  /// answered. iOS compiles for the Neural Engine one model at a time, so
  /// anything else asked of it meanwhile waits behind that load.
  static DateTime? _aneBusySince;

  /// For tests: a fresh process, with no load outstanding.
  @visibleForTesting
  static void forgetAneLoad() => _aneBusySince = null;

  Future<void> probeAne() async {
    if (probing) return;
    final busy = _aneBusySince;
    if (busy != null) {
      _log('probe: not run: the full model has been loading on the Neural Engine for '
          '${DateTime.now().difference(busy).inSeconds} s and has not answered. The Neural Engine '
          'takes one model at a time, so every part of the test would only wait behind it. '
          'Close OpenScroll completely (swipe it away), open it again, and run the test '
          'before starting read-along.');
      notifyListeners();
      return;
    }
    probing = true;
    notifyListeners();
    void say(String s) {
      _log('probe: $s');
      notifyListeners();
    }

    Future<T?> timed<T>(String what, Future<T> f, Duration limit) async {
      try {
        return await f.timeout(limit);
      } on TimeoutException {
        say('$what: no answer in ${limit.inSeconds} s');
      } catch (e) {
        say('$what: failed: $e');
      }
      return null;
    }

    // it takes minutes untouched: the screen must not lock under it
    unawaited(ReadAlongCoreML.keepAwake(true));
    try {
      say('downloading the probe pack');
      final dir = await ensureProbeFiles(progress: (d, t) {
        downloadFraction = t > 0 ? d / t : 0;
        notifyListeners();
      });
      final manifest = jsonDecode(await readProbeFile('$dir/manifest.json')) as Map<String, dynamic>;
      var stuck = false;
      // The cuts with no dimension over the Neural Engine's limit first, the
      // smallest first: if one of the others hangs it cannot hide what these
      // say.
      final variants = (manifest['variants'] as List).cast<Map<String, dynamic>>().toList()
        ..sort((a, b) {
          final big = ((a['bigOps'] as num? ?? 0) > 0 ? 1 : 0).compareTo((b['bigOps'] as num? ?? 0) > 0 ? 1 : 0);
          return big != 0 ? big : (a['mb'] as num? ?? 0).compareTo(b['mb'] as num? ?? 0);
        });
      var answered = false;
      for (final v in variants) {
        final name = v['name'] as String;
        final t0 = DateTime.now();
        say('$name (${v['shape']}, ${v['int8'] == true ? 'int8' : 'fp16'}, ${v['mb']} MB, ${v['bigOps']} ops over 16384)');
        final c = await timed('$name compile', ReadAlongCoreML.compile('$dir/$name.mlpackage'), const Duration(seconds: 120));
        if (c == null) continue;
        final plan = await timed('$name plan', ReadAlongCoreML.plan(c.$1, 'ane'), probePlanTimeout);
        if (plan == null && !answered) {
          // Not even the first question answered: the system's Neural Engine
          // compiler (outside the app, one model at a time) is still on an
          // earlier one. Every cut after would only wait behind it.
          say('stopped: the Neural Engine did not answer the first question. The service that prepares '
              'models for it runs outside OpenScroll and is most likely still stuck on an earlier model; '
              'closing the app does not clear it. Restart the phone, then run this test first, before '
              'anything else uses the Neural Engine.');
          break;
        }
        if (plan != null) {
          answered = true;
          final off = plan['offAne'] is List && (plan['offAne'] as List).isNotEmpty ? '; off the ANE: ${(plan['offAne'] as List).join(', ')}' : '';
          say('$name plan: ${plan['byDevice'] ?? plan['unavailable']}$off');
        }
        final loaded = await timed('$name ANE load', ReadAlongCoreML.load(c.$1, 'ane'), probeLoadTimeout);
        if (loaded != null) answered = true;
        if (loaded == null) {
          if (!stuck) say('(a load that never answers may hold up the ones after it: read those with care)');
          stuck = true;
          continue;
        }
        final run = await timed('$name ANE run', ReadAlongCoreML.runZeros(loaded.$1), const Duration(seconds: 30));
        await ReadAlongCoreML.unload(loaded.$1);
        say('$name: ANE load ${loaded.$2.round()} ms${run == null ? '' : ', run ${run.$1.round()} ms (${run.$2})'}, '
            '${DateTime.now().difference(t0).inSeconds} s in all');
      }
      say('done');
    } catch (e) {
      say('stopped: $e');
    } finally {
      probing = false;
      if (_mic == null) unawaited(ReadAlongCoreML.keepAwake(false));
      notifyListeners();
    }
  }

  /// A plain-text report of the engine, to copy and send.
  String report() => [
        'OpenScroll read-along, $defaultTargetPlatform',
        ...log,
        if (stage != null) 'now: $stage, ${(_since.elapsedMilliseconds / 1000).toStringAsFixed(0)} s in',
        if (_sw.elapsedMilliseconds > 0)
          'listening: ${(_samplesIn / sampleRate).toStringAsFixed(1)} s of audio in ${(_sw.elapsedMilliseconds / 1000).toStringAsFixed(1)} s, '
              'level ${_levelDb.round()} dB, step ${hop.toStringAsFixed(1)} s, last run ${(_model?.lastMs ?? 0).round()} ms, '
              'word ${word + 1}/${_tracker?.n ?? 0} ${status.name}',
        if (_compiled != null && plan.isNotEmpty) 'plan: ${jsonEncode(plan)}',
        ?_healthLine,
      ].join('\n');

  @override
  void dispose() {
    _watch?.cancel();
    stop();
    final m = _model;
    if (m != null) ReadAlongCoreML.unload(m.id);
    super.dispose();
  }
}

/// One session, as the model heard it: for [ReadAlong.recording].
class _Recording {
  _Recording(this.params, this.from, this.texts);
  final TrackerParams params;
  final int from;
  final List<String> texts;
  final events = <TrackerEvent>[];
  final taps = <(double, int)>[];

  /// 16-bit samples, up to [limit] (20 minutes; about 38 MB).
  static const limit = sampleRate * 60 * 20;
  final _pcm = BytesBuilder(copy: false);
  int samples = 0;

  double get seconds => samples / sampleRate;

  void audio(Float32List chunk) {
    final n = math.min(chunk.length, limit - samples);
    if (n <= 0) return;
    final out = Int16List(n);
    for (var i = 0; i < n; i++) {
      out[i] = (chunk[i].clamp(-1.0, 1.0) * 32767).round();
    }
    _pcm.add(out.buffer.asUint8List());
    samples += n;
  }

  Uint8List wav() {
    final data = _pcm.toBytes();
    final h = ByteData(44);
    void tag(int at, String s) {
      for (var i = 0; i < 4; i++) {
        h.setUint8(at + i, s.codeUnitAt(i));
      }
    }

    tag(0, 'RIFF');
    h.setUint32(4, 36 + data.length, Endian.little);
    tag(8, 'WAVE');
    tag(12, 'fmt ');
    h.setUint32(16, 16, Endian.little);
    h.setUint16(20, 1, Endian.little); // PCM
    h.setUint16(22, 1, Endian.little); // mono
    h.setUint32(24, sampleRate, Endian.little);
    h.setUint32(28, sampleRate * 2, Endian.little);
    h.setUint16(32, 2, Endian.little);
    h.setUint16(34, 16, Endian.little);
    tag(36, 'data');
    h.setUint32(40, data.length, Endian.little);
    return (BytesBuilder(copy: false)
          ..add(h.buffer.asUint8List())
          ..add(data))
        .toBytes();
  }
}
