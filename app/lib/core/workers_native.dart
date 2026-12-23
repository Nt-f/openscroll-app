import 'dart:async';
import 'dart:collection';
import 'dart:io' show Platform;
import 'dart:isolate';

/// A few isolates kept running for the work a file costs: decrypting it as
/// it arrives, unpacking it, packing and encrypting it for the store. A
/// whole-library download is that work tens of thousands of times over, and
/// done on the interface's own thread it was what made the app stutter (and
/// what held the download itself back, one file being worked on at a time).
///
/// Kept, unlike `compute`'s, which start and end an isolate for every call:
/// that costs more than most files do.
abstract final class Workers {
  /// Work on fewer bytes than this is done where it is asked for: sending it
  /// away and back would take longer.
  static const inlineBelow = 8 << 10;

  /// One core is the interface's, and a phone gains nothing past a few.
  static final int count = (Platform.numberOfProcessors - 1).clamp(1, 4);

  static final _idle = <_Worker>[];
  static final _waiting = Queue<_Job>();
  static int _started = 0;

  /// Runs [task] (a top-level or static function) on [message], which, like
  /// the answer, is copied across. [weight] is about how many bytes it works
  /// through. [urgent] goes ahead of what is waiting: a page being opened,
  /// ahead of a download.
  static Future<R> run<M, R>(R Function(M) task, M message, {required int weight, bool urgent = false}) async {
    if (weight < inlineBelow) return task(message);
    final job = _Job(() => task(message));
    urgent ? _waiting.addFirst(job) : _waiting.addLast(job);
    _pump();
    return await job.done.future as R;
  }

  static void _pump() {
    while (_waiting.isNotEmpty) {
      if (_idle.isNotEmpty) {
        _idle.removeLast().take(_waiting.removeFirst());
      } else if (_started < count) {
        _started++;
        // In the root zone: a worker outlives whatever first asked for it.
        Zone.root.run(() => _Worker.start().then((w) {
              _idle.add(w);
              _pump();
            }, onError: (Object e, StackTrace s) {
              // No isolate to be had: whoever is waiting is told, rather
              // than left waiting.
              _started--;
              if (_started > 0) return;
              while (_waiting.isNotEmpty) {
                _waiting.removeFirst().done.completeError(e, s);
              }
            }));
        return;
      } else {
        return;
      }
    }
  }

  static void _free(_Worker w) {
    _idle.add(w);
    _pump();
  }
}

class _Job {
  _Job(this.work);
  final Object? Function() work;
  final done = Completer<Object?>();
}

class _Worker {
  _Worker._(this._to);
  final SendPort _to;
  _Job? _job;

  static Future<_Worker> start() async {
    final from = RawReceivePort();
    final ready = Completer<_Worker>();
    late _Worker worker;
    from.handler = (Object? message) {
      if (message is SendPort) {
        ready.complete(worker = _Worker._(message));
        return;
      }
      final (ok, value, trace) = message as (bool, Object?, String?);
      final job = worker._job!;
      worker._job = null;
      Workers._free(worker);
      ok ? job.done.complete(value) : job.done.completeError(value!, StackTrace.fromString(trace!));
    };
    try {
      await Isolate.spawn(_serve, from.sendPort, debugName: 'openscroll-worker');
    } catch (_) {
      from.close();
      rethrow;
    }
    return ready.future;
  }

  void take(_Job job) {
    _job = job;
    try {
      _to.send(job.work);
    } catch (e, s) {
      // Something in it cannot be sent.
      _job = null;
      Workers._free(this);
      job.done.completeError(e, s);
    }
  }

  static void _serve(SendPort to) {
    final port = RawReceivePort();
    port.handler = (Object? message) {
      (bool, Object?, String?) answer;
      try {
        answer = (true, (message as Object? Function())(), null);
      } catch (e, s) {
        answer = (false, e, '$s');
      }
      try {
        to.send(answer);
      } catch (e, s) {
        to.send((false, StateError('$e'), '$s'));
      }
    };
    to.send(port.sendPort);
  }
}
