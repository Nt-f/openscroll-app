import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' hide Category;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/catalog.dart';
import '../core/daily_learning.dart';
import '../core/extras.dart';
import '../core/previews.dart' show fetchSefariaPassage;
import '../core/prefetch.dart';
import '../core/schedules.dart' show dayKey;
import '../core/storage.dart';
import '../core/toc.dart';
import '../render/mishnah_page.dart' show isMishnahOriginal, mishnahCompanions;
import '../render/tzuras_hadaf.dart' show isVilnaFile, tzurasHadafCompanions;
import 'downloads.dart';
import 'library.dart';
import 'schedules.dart';
import 'session.dart';
import 'settings.dart';

/// Keeps the coming days of the followed learning on the device, so today's
/// and the next few days' readings open with no connection.
///
/// Quiet by design: it runs when the session comes online and at most once a
/// day after that (or when what is followed changes), fetches only what is
/// missing or due a refresh, two files at a time, and stands aside whenever
/// the reader is opening something or a download the reader asked for is
/// running.
class Prefetcher extends ChangeNotifier {
  Prefetcher({
    required this.prefs,
    required this.session,
    required this.settings,
    required this.library,
    required this.schedules,
    required this.downloads,
  });

  final SharedPreferences prefs;
  final Session session;
  final Settings settings;
  final LibraryState library;
  final ScheduleStore schedules;
  final Downloads downloads;

  static const _lastKey = 'openscroll.prefetch.last';
  /// Two files at a time natively; on the web one lane, which already
  /// carries a batch of several files per request.
  int get _lanes => session.api.canBatch ? 1 : 2;

  /// The last plan worked out, after any fetching; null until the first.
  PrefetchPlan? plan;

  /// The window [plan] covers, in days, and the day it starts.
  int planDays = 0;
  String planDay = '';
  bool running = false;

  /// Whether the next [Settings.prefetchDays] days would all open offline.
  /// Nothing to keep is not "ready": the line is for when there was.
  bool get readyOffline {
    final p = plan;
    return settings.prefetchDays > 0 &&
        !running &&
        p != null &&
        p.wanted.isNotEmpty &&
        p.readyOffline &&
        planDays == settings.prefetchDays &&
        planDay == dayKey(DateTime.now());
  }

  bool _started = false;
  bool _disposed = false;
  bool _again = false;
  bool _againFetch = false;
  SessionState? _lastState;
  String _watching = '';
  Timer? _daily;
  Timer? _debounce;

  /// The extras pass of the last run, while it lasts.
  Future<void>? _extrasTask;

  /// Files refused one by one this launch: not asked for again until the
  /// next, though the volume's contents opened.
  final Set<String> _refusedFiles = {};

  /// Begins watching. Not in the constructor, so a test can build one
  /// without timers or network.
  void start() {
    if (_started) return;
    _started = true;
    _lastState = session.state;
    _watching = _signature();
    session.addListener(_onSession);
    settings.addListener(_onChange);
    schedules.addListener(_onChange);
    // A clock, not a schedule: the app left open overnight starts the new day.
    // Every few minutes, so the line is never a day behind for long; the
    // check is a string compare until the day turns.
    _daily = Timer.periodic(const Duration(minutes: 10), (_) {
      final today = dayKey(DateTime.now());
      final online = session.state == SessionState.ready;
      if (planDay != today || (online && prefs.getString(_lastKey) != today)) {
        if (running) return;
        if (planDay != today) {
          planDay = '';
          notifyListeners();
        }
        _request(fetch: online);
      }
    });
    _request(fetch: session.state == SessionState.ready);
  }

  void _onSession() {
    final state = session.state;
    final cameOnline = state == SessionState.ready && _lastState != SessionState.ready;
    _lastState = state;
    if (cameOnline) _request(fetch: true);
  }

  /// What a change must touch to matter: the window, the programmes, the
  /// schedules. Anything else in settings (the theme…) is ignored.
  String _signature() => jsonEncode([
        settings.prefetchDays,
        settings.followed,
        for (final s in schedules.active) [s.id, s.units.length, s.start.toIso8601String(), s.perDay, s.finishBy?.toIso8601String(), s.daysOff.length, s.weekdays.length],
      ]);

