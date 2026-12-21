import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/updates.dart';
import 'downloads.dart';
import 'library.dart';
import 'session.dart';
import 'settings.dart';

/// Checks downloaded volumes for updates, and applies them.
///
/// A check asks the server for each downloaded volume's contents — one
/// request a volume, no files — and compares the date the contents give
/// each file with the date of the copy stored (core/updates.dart). What it
/// finds is kept in the store, so "N updates available" outlasts the app
/// being closed, until the update is applied.
///
/// On launch it runs by itself when [Settings.checkUpdates] is on, at most
/// once a day, and quietly: it stands aside while the reader is opening a
/// page or a download is running, as the prefetch does. From the Offline
/// page it runs at once.
///
/// With [Settings.autoUpdate] on, what a check finds is applied as soon as
/// it is done; otherwise the Offline page offers it.
///
/// Applying an update is a download job ([Downloads.enqueue] with
/// `refresh`), which fetches only the changed files — and, for a volume
/// downloaded before its diagrams and cited passages were fetched with it,
/// those too: that is the job's second phase, which such a volume never had.
class Updates extends ChangeNotifier {
  Updates({
    required this.prefs,
    required this.session,
    required this.settings,
    required this.downloads,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    pending = session.store.pendingUpdates;
    downloads.addListener(_onDownloads);
  }

  final SharedPreferences prefs;
  final Session session;
  final Settings settings;
  final Downloads downloads;
  final DateTime Function() _clock;

  static const _lastKey = 'openscroll.updates.last';

  /// Volumes with an update waiting, by SKU.
  late Map<String, VolumeChanges> pending;

  bool checking = false;

  /// Volumes checked so far in the running check, of how many.
  int checked = 0, toCheck = 0;

  /// The banner was closed; it returns with the next check that finds more.
  bool dismissed = false;

  /// The last check ran to the end and found nothing.
  bool upToDate = false;

  /// When the last check ran to the end, in ms since the epoch.
  int? get lastCheck => prefs.getInt(_lastKey);

  bool _queueBusy = false;

  /// When the queue has finished, what is still pending in the store comes
  /// back: an update that failed or was stopped stays in the store (only a
  /// completed one is cleared), so its banner returns rather than being
  /// lost until the next check.
  void _onDownloads() {
    final busy = downloads.busy;
    if (_queueBusy && !busy) {
      pending = session.store.pendingUpdates;
      notifyListeners();
    }
    _queueBusy = busy;
  }

  bool _started = false;
  bool _disposed = false;
  Timer? _timer;
  SessionState? _lastState;

  /// Begins the daily check. Not in the constructor, so a test (or a page
  /// test's provider tree) can build one without timers or network.
  void start() {
    if (_started) return;
    _started = true;
    _lastState = session.state;
    session.addListener(_onSession);
    // The app left open overnight checks the next day too; the test is a
    // comparison until a day has passed.
    _timer = Timer.periodic(const Duration(hours: 1), (_) => maybeCheck());
    maybeCheck();
  }

  void _onSession() {
    final state = session.state;
    final cameOnline = state == SessionState.ready && _lastState != SessionState.ready;
    _lastState = state;
    if (cameOnline) maybeCheck();
  }

  /// Whether the launch check would run now: on, online, something to check,
  /// and no completed check within the day.
  bool get due =>
      settings.checkUpdates &&
      session.state == SessionState.ready &&
      session.store.downloadedSkus.isNotEmpty &&
      checkDue(lastCheck, _clock());

  /// Runs the quiet daily check if it is [due]. Answers the check, or null.
  Future<void>? maybeCheck() {
    if (_disposed || checking || !due) return null;
    return check(background: true);
  }

  /// Checks every downloaded volume. [background] holds each request back
  /// while the reader or a download is busy.
  ///
  /// The day is stamped only when every volume was asked: a check cut short
  /// by the connection is tried again when the session is next online, not
  /// tomorrow.
  Future<void> check({bool background = false}) async {
    if (checking || _disposed) return;
    final store = session.store;
    checking = true;
    upToDate = false;
    dismissed = false;
    final skus = [for (final s in store.downloadedSkus) if (downloads.jobFor(s) == null) s];
    toCheck = skus.length;
    checked = 0;
    notifyListeners();
    var complete = true;
    try {
      if (session.state != SessionState.ready) await session.ready();
      for (final sku in skus) {
        if (background ? !await _proceed() : (_disposed || session.state != SessionState.ready)) {
          complete = false;
          break;
        }
        // Removed, or queued, while the check went on.
        if (!store.isMarkedDownloaded(sku) || downloads.jobFor(sku) != null) continue;
        try {
          final changes = await checkVolume(store, session.api, sku);
          if (changes != null) {
            await store.setPendingUpdate(changes);
            if (changes.any) {
              pending[sku] = changes;
            } else {
              pending.remove(sku);
            }
          }
        } catch (e) {
          // Refused: whatever the account no longer owns is the reader's
          // business (the store drops it when read), not an update.
          if (!LibraryState.isRefusal(e)) {
            debugPrint('[updates] $sku: $e');
            complete = false;
            break;
          }
        }
        checked++;
        if (!_disposed) notifyListeners();
      }
      if (complete && !_disposed) {
        await prefs.setInt(_lastKey, _clock().millisecondsSinceEpoch);
        upToDate = pending.isEmpty;
      }
    } finally {
      checking = false;
      if (!_disposed) notifyListeners();
    }
    // Applied here, at the end of a check, and not when the queue gives a
    // failed update back to [pending]: that would retry a failing file
    // without end. What fails waits for the banner or the next check.
    if (settings.autoUpdate && !_disposed && pending.isNotEmpty) applyAll();
  }

  /// Holds a background request back while the reader or the download
  /// queue is busy; false stops the check (closed, or gone offline).
  Future<bool> _proceed() async {
    while (!_disposed && (session.busy || downloads.busy)) {
      await Future<void>.delayed(const Duration(milliseconds: 750));
    }
    return !_disposed && session.state == SessionState.ready;
  }

  /// Applies the updates of [skus]: one download job per book, so the queue
  /// names what it is updating.
  void apply(Iterable<String> skus) {
    final catalog = session.catalog;
    final byBook = <String, List<String>>{};
    for (final sku in skus) {
      if (!pending.containsKey(sku)) continue;
      final title = catalog.bookBySku(sku)?.title ?? sku;
      (byBook[title] ??= []).add(sku);
      // Out of the banner now; kept in the store until the job finishes,
      // so one cut short is still pending after a relaunch.
      pending.remove(sku);
    }
    for (final MapEntry(key: title, value: list) in byBook.entries) {
      downloads.enqueue(title, list, refresh: true);
    }
    notifyListeners();
  }

  void applyAll() => apply(pending.keys.toList());

  void dismiss() {
    dismissed = true;
    notifyListeners();
  }

  /// Forgets what the store no longer has (a volume removed, or everything).
  void _prune() {
    final store = session.store;
    pending.removeWhere((sku, _) => !store.isMarkedDownloaded(sku));
  }

  /// The pending update of [sku], if any.
  VolumeChanges? of(String sku) {
    _prune();
    return pending[sku];
  }

  int get count {
    _prune();
    return pending.length;
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    downloads.removeListener(_onDownloads);
    if (_started) session.removeListener(_onSession);
    super.dispose();
  }
}
