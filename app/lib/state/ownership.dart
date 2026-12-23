import 'dart:async';
import 'dart:convert';
import 'dart:math' show min;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api.dart';
import 'session.dart';

/// Whether a volume may be read: bought outright, or held by subscription
/// and for how long.
///
/// ArtScroll's `rentals` call (ArtScrollApi.rentals) lists every volume the
/// account holds by subscription, each until a date (the period's end); a
/// volume the account can open that is not listed is the reader's for good.
/// The rules, as asked for:
///
/// - **Bought:** read on and offline for good. Never checked.
/// - **By subscription, before its date:** read on and offline.
/// - **Past its date, checked since and not renewed:** closed. A check after
///   the date that still shows the old date (or no longer lists the volume)
///   means the subscription did not renew.
/// - **Past its date, not checked since** (offline since before it): a week's
///   grace, with a banner that can be dismissed, then closed until a check
///   gets through.
///
/// Dates are kept on this device's clock: an expiry is stored as the check's
/// own time plus how far the server said the expiry was from its clock
/// (`expires - server_time`), so the server's time zone, and this device's
/// clock being off, do not matter.
enum Holding { owned, active, grace, ended }

class VolumeHolding {
  const VolumeHolding(this.holding, {this.until, this.graceUntil});
  final Holding holding;

  /// The subscription period's end, for a subscription volume.
  final DateTime? until;

  /// In grace: the last day it may be read without a check.
  final DateTime? graceUntil;

  bool get readable => holding != Holding.ended;
}

class Ownership extends ChangeNotifier {
  Ownership(this._prefs, {DateTime Function()? clock}) : _now = clock ?? DateTime.now {
    try {
      final raw = _prefs.getString(_key);
      if (raw != null) {
        final j = jsonDecode(raw) as Map<String, dynamic>;
        subscriptions = [for (final s in (j['subs'] as List? ?? const [])) '$s'];
        lastCheck = j['checked'] == null ? null : DateTime.fromMillisecondsSinceEpoch(j['checked'] as int);
        expires = {for (final e in (j['expires'] as Map? ?? const {}).entries) '${e.key}': DateTime.fromMillisecondsSinceEpoch(e.value as int)};
        _dismissedFor = j['dismissed'] as int?;
        _wholeAt = j['whole'] as int?;
        _refused = j['refused'] as String?;
      }
    } catch (e) {
      debugPrint('OpenScroll: ownership unreadable ($e)');
    }
  }

  static const _key = 'openscroll.ownership.v1';
  static const grace = Duration(days: 7);

  final SharedPreferences _prefs;
  final DateTime Function() _now;

  /// The subscriptions in force at the last check (ArtScroll's identifiers,
  /// e.g. APPALL).
  List<String> subscriptions = const [];

  /// Each subscription volume's period end, on this device's clock.
  Map<String, DateTime> expires = {};

  /// The last successful check, on this device's clock.
  DateTime? lastCheck;

  int? _dismissedFor;

  /// When the whole library was last found to be the account's own, and the
  /// volume that last showed it is not.
  int? _wholeAt;
  String? _refused;

  /// The account bought the whole library, once: nothing in it is held by
  /// subscription, and it opens every book ([noteWhole]).
  bool get ownsLibrary => _wholeAt != null;

  /// Nothing is held by subscription, as of the last check: what the account
  /// opens, it bought.
  bool get noneBySubscription => lastCheck != null && subscriptions.isEmpty && !expires.values.any((end) => lastCheck!.isBefore(end));

  /// Whether to ask (again) if the whole library is owned: a yes stands for a
  /// month, a no is asked again at each check, which one refusal settles.
  bool get wholeDue => noneBySubscription && (_wholeAt == null || _now().difference(DateTime.fromMillisecondsSinceEpoch(_wholeAt!)) > const Duration(days: 30));

  /// The volume to ask about first: the one refused last time.
  String? get lastRefused => _refused;

  /// What asking for every book found: all of them opened, or [refused] did
  /// not. With all of them open and none by subscription, a subscription that
  /// lapsed before the purchase has nothing left to close.
  void noteWhole({String? refused}) {
    if (refused == null) {
      _wholeAt = _now().millisecondsSinceEpoch;
      expires = {};
    } else {
      _wholeAt = null;
    }
    _refused = refused;
    _save();
    notifyListeners();
  }

  void _save() => _prefs.setString(
        _key,
        jsonEncode({
          'subs': subscriptions,
          'checked': lastCheck?.millisecondsSinceEpoch,
          'expires': {for (final e in expires.entries) e.key: e.value.millisecondsSinceEpoch},
          'dismissed': _dismissedFor,
          'whole': _wholeAt,
          'refused': _refused,
        }),
      );

  /// Takes a `rentals` answer, received at [at] (now by default).
  void applyCheck(Map<String, dynamic> reply, {DateTime? at}) {
    final now = at ?? _now();
    final server = _parse(reply['server_time']);
    final next = <String, DateTime>{};
    for (final r in (reply['rentals'] as List? ?? const [])) {
      if (r is! Map) continue;
      final sku = '${r['sku'] ?? ''}';
      final end = _parse(r['expires']);
      if (sku.isEmpty || end == null) continue;
      // Relative to the server's own clock when it gave one.
      next[sku] = server == null ? end : now.add(end.difference(server));
    }
    // A volume held by subscription before and not listed now has lapsed:
    // it stays known as a subscription volume, ended as of this check (or
    // its old date, if that came first), so it is not taken for a purchase.
    for (final e in expires.entries) {
      if (!next.containsKey(e.key)) next[e.key] = e.value.isBefore(now) ? e.value : now;
    }
    expires = next;
    subscriptions = [for (final s in (reply['active_subscriptions'] as List? ?? const [])) '$s'];
    lastCheck = now;
    if (!noneBySubscription) _wholeAt = null;
    _save();
    notifyListeners();
  }

