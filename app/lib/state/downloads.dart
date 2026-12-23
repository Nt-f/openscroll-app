import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' hide Category;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/catalog.dart';
import '../core/extras.dart';
import '../core/previews.dart' show fetchSefariaPassage;
import '../core/storage.dart';
import 'library.dart';
import 'session.dart';

/// One book (or volume) of the queue. Tells of its own [progress]: what
/// draws a bar listens to the job, and only that is drawn again as it fills.
class DownloadJob extends ChangeNotifier {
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

  /// Being worked on now, rather than waiting its turn.
  bool active = false;

  /// Tries that got nowhere although there was a connection.
  int _stalled = 0;

  DateTime _told = DateTime(0);
  void _report(DownloadProgress p) {
    progress = p;
    final now = DateTime.now();
    if (now.difference(_told).inMilliseconds < 200) return;
    _told = now;
    notifyListeners();
  }
}

/// "Download all" finding out which volumes the account can open.
class DownloadCheck {
  DownloadCheck(this.title, this.total);
  final String title;
  final int total;
  int asked = 0;
}

/// The download queue. A few books at a time, sharing one set of requests
/// (core/storage.dart), so that the last slow file of one does not leave the
/// connection idle; their diagrams and references once every book is here.
///
/// The queue outlives the app being closed ([restore]) and waits out a lost
/// connection: a whole library takes hours, and a phone is seldom left alone
/// that long.
class Downloads extends ChangeNotifier {
  /// [library] says which volumes the account owns, for the pages a
  /// download's citations name in other volumes; without it, none are
  /// fetched. [prefs], when given, is where the queue is kept.
  Downloads(this._session, {this.library, this.prefs}) {
    // Reading stores pages too, and eviction lets them go: whatever shows
    // what is on the device hears of it here.
    _store.changes.addListener(notifyListeners);
    _session.addListener(_onSession);
  }
  final Session _session;
  final LibraryState? library;
  final SharedPreferences? prefs;

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _saving?.cancel();
    _store.changes.removeListener(notifyListeners);
    _session.removeListener(_onSession);
    super.dispose();
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  final List<DownloadJob> jobs = [];

  /// The unfinished job each volume is in: asked of every volume on a shelf
  /// each time one is drawn.
  final Map<String, DownloadJob> _jobOf = {};
  int _revision = 0;

  /// Bumped whenever the set of downloaded volumes changes.
  int get revision => _revision;

  ContentStore get _store => _session.store;

  /// Whether a download the reader asked for is under way; background
  /// prefetching waits for it.
  bool get busy => checking != null || jobs.any((j) => j.running && !j.cancelled);

  /// Books still to be finished.
  int get unfinished => jobs.where((j) => j.running && !j.cancelled).length;

  bool isDownloaded(String sku) => _store.isMarkedDownloaded(sku);

  DownloadJob? jobFor(String sku) => _jobOf[sku];

  /// Downloads [skus], skipping what is already downloaded — unless
  /// [refresh], which checks downloaded volumes for anything new.
  void enqueue(String title, List<String> skus, {bool refresh = false}) {
    final wanted = skus.where((s) => (refresh || !isDownloaded(s)) && jobFor(s) == null).toSet().toList();
    if (wanted.isEmpty) return;
    final job = DownloadJob('job-${_serial++}-${DateTime.now().microsecondsSinceEpoch}', title, wanted, refresh: refresh);
    jobs.add(job);
    for (final sku in wanted) {
      _jobOf[sku] = job;
    }
    _save();
    notifyListeners();
    _pump();
  }

  int _serial = 0;

  void cancel(DownloadJob job) {
    job.cancelled = true;
    // One under way stops at its next file; one waiting has nothing to stop.
    if (!job.active) _finish(job, job.main ?? _stopped(job));
    notifyListeners();
  }

  /// Stops the whole queue, and a "download all" still asking.
  void cancelAll() {
    _checkSerial++;
    checking = null;
    for (final job in jobs.where((j) => j.running && !j.cancelled).toList()) {
      cancel(job);
    }
    jobs.removeWhere((j) => !j.running && j.result!.stopped);
    notifyListeners();
  }

  void dismiss(DownloadJob job) {
    jobs.remove(job);
    notifyListeners();
  }

  static DownloadResult _stopped(DownloadJob job) => DownloadResult(completed: const [], incomplete: job.skus, failedFiles: const [], stopped: true);

  void _finish(DownloadJob job, DownloadResult result) {
    job.result = result;
    _jobOf.removeWhere((_, j) => j == job);
    // Of a long queue, only the last few done are kept to be seen.
    final done = jobs.where((j) => j.result?.ok ?? false).toList();
    if (done.length > 5) jobs.remove(done.first);
    _save();
  }

  // ── Download all ──────────────────────────────────────────────────────────

  /// The "download all" under way, while it asks which volumes open.
  DownloadCheck? checking;
  int _checkSerial = 0;
  static const _checkLanes = 6;

