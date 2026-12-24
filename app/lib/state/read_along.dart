/// Read-along: the reader reads aloud and the word being read lights up.
///
/// Apple devices only for now (Core ML, on the CPU or the Neural Engine); the tracker is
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

import '../core/readalong/ane_chain.dart';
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
  String? get units => _model?.units;
  double hop = 0.3;
  double runMs = 0;

  /// The tracked position: index into the words given to [start].
  int word = 0;
  ReadStatus status = ReadStatus.wait;

  /// The reader reached the end of the words given.
  bool done = false;

  CoreMlAcousticModel? _model;

  @visibleForTesting
  CoreMlAcousticModel? get acousticModel => _model;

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

  // ── The Neural Engine ──

  /// Used unless turned off on this device (it is then loaded at every start).
  bool aneWanted = true;

  /// It is being loaded or tested.
  bool aneBusy = false;
  Future<void>? _raising;

  /// Tries the Neural Engine, afresh: every stage again, whatever became of
  /// it before. The CPU carries on until it is ready.
  Future<void> tryAne() async {
    if (aneBusy) return;
    await AneStanding(wanted: true).save();
    aneWanted = true;
    if (!await prepare()) return;
    await raiseAne();
  }

  /// Back to the CPU, and the Neural Engine is not loaded again until asked.
  Future<void> dropAne() async {
    aneWanted = false;
    final s = await AneStanding.read();
    s.wanted = false;
    await s.save();
    await _letAneGo();
    _log('Neural Engine: off');
    notifyListeners();
  }

  Future<void> _letAneGo() async {
    final chain = _model?.ane;
    _model?.ane = null;
    await chain?.unload();
  }

  /// Loads the model on the Neural Engine and, if it gives the right answers
  /// there, moves over to it, in the middle of a reading too. One at a time.
  Future<void> raiseAne() => _raising ??= _raiseAne().whenComplete(() => _raising = null);

  Future<void> _raiseAne() async {
    final m = _model, clip = _clip, ref = _ref;
    if (m == null || clip == null || ref == null) return;
    aneBusy = true;
    notifyListeners();
    void say(String s) {
      _log(s);
      notifyListeners();
    }

    // the first time can take minutes untouched: the screen must not lock
    unawaited(ReadAlongCoreML.keepAwake(true));
    AneChain? chain;
    try {
      await _letAneGo();
      final standing = await AneStanding.read();
      if (!standing.worthIt(DateTime.now())) {
        say('Neural Engine: not tried, it did not work here before'
            '${standing.stages.isEmpty ? '' : ' (${standing.stages.entries.map((e) => '${e.key}: ${e.value}').join(', ')})'}');
        return;
      }
      var tenth = 0;
      final dir = await ensureAneFiles(progress: (d, t) {
        if (t > 0 && 10 * d ~/ t > tenth) {
          tenth = 10 * d ~/ t;
          say('Neural Engine model: ${tenth * 10}% downloaded');
        }
      });
      chain = await AneLoader.load(dir, standing, say);
      if (chain == null || !aneWanted) return;
      final (check, stageMs) = await _check(CoreMlAcousticModel(m.id)..ane = chain, 0, clip, ref);
      final where = [for (final (i, e) in chain.on.entries.indexed) '${e.key} ${e.value} ${i < stageMs.length ? stageMs[i].toStringAsFixed(1) : '?'} ms'];
      say('stages: ${where.join(', ')}');
      if (!check.sane) {
        say('Neural Engine: wrong answers, staying on the CPU');
        standing.stages.updateAll((_, v) => v == 'ane' ? 'wrong answers' : v);
        await standing.save();
        return;
      }
      // it must keep up with a step of the tracker's
      if (check.runMs * 1.3 > hop * 1000) {
        say('Neural Engine: too slow, staying on the CPU');
        return;
      }
      if (!identical(_model, m) || !aneWanted) return;
      m.ane = chain;
      runMs = check.runMs;
      chain = null;
      say('using the Neural Engine: ${check.runMs.round()} ms a run');
    } catch (e) {
      say('Neural Engine failed: $e');
    } finally {
      await chain?.unload();
      aneBusy = false;
      if (_mic == null) unawaited(ReadAlongCoreML.keepAwake(false));
      notifyListeners();
    }
  }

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

  /// Downloads (once), compiles (once) and loads the model on the CPU, checks
  /// it against the reference and times it. One at a time: a second call
  /// waits for the first. The Neural Engine, unless turned off, follows behind.
  Future<bool> prepare() {
    _startWatch();
    if (_model != null) return Future.value(true);
    return _preparing ??= _prepare().whenComplete(() => _preparing = null);
  }

  // the self-check's clip and what the model should say to it
  Float32List? _clip;
  Map<String, dynamic>? _ref;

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
      final device = await ReadAlongCoreML.device();
      if (device.isNotEmpty) _log(device);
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
      _log('model $readAlongModel${compileMs > 0 ? ', compiled in ${compileMs.round()} ms' : ''}');
      final ref = jsonDecode(files.checkJson) as Map<String, dynamic>;
      final pcm = Int16List.sublistView(Uint8List.fromList(files.checkPcm));
      final clip = Float32List.fromList([for (final s in pcm) s / 32768]);

      _stage('checking the model on the CPU');
      final (id, loadMs) = await ReadAlongCoreML.load(compiled, 'cpu');
      final m = CoreMlAcousticModel(id);
      final (cpu, _) = await _check(m, loadMs, clip, ref);
      if (!cpu.sane) {
        await ReadAlongCoreML.unload(id);
        throw StateError('The model gives wrong results on this device ($cpu).');
      }
      m.onAneError = (e) {
        _log('Neural Engine: a run failed, back to the CPU: $e');
        notifyListeners();
      };
      _clip = clip;
      _ref = ref;
      _model = m;
      runMs = cpu.runMs;
      // as fast as the device allows: at least 0.3 s, the step the tracker was tuned at
      hop = math.max(0.3, (runMs * 1.3 / 100).ceil() / 10);
      _log('using the CPU: ${runMs.round()} ms a run, a step every ${hop.toStringAsFixed(1)} s');
      aneWanted = (await AneStanding.read()).wanted;
      if (aneWanted) unawaited(raiseAne());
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

  Future<(EngineCheck, List<double>)> _check(CoreMlAcousticModel m, double loadMs, Float32List clip, Map<String, dynamic> ref) async {
    final units = m.units;
    Object? failed;
    if (units == 'ane') m.onAneError = (e) => failed = e;
    final em = await m.run(clip, 0); // the first run: warm-up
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
    if (failed != null) throw StateError('a run failed: $failed');
    times.sort();
    final r = EngineCheck(units, loadMs, times[1], n == 0 ? 0 : (100 * all / n).round(), nb == 0 ? 100 : (100 * nbOk / nb).round(),
        n == 0 ? 99 : diff / (n * em.classes));
    checks.add(r);
    _log('$r');
    return (r, m.stageMs);
  }

  /// Starts listening, the reader being at [from] of [words].
  Future<void> start(List<List<Slot>> words, {int from = 0, List<String>? texts}) async {
    final gen = ++_generation;
    if (!await prepare() || gen != _generation) return;
    await _stopListening();
    final params = TrackerParams.app(hop: hop);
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
    if (_mic != null && !aneBusy) unawaited(ReadAlongCoreML.keepAwake(false));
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

  /// A plain-text report of the engine, to copy and send.
  String report() => [
        'OpenScroll read-along, $defaultTargetPlatform',
        ...log,
        if (stage != null) 'now: $stage, ${(_since.elapsedMilliseconds / 1000).toStringAsFixed(0)} s in',
        if (_sw.elapsedMilliseconds > 0)
          'listening: ${(_samplesIn / sampleRate).toStringAsFixed(1)} s of audio in ${(_sw.elapsedMilliseconds / 1000).toStringAsFixed(1)} s, '
              'level ${_levelDb.round()} dB, step ${hop.toStringAsFixed(1)} s, last run ${(_model?.lastMs ?? 0).round()} ms, '
              'word ${word + 1}/${_tracker?.n ?? 0} ${status.name}',
        ?_healthLine,
      ].join('\n');

  @override
  void dispose() {
    _watch?.cancel();
    stop();
    final m = _model;
    if (m != null) {
      m.ane?.unload();
      ReadAlongCoreML.unload(m.id);
    }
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
