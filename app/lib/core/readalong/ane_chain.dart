/// The acoustic model on the Apple Neural Engine: four stages run in a chain
/// (Mishniac train/export_ane.py), each loaded on its own.
///
/// iOS compiles a model for the Neural Engine in a service outside the app,
/// one model at a time and with no way to call it off; a compile that never
/// ends holds up every later one until the phone restarts. So: one load at a
/// time, never another behind one that has not answered, and what became of
/// each stage is remembered, so that a stage that hung is not sent again, nor
/// any untried one after it. Asking for it by hand (ReadAlong.tryAne) starts
/// afresh.
library;

import 'dart:async';
import 'dart:convert';

import 'package:readalong_coreml/readalong_coreml.dart';

import 'model_files.dart';

/// What this device's Neural Engine is known to do with the chain.
class AneStanding {
  AneStanding({this.wanted = true, Map<String, String>? stages, this.stuckAt}) : stages = stages ?? {};

  /// Used unless turned off on this device.
  bool wanted;

  /// Per stage: "ane" (it loads there), [trying] or [tryingAgain] (a load
  /// began and no answer was recorded: the app closed meanwhile), or why it
  /// goes on the CPU.
  final Map<String, String> stages;

  /// When not even the one-layer model was taken: it is let be for a day.
  DateTime? stuckAt;

  /// Closing the app during a first load is ordinary, so it is held against
  /// the stage only the second time.
  static const trying = 'trying', tryingAgain = 'trying again';
  static const _closed = 'the app closed twice while it was loading', _noAnswer = 'no answer';

  static bool untried(String? s) => s == null || s == trying;

  bool get _anyHung => stages.values.any((v) => v == tryingAgain || v == _closed || v.startsWith(_noAnswer));

  /// Whether to send [stage] to the Neural Engine.
  bool sends(String stage) {
    final s = stages[stage];
    return s == 'ane' || (untried(s) && !_anyHung);
  }

  /// Whether a start has anything to gain from the Neural Engine.
  bool worthIt(DateTime now) {
    final at = stuckAt;
    if (at != null && now.difference(at).abs() < const Duration(days: 1)) return false;
    return stages.containsValue('ane') || (!_anyHung && (stages.length < aneStages || stages.values.any(untried)));
  }

  static Future<AneStanding> read() async {
    try {
      final j = jsonDecode(await readAneStanding() ?? '{}') as Map<String, dynamic>;
      if (j['pack'] != aneModel) return AneStanding(wanted: j['wanted'] != false);
      final at = j['stuckAt'];
      return AneStanding(
        wanted: j['wanted'] != false,
        stages: (j['stages'] as Map).cast<String, String>(),
        stuckAt: at is int ? DateTime.fromMillisecondsSinceEpoch(at) : null,
      );
    } catch (_) {
      return AneStanding();
    }
  }

  Future<void> save() => writeAneStanding(jsonEncode({
        'pack': aneModel,
        'wanted': wanted,
        'stages': stages,
        'stuckAt': ?stuckAt?.millisecondsSinceEpoch,
      }));
}

class AneChain {
  AneChain(this.ids, this.on, this.rowStarts);

  /// The loaded stages, in running order, and where each is: "ane" or "cpu".
  final List<int> ids;
  final Map<String, String> on;
  final List<int> rowStarts;

  Future<void> unload() async {
    for (final id in ids) {
      await ReadAlongCoreML.unload(id);
    }
  }
}

abstract final class AneLoader {
  /// How long a load may take. A first load compiles the stage for the
  /// device: seconds when it works, more on a warm phone.
  static Duration controlTimeout = const Duration(seconds: 60);
  static Duration stageTimeout = const Duration(minutes: 4);

  /// The load that has not answered, for the life of the process.
  static String? pending;