  /// Queues what the account can open of [books], a job for each, as soon as
  /// a book's volumes have all been asked about: queued blind, every volume
  /// not owned would come back as a failed download.
  ///
  /// Asked every time, never taken from what was learned before
  /// (LibraryState.access, which only the background downloads go by): a
  /// book bought since a refusal must download when asked. [probe] says
  /// whether the account can open a volume: true, false, or null when it
  /// could not be told (offline); by default, by asking for its contents.
  ///
  /// Kept here, not by the button that asked, so leaving its page does not
  /// end it. Answers how many volumes were queued; null if it was stopped,
  /// or one is under way already.
  Future<int?> downloadAll(String title, List<CatalogBook> books, {Future<bool?> Function(String sku)? probe}) async {
    if (checking != null) return null;
    final missing = [
      for (final b in books)
        if (missingOf(b) case final skus when skus.isNotEmpty) (b, skus),
    ];
    final check = checking = DownloadCheck(title, missing.fold(0, (n, m) => n + m.$2.length));
    final serial = ++_checkSerial;
    bool stopped() => _disposed || serial != _checkSerial;
    notifyListeners();
    final ask = probe ?? _canOpen;
    final asking = [
      for (final (i, (_, skus)) in missing.indexed)
        for (final sku in skus) (i, sku),
    ];
    final left = [for (final (_, skus) in missing) skus.length];
    final opens = <String>{};
    final learned = <String, bool>{};
    var next = 0, queued = 0, unanswered = 0;
    var told = DateTime.now();

    Future<void> lane() async {
      // A run of volumes that could not be asked about is no connection.
      while (next < asking.length && !stopped() && unanswered < 12) {
        final (i, sku) = asking[next++];
        final open = await ask(sku);
        if (stopped()) return;
        check.asked++;
        unanswered = open == null ? unanswered + 1 : 0;
        if (open != null) learned[sku] = open;
        if (open == true) opens.add(sku);
        if (--left[i] == 0) {
          final (book, skus) = missing[i];
          final mine = skus.where(opens.contains).toList();
          queued += mine.length;
          if (mine.isNotEmpty) enqueue(book.title, mine);
        }
        final now = DateTime.now();
        if (now.difference(told).inMilliseconds > 250) {
          told = now;
          notifyListeners();
        }
      }
    }

    try {
      await Future.wait([for (var i = 0; i < _checkLanes; i++) lane()]);
      // Cut short: a book asked about in part is queued for what opened.
      if (!stopped()) {
        for (final (i, (book, skus)) in missing.indexed) {
          if (left[i] == 0) continue;
          final mine = skus.where(opens.contains).toList();
          queued += mine.length;
          if (mine.isNotEmpty) enqueue(book.title, mine);
        }
      }
    } finally {
      library?.noteAccessAll(learned);
      if (serial == _checkSerial) checking = null;
      notifyListeners();
    }
    return stopped() ? null : queued;
  }

  Future<bool?> _canOpen(String sku) async {
    try {
      await _session.ready();
      await _store.contentsJson(_session.api, sku, download: true);
      return true;
    } catch (e) {
      return LibraryState.isRefusal(e) ? false : null;
    }
  }

  /// The volumes of [book] not on the device and not on their way.
  List<String> missingOf(CatalogBook book) => [
        for (final v in book.volumes)
          if (!isDownloaded(v.sku) && jobFor(v.sku) == null) v.sku,
      ];

  // ── The queue across launches ─────────────────────────────────────────────

  static const _queueKey = 'openscroll.downloads.queue.v1';
  Timer? _saving;

  void _save() {
    if (prefs == null || _disposed) return;
    _saving ??= Timer(const Duration(milliseconds: 400), () {
      _saving = null;
      final left = [
        for (final j in jobs)
          if (j.running && !j.cancelled) {'title': j.title, 'skus': j.skus, if (j.refresh) 'refresh': true},
      ];
      left.isEmpty ? prefs!.remove(_queueKey) : prefs!.setString(_queueKey, jsonEncode(left));
    });
  }

  /// Takes up what was still queued when the app was last closed. The files
  /// fetched by then are on the device, and are not fetched again.
  void restore() {
    final raw = prefs?.getString(_queueKey);
    if (raw == null) return;
    try {
      for (final j in jsonDecode(raw) as List) {
        final skus = [for (final s in (j as Map)['skus'] as List) '$s'];
        enqueue('${j['title']}', skus, refresh: j['refresh'] == true);
        // Its volumes here already but not their diagrams: nothing is
        // queued for those, and a tap still fetches them.
      }
    } catch (e) {
      debugPrint('[download] the saved queue could not be read: $e');
    }
    _save();
  }

  // ── The work ──────────────────────────────────────────────────────────────

  /// Books fetched side by side.
  static const _sideBySide = 3;

  /// There is no connection: the queue waits until the session is back
  /// (which tries for itself, state/session.dart).
  bool get waitingForConnection => _waiting;
  bool _waiting = false;

