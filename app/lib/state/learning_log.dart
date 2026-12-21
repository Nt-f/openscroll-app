import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/chazarah.dart';
import '../core/schedules.dart' show dateOnly, dayKey;

/// What the reader has put in: chazarah plans and what became of each
/// review, the day ticks were really made, and engaged reading time.
///
/// Kept compactly, in one preference: time is summed per day per book (no
/// raw events are ever stored), days over [keepDays] old fold into each
/// book's lifetime total, and review records older than any plan can reach
/// are dropped. The days learned themselves stay in LibraryState, where the
/// checklist keeps them; everything here is derived from or added to those.
class LearningLog extends ChangeNotifier {
  LearningLog(this._prefs, {DateTime Function()? clock}) : _clock = clock ?? DateTime.now {
    _load();
  }

  final SharedPreferences _prefs;
  final DateTime Function() _clock;
  static const _key = 'openscroll.learning-log.v1';
  static const _version = 1;

  /// Days of per-day time kept: a year and a bit, for "this month" and the
  /// charts; anything older survives only in the book's total.
  static const keepDays = 400;

  /// Chazarah plans by calendar id ('dafyomi', 'custom:…').
  final Map<String, ReviewPlan> plans = {};

  /// Review id → 'd' and the day it was done ('d2026-11-19'), or 's' for
  /// skipped.
  final Map<String, String> _settled = {};

  /// 'yyyy-mm-dd|calendar' → the day that tick was made, when it was made on
  /// another day (an owed day caught up, or yesterday ticked this morning).
  final Map<String, String> _learnedOn = {};

  /// Engaged seconds: day → book key → seconds.
  final Map<String, Map<String, int>> _time = {};

  /// Book key → its title, and seconds from days already folded away.
  final Map<String, ({String title, int folded})> books = {};

  void _load() {
    try {
      final raw = _prefs.getString(_key);
      if (raw == null) return;
      final j = jsonDecode(raw) as Map<String, dynamic>;
      if ((j['v'] as num?)?.toInt() != _version) return;
      (j['plans'] as Map<String, dynamic>? ?? const {}).forEach((k, v) {
        try {
          plans[k] = ReviewPlan.fromJson(v as Map<String, dynamic>);
        } catch (_) {}
      });
      (j['settled'] as Map<String, dynamic>? ?? const {}).forEach((k, v) => _settled[k] = '$v');
      (j['on'] as Map<String, dynamic>? ?? const {}).forEach((k, v) => _learnedOn[k] = '$v');
      (j['time'] as Map<String, dynamic>? ?? const {}).forEach((day, m) {
        _time[day] = {for (final e in (m as Map<String, dynamic>).entries) e.key: (e.value as num).toInt()};
      });
      (j['books'] as Map<String, dynamic>? ?? const {}).forEach((k, v) {
        final m = v as Map<String, dynamic>;
        books[k] = (title: (m['t'] ?? '') as String, folded: (m['s'] as num?)?.toInt() ?? 0);
      });
    } catch (_) {}
    if (_prune()) _persist();
  }

  void _persist() {
    _prefs.setString(
      _key,
      jsonEncode({
        'v': _version,
        'plans': {for (final e in plans.entries) e.key: e.value.toJson()},
        'settled': _settled,
        'on': _learnedOn,
        'time': _time,
        'books': {for (final e in books.entries) e.key: {'t': e.value.title, 's': e.value.folded}},
      }),
    );
  }

  void _save() {
    _persist();
    notifyListeners();
  }

  /// Folds old days into the books' totals and forgets review records no
  /// plan can still ask about. True if anything went.
  bool _prune() {
    final today = dateOnly(_clock());
    final cutoff = DateTime(today.year, today.month, today.day - keepDays);
    var changed = false;
    for (final day in _time.keys.toList()) {
      final d = DateTime.tryParse(day);
      if (d != null && !d.isBefore(cutoff)) continue;
      for (final e in _time[day]!.entries) {
        final b = books[e.key];
        books[e.key] = (title: b?.title ?? '', folded: (b?.folded ?? 0) + e.value);
      }
      _time.remove(day);
      changed = true;
    }
    // A review is never asked about once its learning is a year and a
    // lapse old (the longest spacing allowed is a year).
    final reviewCutoff = DateTime(today.year, today.month, today.day - 366 - spacedLapse - wholeLapse);
    final before = _settled.length + _learnedOn.length;
    _settled.removeWhere((id, _) => reviewDay(id)?.isBefore(reviewCutoff) ?? true);
    _learnedOn.removeWhere((k, _) => DateTime.tryParse(k.split('|').first)?.isBefore(reviewCutoff) ?? true);
    return changed || before != _settled.length + _learnedOn.length;
  }