  void _onChange() {
    final now = _signature();
    if (now == _watching) return;
    _watching = now;
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 2), () => _request(fetch: session.state == SessionState.ready));
  }

  void _request({required bool fetch}) {
    if (_disposed) return;
    if (running) {
      _again = true;
      _againFetch |= fetch;
      return;
    }
    unawaited(_run(fetch: fetch));
  }

  Future<void> _run({required bool fetch}) async {
    // Only a registered session fetches; otherwise the plan is worked out
    // from what is stored, which is what the Today line needs.
    fetch = fetch && session.state == SessionState.ready;
    running = true;
    notifyListeners();
    PrefetchPlan? extrasFor;
    try {
      // One pass at a time: the last run's extras finish before this
      // run fetches anything.
      await _extrasTask;
      final days = settings.prefetchDays;
      if (days <= 0) {
        plan = null;
        planDays = 0;
        return;
      }
      final today = dayKey(DateTime.now());
      var p = await _plan(days, online: fetch);
      if (fetch && p.toFetch.isNotEmpty && !_disposed) {
        final failed = await session.store.fetchFiles(
          session.api,
          [for (final f in p.toFetch) if (!_refusedFiles.contains(f.name)) f.name],
          lanes: _lanes,
          proceed: _proceed,
        );
        failed.forEach((name, e) {
          if (LibraryState.isRefusal(e)) _refusedFiles.add(name);
        });
        // What is here now, without asking the network again.
        p = await _plan(days, online: false);
      }
      if (fetch && !session.store.offline) await prefs.setString(_lastKey, dayKey(DateTime.now()));
      plan = p;
      planDays = days;
      planDay = today;
      if (fetch) extrasFor = p;
    } catch (e) {
      debugPrint('[prefetch] $e');
    } finally {
      running = false;
      if (!_disposed) notifyListeners();
      // After the plan is out: the Today line says the readings are ready
      // without waiting for their diagrams and citations, which follow.
      if (extrasFor != null && !_disposed) _extrasTask = _extras(extrasFor);
      if (_again && !_disposed) {
        final f = _againFetch;
        _again = _againFetch = false;
        _request(fetch: f);
      }
    }
  }

  /// The diagrams of the sections just fetched, and what their citations
  /// need to preview offline — as a download fetches them for a volume
  /// (core/extras.dart), at the prefetch's pace. Failures are left to the
  /// tap that would have fetched them anyway.
  Future<void> _extras(PrefetchPlan p) async {
    try {
      await _extrasOf(p);
    } catch (e) {
      debugPrint('[prefetch] extras: $e');
    }
  }

  Future<void> _extrasOf(PrefetchPlan p) async {
    final store = session.store;
    final bySku = <String, List<String>>{};
    for (final f in p.wanted) {
      if (store.isStored(f.name)) (bySku[f.sku] ??= []).add(f.name);
    }
    if (bySku.isEmpty) return;
    final runner = ExtrasRunner(
      store: store,
      api: session.api,
      access: library.access,
      fetchSefaria: settings.fetchSefaria ? fetchSefariaPassage : null,
      proceed: _proceed,
      isRefusal: LibraryState.isRefusal,
      // A known owner stays one: one refused page is not a refused volume.
      noteRefused: (sku) {
        if (library.access[sku] == null) library.noteAccess(sku, false);
      },
      lanes: _lanes,
    );
    for (final MapEntry(key: sku, value: files) in bySku.entries) {
      if (_disposed || !await _proceed()) return;
      try {
        // As read, not downloaded: these sections are kept from reading, so
        // their diagrams are too.
        await runner.run(sku, await runner.plan(sku, files), ownAs: StoreAs.reading);
      } catch (e) {
        debugPrint('[prefetch] extras for $sku: $e');
      }
    }
  }

  /// Holds a request back while the reader or the download queue is busy;
  /// false stops the run (turned off, closed, or gone offline).
  Future<bool> _proceed() async {
    while (!_disposed && (session.busy || downloads.busy)) {
      await Future<void>.delayed(const Duration(milliseconds: 750));
    }
    return !_disposed && settings.prefetchDays > 0 && session.state == SessionState.ready;
  }

  Future<PrefetchPlan> _plan(int days, {required bool online}) {
    final catalog = session.catalog;
    return planPrefetch(
      today: DateTime.now(),
      days: days,
      catalog: catalog,
      readings: (d) => [
        for (final r in todaysReadings(session.learning, d))
          if (settings.followed.contains(r.$2.calendar)) r,
      ],
      editions: (c) {
        final langs = catalog.languagesIn(c.id);
        final owned = catalog.ownedLangs(c.id, library.access);
        return editionOrder(langs, settings.langFor(c.id, langs, owned), owned);
      },
      schedules: schedules.active,
      isDone: library.isDone,
      access: library.access,
      source: _StoreSource(session, online: online, hold: _proceed),
      companions: _companions,
      noteAccess: library.noteAccess,
    );
  }

  /// A section shown as the traditional page opens its companions beside it;
  /// fetch them only for a shelf that shows that page, as they are large.
  /// The translation is optional: the page opens without it (and an
  /// account with only the free Vilna edition is refused it).
  List<({String name, bool optional})> _companions(String categoryId, String file) {
    final category = categoryById(categoryId);
    final mode = settings.viewModeFor(category);
    final daf = tzurasHadafCompanions(file);
    if (daf != null && (mode == ViewMode.tzurasHadaf || isVilnaFile(file))) {
      return [(name: daf.pdf, optional: false), (name: daf.xml, optional: false), (name: daf.translation, optional: true)];
    }
    final mishnah = mishnahCompanions(file);
    if (mishnah != null && (mode == ViewMode.tzurasHadaf || isMishnahOriginal(file))) {
      return [(name: mishnah.original, optional: false), (name: mishnah.translation, optional: true)];
    }
    return const [];
  }

  @override
  void dispose() {
    _disposed = true;
    _daily?.cancel();
    _debounce?.cancel();
    if (_started) {
      session.removeListener(_onSession);
      settings.removeListener(_onChange);
      schedules.removeListener(_onChange);
    }
    super.dispose();
  }
}

/// The content store as the planner sees it. Offline (or when only checking)
/// contents come from what is stored; online they are fetched if missing.
class _StoreSource implements PrefetchSource {
  _StoreSource(this.session, {required this.online, required this.hold});
  final Session session;
  final bool online;

  /// Awaited before asking the network, as every prefetch request is.
  final Future<bool> Function() hold;

  ContentStore get _store => session.store;

  @override
  Future<List<TocEntry>?> contents(String sku) async {
    if (!online) {
      final cached = await _store.cachedContents(sku);
      return cached == null ? null : TocEntry.listFrom(cached);
    }
    if (!await _store.has(sku) && !await hold()) return null;
    try {
      return TocEntry.listFrom(jsonDecode(await _store.contentsJson(session.api, sku, keep: true)) as List);
    } catch (e) {
      if (LibraryState.isRefusal(e)) throw PrefetchRefused(sku);
      return null;
    }
  }

  @override
  Future<FileState> state(String name) => _store.fileState(name);
}