  /// Another account: nothing known of this one's holdings.
  void forget() {
    expires = {};
    subscriptions = const [];
    lastCheck = null;
    _dismissedFor = null;
    _wholeAt = null;
    _refused = null;
    _save();
    notifyListeners();
  }

  static DateTime? _parse(Object? v) {
    if (v is! String || v.isEmpty) return null;
    // "2026-12-20 01:41:12": the server's wall clock, compared only with its
    // own server_time, so read as if UTC on both sides.
    return DateTime.tryParse('${v.replaceFirst(' ', 'T')}Z');
  }

  VolumeHolding of(String sku) {
    final end = expires[sku];
    if (end == null) return const VolumeHolding(Holding.owned);
    final now = _now();
    if (now.isBefore(end)) return VolumeHolding(Holding.active, until: end);
    final checked = lastCheck;
    // Checked since the date, and the date did not move: not renewed.
    if (checked != null && !checked.isBefore(end)) return VolumeHolding(Holding.ended, until: end);
    final graceUntil = end.add(grace);
    if (now.isBefore(graceUntil)) return VolumeHolding(Holding.grace, until: end, graceUntil: graceUntil);
    return VolumeHolding(Holding.ended, until: end);
  }

  bool readable(String sku) => of(sku).readable;

  /// The current period's end: the latest date among the subscription
  /// volumes (they normally share one).
  DateTime? get periodEnd => expires.values.fold<DateTime?>(null, (a, b) => a == null || b.isAfter(a) ? b : a);

  int get subscriptionVolumes => expires.length;

  /// The whole subscription's standing, from its period end.
  Holding get standing {
    final end = periodEnd;
    if (end == null) return Holding.owned;
    final now = _now();
    if (now.isBefore(end)) return Holding.active;
    if (lastCheck != null && !lastCheck!.isBefore(end)) return Holding.ended;
    return now.isBefore(end.add(grace)) ? Holding.grace : Holding.ended;
  }

  /// The grace banner: while in grace, until dismissed for this period.
  bool get showGraceBanner => standing == Holding.grace && _dismissedFor != periodEnd?.millisecondsSinceEpoch;

  void dismissGraceBanner() {
    _dismissedFor = periodEnd?.millisecondsSinceEpoch;
    _save();
    notifyListeners();
  }
}

/// Asks ArtScroll what the account holds by subscription: when the session
/// is ready, on resume, and every few hours while open, and at once when a
/// period's end has passed without a check since. A failed check (offline)
/// changes nothing: the grace rules in [Ownership] take it from there.
class OwnershipDriver {
  OwnershipDriver({required this.ownership, required this.session}) {
    session.addListener(_onSession);
    _lifecycle = AppLifecycleListener(onResume: checkSoon);
    _timer = Timer.periodic(const Duration(hours: 1), (_) => checkSoon());
    _onSession();
  }

  final Ownership ownership;
  final Session session;
  late final AppLifecycleListener _lifecycle;
  late final Timer _timer;
  bool _checking = false;
  bool _wasReady = false;

  static const every = Duration(hours: 6);

  bool get _canCheck => session.linked && session.state == SessionState.ready && session.api.token.isNotEmpty;

  void _onSession() {
    final ready = _canCheck;
    if (ready && !_wasReady) checkNow();
    _wasReady = ready;
  }

  /// A check if one is due: none for a while, or a period ended since.
  void checkSoon() {
    final last = ownership.lastCheck;
    final end = ownership.periodEnd;
    final now = DateTime.now();
    final due = last == null || now.difference(last) > every || (end != null && now.isAfter(end) && last.isBefore(end));
    if (due) checkNow();
  }

  Future<void> checkNow() async {
    if (_checking || !_canCheck) return;
    _checking = true;
    try {
      final api = session.api;
      ownership.applyCheck(await api.rentals());
      if (ownership.wholeDue) await _checkWhole(api);
    } catch (e) {
      debugPrint('OpenScroll: subscription check failed ($e)');
    } finally {
      _checking = false;
    }
  }

  /// Asks for a volume of every book, a few at a time, until one is refused.
  /// Most accounts are refused within the first few; only one that holds the
  /// whole library is asked about all of it, and that once a month. An
  /// account changed, or a connection dropped, on the way settles nothing.
  Future<void> _checkWhole(ArtScrollApi api) async {
    final last = ownership.lastRefused;
    final skus = [?last, for (final s in session.catalog.librarySample) if (s != last) s];
    if (skus.isEmpty) return;
    for (var i = 0; i < skus.length; i += 4) {
      final some = skus.sublist(i, min(i + 4, skus.length));
      // Behind whatever the reader is opening.
      while (session.busy) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
      final open = await Future.wait(some.map((s) => _opens(api, s)));
      if (!identical(api, session.api) || !_canCheck) return;
      final no = open.indexOf(false);
      if (no >= 0) return ownership.noteWhole(refused: some[no]);
    }
    ownership.noteWhole();
  }

  /// A volume the store has nothing for (not out yet) is no one's: it does not
  /// count against the account.
  static Future<bool> _opens(ArtScrollApi api, String sku) async {
    try {
      return await api.canOpen(sku);
    } on ArtScrollApiError catch (e) {
      if (e.apiError.contains('No Pages Exist')) return true;
      rethrow;
    }
  }

  void dispose() {
    session.removeListener(_onSession);
    _lifecycle.dispose();
    _timer.cancel();
  }
}