  void _onSession() {
    if (!_waiting || _session.state != SessionState.ready) return;
    _waiting = false;
    notifyListeners();
    _pump();
  }

  /// A job waiting for its volumes' own files, or fetching them. The second
  /// phase of another gives way to it: what the reader asked for comes
  /// before extras.
  bool get _mainWaiting => jobs.any((j) => j.running && !j.cancelled && j.main == null);

  void _pump() {
    if (_disposed || _waiting) return;
    var fetching = jobs.where((j) => j.active && j.main == null).length;
    while (fetching < _sideBySide) {
      final next = jobs.where((j) => j.running && !j.cancelled && !j.active && j.main == null).firstOrNull;
      if (next == null) break;
      next.active = true;
      fetching++;
      unawaited(_work(next, _fetch));
    }
    if (_mainWaiting || jobs.any((j) => j.active)) return;
    final next = jobs.where((j) => j.running && !j.cancelled).firstOrNull;
    if (next == null) return;
    next.active = true;
    unawaited(_work(next, _finishWithExtras));
  }

  Future<void> _work(DownloadJob job, Future<void> Function(DownloadJob) step) async {
    try {
      await step(job);
    } catch (e) {
      debugPrint('[download] ${job.title}: $e');
      job.main ??= DownloadResult(completed: const [], incomplete: job.skus, failedFiles: const [], stopped: false);
      _finish(job, job.main!);
    } finally {
      job.active = false;
      if (job.running && job.cancelled) _finish(job, job.main ?? _stopped(job));
      job.notifyListeners();
      notifyListeners();
      _pump();
    }
  }

  /// The volumes' own files.
  Future<void> _fetch(DownloadJob job) async {
    notifyListeners();
    await _session.ready();
    final before = job.progress.filesDone;
    final result = await _store.download(
      _session.api,
      job.skus,
      onProgress: job._report,
      stop: () => job.cancelled || _disposed || _waiting,
      hold: _letReaderBy,
      refresh: job.refresh,
    );
    // Left for when there is a connection: another job found there is none.
    if (_waiting && result.stopped && !job.cancelled) return;
    if (result.lostConnection && !job.cancelled && !job.refresh) {
      if (job.progress.filesDone > before) job._stalled = 0;
      if (await _connectionLost(job)) return;
    }
    job.main = result;
    // An update applied is no longer pending (state/updates.dart); one
    // that fell short is found again by the next check.
    if (job.refresh) {
      for (final sku in result.completed) {
        await _store.clearPendingUpdate(sku);
      }
    }
    // The volumes are what was asked for, and are marked already; the
    // book page can say so while their diagrams follow.
    _revision++;
    if (result.stopped) _finish(job, result);
  }

  Future<void>? _reconnecting;

  /// Whether [job] is to be tried again: there is no connection (the queue
  /// then waits for one), or there is and it has not failed often yet.
  Future<bool> _connectionLost(DownloadJob job) async {
    if (_waiting) return true;
    await (_reconnecting ??= _session.connect().whenComplete(() => _reconnecting = null));
    if (_disposed || _waiting) return true;
    if (_session.state == SessionState.offline) {
      _waiting = true;
      return true;
    }
    return ++job._stalled < 3;
  }

  /// A page being opened goes first, for a moment: not for as long as the
  /// reader reads on, or nothing would ever come down.
  Future<void> _letReaderBy() async {
    for (var i = 0; i < 6 && _session.busy; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  Future<void> _finishWithExtras(DownloadJob job) async {
    var finished = true;
    try {
      finished = await _extras(job, job.main!, job._report);
    } catch (e) {
      // Extras never fail a download: what is missing opens live.
      debugPrint('[download] extras: $e');
    }
    // Set only now, so the job reads as running (and the prefetcher stands
    // aside) until the second phase is over too. One that gave way to
    // another job's files picks up again after them, planning afresh: what
    // arrived meanwhile drops out of the plan.
    if (finished || job.cancelled) _finish(job, job.main!);
  }

  /// The second phase: each volume's diagrams, and what its citations need
  /// for their previews to open offline (core/extras.dart). It stands aside
  /// for the reader, as the prefetch does; not for the queue, which is this.
  ///
  /// Answers false when it gave way to a job still waiting for its files.
  Future<bool> _extras(DownloadJob job, DownloadResult result, void Function(DownloadProgress) report) async {
    var gaveWay = false;
    bool stop() {
      if (job.cancelled || _disposed) return true;
      if (_mainWaiting) gaveWay = true;
      return gaveWay;
    }

    final access = library?.access ?? const <String, bool>{};
    final book = _session.catalog.bookBySku(job.skus.first);
    final runner = ExtrasRunner(
      dafPages: book != null && _session.settings.viewModeFor(categoryById(book.category)) == ViewMode.tzurasHadaf,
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
      lanes: _session.api.canBatch ? 2 : 6,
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