  /// Loads the pack in [dir]. Null, with the reason logged, when no stage can
  /// run on the Neural Engine now.
  static Future<AneChain?> load(String dir, AneStanding standing, void Function(String) log) async {
    if (pending != null) {
      log('Neural Engine: still busy with "$pending", nothing more is asked of it until OpenScroll is reopened');
      return null;
    }
    final manifest = jsonDecode(await readAneFile('$dir/manifest.json')) as Map<String, dynamic>;
    final stages = [for (final s in manifest['stages'] as List) (s as Map)['name'] as String];

    // a one-layer model first: tells a stuck service from a stage it cannot take
    final control = await _onAne(dir, 'control', controlTimeout, log);
    if (control == null) {
      log('Neural Engine: it does not take even a one-layer model, so the service that prepares models is stuck '
          'or busy. Restart the phone, then try again. Nothing is held against the read-along model');
      standing.stuckAt = DateTime.now();
      await standing.save();
      return null;
    }
    await ReadAlongCoreML.unload(control);
    standing.stuckAt = null;

    // a load the app was closed on twice: likely one that hung
    standing.stages.updateAll((_, v) => v == AneStanding.tryingAgain ? AneStanding._closed : v);

    // the transformer, most of the work and the likeliest to load, first; the
    // front end last, so that if it hangs the others are already in place
    final ids = <String, int>{};
    final on = <String, String>{};
    try {
      for (final name in stages.reversed) {
        final known = standing.stages[name];
        if (pending != null || !standing.sends(name)) {
          final why = !AneStanding.untried(known) ? known : (pending != null ? 'the Neural Engine is stuck on $pending' : 'another stage hung');
          log('$name: on the CPU ($why)');
        } else {
          if (known != 'ane') {
            standing.stages[name] = known == null ? AneStanding.trying : AneStanding.tryingAgain;
            await standing.save();
          }
          final id = await _onAne(dir, name, stageTimeout, log, onFail: (why) => standing.stages[name] = why);
          if (id != null) {
            ids[name] = id;
            // its load answered: recorded before anything else can cut it short
            standing.stages[name] = 'ane';
            await standing.save();
            final there = await _reallyThere(dir, name, log);
            on[name] = there ? 'ane' : 'cpu';
            if (!there) standing.stages[name] = 'Core ML runs it on the CPU';
          }
          await standing.save();
          if (id != null) continue;
        }
        final (compiled, _) = await ReadAlongCoreML.compile('$dir/$name.mlpackage');
        final (id, ms) = await ReadAlongCoreML.load(compiled, 'cpu');
        log('$name: loaded on the CPU in ${ms.round()} ms');
        ids[name] = id;
        on[name] = 'cpu';
      }
    } catch (_) {
      for (final id in ids.values) {
        await ReadAlongCoreML.unload(id);
      }
      rethrow;
    }
    final chain = AneChain(
      [for (final s in stages) ids[s]!],
      {for (final s in stages) s: on[s]!},
      (manifest['rowStarts'] as List).cast<int>(),
    );
    if (!on.containsValue('ane')) {
      log('Neural Engine: it took none of the stages');
      await chain.unload();
      return null;
    }
    return chain;
  }

  /// Core ML may quietly run on the CPU what it was asked to run on the
  /// Neural Engine: where it says the stage's operations go. True if it
  /// cannot tell.
  static Future<bool> _reallyThere(String dir, String name, void Function(String) log) async {
    try {
      final (compiled, _) = await ReadAlongCoreML.compile('$dir/$name.mlpackage');
      final p = await _within(ReadAlongCoreML.plan(compiled, 'ane'), controlTimeout, () {});
      final by = p?['byDevice'];
      if (by is! Map) {
        log('$name: where it runs is unknown (${p?['unavailable'] ?? 'no answer'})');
        return true;
      }
      final off = p!['offAne'];
      log('$name: operations on the Neural Engine ${by['ane'] ?? 0}, CPU ${by['cpu'] ?? 0}'
          '${off is List && off.isNotEmpty ? ' (${off.join(', ')})' : ''}');
      return (by['ane'] as num? ?? 0) > 0;
    } catch (e) {
      log('$name: where it runs is unknown ($e)');
      return true;
    }
  }

  static Future<int?> _onAne(String dir, String name, Duration limit, void Function(String) log, {void Function(String)? onFail}) async {
    final sw = Stopwatch()..start();
    try {
      final (compiled, _) = await ReadAlongCoreML.compile('$dir/$name.mlpackage');
      log('$name: loading on the Neural Engine');
      final load = ReadAlongCoreML.load(compiled, 'ane');
      pending = name;
      var given = false;
      unawaited(load.then((r) {
        pending = null;
        if (given) {
          log('$name: answered late, after ${sw.elapsed.inSeconds} s');
          ReadAlongCoreML.unload(r.$1);
        }
      }, onError: (Object e) {
        pending = null;
        if (given) log('$name: failed late, after ${sw.elapsed.inSeconds} s: $e');
      }));
      final r = await _within(load, limit, () => log('$name: ${sw.elapsed.inSeconds} s, no answer yet'));
      if (r == null) {
        given = true;
        final why = '${AneStanding._noAnswer} in ${limit.inSeconds} s';
        log('$name: $why');
        onFail?.call(why);
        return null;
      }
      final (id, ms) = r;
      final (run, _) = await ReadAlongCoreML.runZeros(id);
      log('$name: loaded on the Neural Engine in ${ms.round()} ms, first run ${run.round()} ms');
      return id;
    } catch (e) {
      log('$name: the Neural Engine refused it: $e');
      onFail?.call('refused: $e');
      return null;
    }
  }

  /// [f], or null after [limit] of time the app was awake: counted in ticks,
  /// as a locked phone stops the app and its clock would run on.
  static Future<T?> _within<T extends Object>(Future<T> f, Duration limit, void Function() waiting) {
    const ticks = 240;
    final done = Completer<T?>();
    var n = 0;
    final timer = Timer.periodic(limit ~/ ticks, (_) {
      if (++n >= ticks) {
        if (!done.isCompleted) done.complete(null);
      } else if (n % 30 == 0) {
        waiting();
      }
    });
    f.then((v) {
      if (!done.isCompleted) done.complete(v);
    }, onError: (Object e, StackTrace s) {
      if (!done.isCompleted) done.completeError(e, s);
    });
    return done.future.whenComplete(timer.cancel);
  }
}
