import 'package:flutter/foundation.dart';

import '../core/extras.dart';
import '../core/previews.dart' show fetchSefariaPassage;
import '../core/storage.dart';
import 'library.dart';
import 'session.dart';

class DownloadJob {
  DownloadJob(this.id, this.title, this.skus, {this.refresh = false});
  final String id;

  /// Checking downloaded volumes for updates rather than fetching new ones.
  final bool refresh;
  final String title;
  final List<String> skus;
  DownloadProgress progress = DownloadProgress();

  /// The volumes' own files, once fetched; [result] follows it once the
  /// second phase (diagrams and references) is over as well.
  DownloadResult? main;
  DownloadResult? result;
  bool cancelled = false;
  bool get running => result == null;
}

/// The download queue. Jobs run one at a time — each already fetches its own
/// files in parallel lanes, and two at once would only halve both.
class Downloads extends ChangeNotifier {
  /// [library] says which volumes the account owns, for the pages a
  /// download's citations name in other volumes; without it, none are
  /// fetched.
  Downloads(this._session, {this.library}) {
    // Reading stores pages too, and eviction lets them go: whatever shows
    // what is on the device hears of it here.
    _store.changes.addListener(notifyListeners);
  }
  final Session _session;
  final LibraryState? library;

  @override
  void dispose() {
    _store.changes.removeListener(notifyListeners);
    super.dispose();
  }

  final List<DownloadJob> jobs = [];
  bool _working = false;
  int _revision = 0;

  /// Bumped whenever the set of downloaded volumes changes.
  int get revision => _revision;

  ContentStore get _store => _session.store;

  /// Whether a download the reader asked for is under way; background
  /// prefetching waits for it.
  bool get busy => jobs.any((j) => j.running && !j.cancelled);

  bool isDownloaded(String sku) => _store.isMarkedDownloaded(sku);

  DownloadJob? jobFor(String sku) {
    for (final job in jobs.reversed) {
      if (job.running && job.skus.contains(sku)) return job;
    }
    return null;
  }

  /// Downloads [skus], skipping what is already downloaded — unless
  /// [refresh], which checks downloaded volumes for anything new.
  void enqueue(String title, List<String> skus, {bool refresh = false}) {
    final wanted = skus.where((s) => (refresh || !isDownloaded(s)) && jobFor(s) == null).toList();
    if (wanted.isEmpty) return;
    jobs.add(DownloadJob('job-${DateTime.now().microsecondsSinceEpoch}', title, wanted, refresh: refresh));
    notifyListeners();
    _pump();
  }

  void cancel(DownloadJob job) {
    job.cancelled = true;
    notifyListeners();
  }

  void dismiss(DownloadJob job) {
    jobs.remove(job);
    notifyListeners();
  }

  /// A job waiting for its volumes' own files. The second phase of another
  /// gives way to it: what the reader asked for comes before extras.
  bool get _mainWaiting => jobs.any((j) => j.running && !j.cancelled && j.main == null);

  Future<void> _pump() async {
    if (_working) return;
    _working = true;
    try {
      while (true) {
        final next = jobs.where((j) => j.running && !j.cancelled && j.main == null).firstOrNull ??
            jobs.where((j) => j.running && !j.cancelled).firstOrNull;
        if (next == null) break;
        await _session.ready();
        var last = DateTime.now();
        void progress(DownloadProgress p) {
          next.progress = p;
          final now = DateTime.now();
          if (now.difference(last).inMilliseconds > 120) {
            last = now;
            notifyListeners();
          }
        }

        if (next.main == null) {
          next.main = await _store.download(
            _session.api,
            next.skus,
            onProgress: progress,
            stop: () => next.cancelled,
            refresh: next.refresh,
          );
          // An update applied is no longer pending (state/updates.dart); one
          // that fell short is found again by the next check.
          if (next.refresh) {
            for (final sku in next.main!.completed) {
              await _store.clearPendingUpdate(sku);
            }
          }
          // The volumes are what was asked for, and are marked already; the
          // book page can say so while their diagrams follow.
          _revision++;
          notifyListeners();
        }
        final main = next.main!;
        var finished = true;
        if (!main.stopped) {
          try {
            finished = await _extras(next, main, progress);
          } catch (e) {
            // Extras never fail a download: what is missing opens live.
            debugPrint('[download] extras: $e');
          }
        }
        // Set only now, so the job reads as running (and the prefetcher
        // stands aside) until the second phase is over too. One that gave
        // way to another job's files picks up again after them, planning
        // afresh: what arrived meanwhile drops out of the plan.
        if (finished || next.cancelled) next.result = main;
        notifyListeners();
      }
      for (final j in jobs.where((j) => j.running && j.cancelled)) {
        j.result = j.main ?? DownloadResult(completed: const [], incomplete: j.skus, failedFiles: const [], stopped: true);
      }
    } finally {
      _working = false;
      notifyListeners();
    }
  }

  /// The second phase: each volume's diagrams, and what its citations need
  /// for their previews to open offline (core/extras.dart). It stands aside
  /// for the reader, as the prefetch does; not for the queue, which is this.
  ///
  /// Answers false when it gave way to a job still waiting for its files.
  Future<bool> _extras(DownloadJob job, DownloadResult result, void Function(DownloadProgress) report) async {
    var gaveWay = false;
    bool stop() {
      if (job.cancelled) return true;
      if (_mainWaiting) gaveWay = true;
      return gaveWay;
    }

    final access = library?.access ?? const <String, bool>{};
    final runner = ExtrasRunner(
      store: _store,
      api: _session.api,
      access: access,
      // Without the library, nothing is known of what is owned: no pages
      // of other volumes.
      otherVolumes: library != null,
      fetchSefaria: _session.settings.fetchSefaria ? fetchSefariaPassage : null,
      proceed: () async {
        while (_session.busy && !stop()) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
        return !stop();
      },
      isRefusal: LibraryState.isRefusal,
      // A known owner stays one: one refused page is not a refused volume.
      noteRefused: (sku) {
        if (access[sku] == null) library?.noteAccess(sku, false);
      },
      lanes: _session.api.canBatch ? 2 : 3,
    );
    final p = job.progress
      ..phase = 'extras'
      ..extrasDone = 0
      ..extrasTotal = 0;
    report(p);
    final skus = [...result.completed, ...result.incomplete];
    final plans = <String, ExtrasPlan>{};
    for (final sku in skus) {
      if (stop()) return false;
      final files = _store.volumeFiles(sku);
      if (files == null) continue;
      plans[sku] = await runner.plan(sku, files.where(_store.isStored));
    }
    // One count across the job's volumes, so the bar fills once.
    p.extrasTotal = plans.values.fold(0, (n, plan) => n + plan.own.where((f) => !_store.isStored(f)).length + plan.cited.length + plan.sefaria.length);
    report(p);
    final counted = ExtrasProgress();
    for (final MapEntry(key: sku, value: plan) in plans.entries) {
      if (stop()) return false;
      await runner.run(sku, plan, progress: counted, onProgress: (c) {
        report(p..extrasDone = c.done);
      });
      // Looked for, so an update need not look again (state/updates.dart
      // offers the pass to volumes downloaded before it existed). What did
      // not arrive is fetched when tapped, as ever.
      if (result.completed.contains(sku) && !stop()) await _store.markExtrasDone(sku);
    }
    return !stop();
  }

  Future<void> delete(String sku) async {
    await _store.delete(sku);
    _revision++;
    notifyListeners();
  }

  Future<void> clearAll() async {
    await _store.clearAll();
    _revision++;
    notifyListeners();
  }
}