  // ── Chazarah ──────────────────────────────────────────────────────────────

  ReviewPlan? planFor(String calendar) => plans[calendar];

  /// Sets (or, with null, removes) a calendar's plan.
  void setPlan(String calendar, ReviewPlan? plan) {
    if (plan == null || !plan.active) {
      if (plans.remove(calendar) == null) return;
    } else {
      plans[calendar] = plan;
    }
    _save();
  }

  bool isSettled(String id) => _settled.containsKey(id);
  bool isSkipped(String id) => _settled[id] == 's';

  /// The day a review was done; null if it was not (or was skipped).
  DateTime? doneOn(String id) {
    final v = _settled[id];
    return v == null || !v.startsWith('d') ? null : DateTime.tryParse(v.substring(1));
  }

  /// Marks reviews done (today) or skipped.
  void settle(Iterable<String> ids, {required bool done}) {
    final mark = done ? 'd${dayKey(_clock())}' : 's';
    var changed = false;
    for (final id in ids) {
      if (_settled[id] == mark) continue;
      _settled[id] = mark;
      changed = true;
    }
    if (changed) _save();
  }

  void unsettle(String id) {
    if (_settled.remove(id) != null) _save();
  }

  /// How many reviews were done (not skipped).
  int get reviewsDone => _settled.values.where((v) => v.startsWith('d')).length;

  /// The day a tick was really made; null when it was made on its own day.
  DateTime? learnedOn(String calendar, DateTime day) {
    final at = _learnedOn['${dayKey(day)}|$calendar'];
    return at == null ? null : DateTime.tryParse(at);
  }

  /// Hears LibraryState's ticks (see LibraryState.onDone).
  void noteDone(String calendar, DateTime day, bool done) {
    if (calendar.startsWith(reviewPrefix)) {
      final id = calendar.substring(reviewPrefix.length);
      done ? settle([id], done: true) : unsettle(id);
      return;
    }
    final key = '${dayKey(day)}|$calendar';
    final today = dayKey(_clock());
    final changed = done && dayKey(day) != today ? _learnedOn[key] != today : _learnedOn.containsKey(key);
    if (!changed) return;
    if (done && dayKey(day) != today) {
      _learnedOn[key] = today;
    } else {
      _learnedOn.remove(key);
    }
    _persist();
  }

  // ── Time ──────────────────────────────────────────────────────────────────

  /// Adds engaged reading time to a book (`category:slug`), on [at]'s day.
  void addTime(String book, String title, Duration time, {DateTime? at}) {
    final seconds = time.inSeconds;
    if (seconds <= 0 || book.isEmpty) return;
    final day = dayKey(at ?? _clock());
    final m = _time.putIfAbsent(day, () => {});
    m[book] = (m[book] ?? 0) + seconds;
    final b = books[book];
    if (b == null || (title.isNotEmpty && b.title != title)) books[book] = (title: title.isNotEmpty ? title : (b?.title ?? ''), folded: b?.folded ?? 0);
    _persist();
    // Told after the current frame: time arrives as the reader is disposed or
    // hidden, mid-build, when listeners must not be asked to rebuild.
    if (_notifyQueued) return;
    _notifyQueued = true;
    scheduleMicrotask(() {
      _notifyQueued = false;
      if (!_disposed) notifyListeners();
    });
  }

  bool _notifyQueued = false;
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// Engaged seconds on [day].
  int secondsOn(DateTime day) => _time[dayKey(day)]?.values.fold<int>(0, (a, b) => a + b) ?? 0;

  /// Engaged seconds over the days [from, to], inclusive.
  int secondsBetween(DateTime from, DateTime to) {
    var n = 0;
    for (var d = dateOnly(from); !d.isAfter(dateOnly(to)); d = DateTime(d.year, d.month, d.day + 1)) {
      n += secondsOn(d);
    }
    return n;
  }

  /// Seconds per book over the days [from, to], inclusive; with [from] null,
  /// over all time (folded days included).
  Map<String, int> secondsByBook({DateTime? from, DateTime? to}) {
    final out = <String, int>{};
    final lo = from == null ? null : dateOnly(from), hi = to == null ? null : dateOnly(to);
    _time.forEach((day, m) {
      final d = DateTime.tryParse(day);
      if (d == null || (lo != null && d.isBefore(lo)) || (hi != null && d.isAfter(hi))) return;
      m.forEach((b, s) => out[b] = (out[b] ?? 0) + s);
    });
    if (from == null) {
      books.forEach((b, v) {
        if (v.folded > 0) out[b] = (out[b] ?? 0) + v.folded;
      });
    }
    return out;
  }

  String titleOf(String book) {
    final t = books[book]?.title ?? '';
    return t.isNotEmpty ? t : book.split(':').last;
  }
}
