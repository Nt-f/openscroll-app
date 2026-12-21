import 'dart:math' as math;

import 'learn_text.dart';

/// Learn mode's arithmetic: what is known about a reader's words, how that
/// evidence merges across devices, and the decision this whole mode turns on
/// — whether a word still gets its gloss.
///
/// Pure: no Flutter, no storage, and the clock is passed in, so every rule
/// here is tested with a fake one (test/learn_test.dart).

/// Days, in milliseconds.
const _day = 24 * 60 * 60 * 1000;

/// What is known about one key (`f:<form>` or `l:<lemma>`).
///
/// Shaped by sync. [seen] and [asked] only ever grow, so two devices merge
/// them by max and the order they sync in cannot matter; a word's strength
/// is derived from them ([strengthOf]) rather than stored, which is what
/// keeps a penalty for asking from being undone by the other device's larger
/// count. [interval] and [due] are the spaced-repetition schedule and merge
/// by latest write ([changed]).
class LearnEntry {
  LearnEntry({this.seen = 0, this.asked = 0, this.interval = 0, this.due = 0, this.last = 0, this.changed = 0});

  /// Occurrences read. Each one counts once ever (see LearnProgress.noteExposure).
  int seen;

  /// Times the reader asked for the translation.
  int asked;

  /// Spaced repetition: days the word is expected to stay known; 0 while it
  /// is still being learned (glossed).
  double interval;

  /// When it is next due for review, ms since the epoch.
  int due;

  /// Last time it was met, ms.
  int last;

  /// When [interval] / [due] last changed, ms: what "latest write" means.
  int changed;

  LearnEntry copy() => LearnEntry(seen: seen, asked: asked, interval: interval, due: due, last: last, changed: changed);

  /// Counters by max, schedule by latest write — exactly as the server's
  /// upsert does it (deploy/cloudflare/src/learn/progress.ts).
  static LearnEntry merge(LearnEntry a, LearnEntry b) {
    final newer = b.changed > a.changed ? b : a;
    return LearnEntry(
      seen: math.max(a.seen, b.seen),
      asked: math.max(a.asked, b.asked),
      interval: newer.interval,
      due: newer.due,
      last: math.max(a.last, b.last),
      changed: math.max(a.changed, b.changed),
    );
  }

  bool sameAs(LearnEntry o) =>
      seen == o.seen && asked == o.asked && interval == o.interval && due == o.due && last == o.last && changed == o.changed;

  Map<String, Object> toWire(String key) => {'k': key, 'seen': seen, 'asked': asked, 'ivl': interval, 'due': due, 'last': last, 't': changed};

  static LearnEntry fromWire(Map raw) {
    int i(Object? v) => v is num && v.isFinite ? v.toInt() : 0;
    return LearnEntry(
      seen: i(raw['seen']),
      asked: i(raw['asked']),
      interval: raw['ivl'] is num ? (raw['ivl'] as num).toDouble() : 0,
      due: i(raw['due']),
      last: i(raw['last']),
      changed: i(raw['t']),
    );
  }
}

/// How the mode decides a word is learned. Chosen in Settings.
enum LearnMechanic {
  /// Readings counted against a threshold (the web app's model).
  count,

  /// A per-word interval that grows on success and resets on asking.
  spaced,
}

/// The dials, from Settings.
class LearnParams {
  const LearnParams({
    this.mechanic = LearnMechanic.count,
    this.hideAfter = 5,
    this.hideRate = 0.5,
    this.lemmaWeight = 0.5,
    this.growth = 2.5,
  });

  final LearnMechanic mechanic;

  /// Readings before a word is eligible to lose its gloss (both mechanics:
  /// under spaced repetition, the readings before it is first scheduled).
  final double hideAfter;

  /// Count mechanic: what share of eligible words go, per further reading.
  final double hideRate;

  /// Credit for reading another form of the same lemma, 0–1.
  final double lemmaWeight;

  /// Spaced repetition: how much an interval grows on a successful review.
  final double growth;
}

/// Asking for a translation costs this many readings. Two, so one slip is
/// repaired by two clean readings and not twenty — and without it, a word
/// past the threshold would never be offered its gloss again.
const missPenalty = 2;

/// Under spaced repetition, a word unseen for this many intervals past its
/// due date has decayed: its gloss comes back (unless a band floor holds it).
const decayIntervals = 1.0;

/// A word whose band floor is given up after this many asks: the reader has
/// shown it is not, after all, a word they know.
const floorLostAfterAsks = 2;

/// Frequency bands, 1 (the commonest words) to [bandCount]. A word not in the
/// table is in the last band.
const bandCount = 5;

/// What calibration found, per band.
class Calibration {
  const Calibration({this.known = const {}, this.taken = 0});

  /// Band → share of its sample the reader marked as known (0–1).
  final Map<int, double> known;

  /// When it was taken, ms; 0 for never. Last write wins across devices.
  final int taken;

  static const none = Calibration();

  /// A band counts as known — its words get a floor — when the reader knew
  /// at least this share of its sample.
  static const floorShare = 0.8;

  bool get isEmpty => taken == 0;

  /// Bands whose words keep no gloss and never get it back by decay.
  Set<int> get floorBands => {for (final e in known.entries) if (e.value >= floorShare) e.key};

  /// Readings credited to a word of [band] before it has been read at all:
  /// the reader's own estimate of how well they know that band, as a share
  /// of the threshold. A band known in full starts at the threshold.
  double startStrength(int band, double hideAfter) => (known[band] ?? 0) * hideAfter;

  Map<String, Object> toJson() => {'known': {for (final e in known.entries) '${e.key}': e.value}, 't': taken};

  static Calibration fromJson(Object? raw) {
    if (raw is! Map) return none;
    final known = <int, double>{};
    final k = raw['known'];
    if (k is Map) {
      for (final e in k.entries) {
        final band = int.tryParse('${e.key}');
        if (band != null && band >= 1 && band <= bandCount && e.value is num) known[band] = (e.value as num).toDouble().clamp(0, 1);
      }
    }
    return Calibration(known: known, taken: raw['t'] is int ? raw['t'] as int : 0);
  }

  /// From the reader's answers: band → (known, shown).
  static Calibration fromAnswers(Map<int, (int, int)> answers, int now) => Calibration(
        known: {for (final e in answers.entries) if (e.value.$2 > 0) e.key: e.value.$1 / e.value.$2},
        taken: now,
      );
}

/// The frequency band of a word: the better of its form's and its lemma's
/// (a rare inflection of a common root is still a word of a common root).
int bandOf(LearnWord word, Map<String, int> bands) {
  var band = bands[word.form] ?? bandCount;
  if (word.lemma.isNotEmpty) band = math.min(band, bands[word.lemma] ?? bandCount);
  return band;
}

/// Everything known about a reader's words, and the decisions made from it.
class LearnBook {
  LearnBook({Map<String, LearnEntry>? entries, this.calibration = Calibration.none, this.bands = const {}})
      : entries = entries ?? {};

  final Map<String, LearnEntry> entries;
  Calibration calibration;

  /// Bare-letter form → frequency band (assets/data/learn_bands.json).
  Map<String, int> bands;

  LearnEntry? _get(String key) => entries[key];
  LearnEntry _touch(String key) => entries.putIfAbsent(key, LearnEntry.new);

  /// Evidence that a word is known: its own readings, plus [lemmaWeight] of
  /// those of the other forms of its root, less [missPenalty] per ask, plus
  /// the start its band was given by calibration.
  ///
  /// Reading וַיֹּאמֶר is real evidence about אָמַר and not the same evidence
  /// as reading אָמַר itself — the prefixes and the vowels are most of what
  /// is hard — which is why the share is the reader's to set.
  double strengthOf(LearnWord word, LearnParams p) {
    if (!word.isWord) return 0;
    int net(LearnEntry? e) => e == null ? 0 : e.seen - missPenalty * e.asked;
    final exact = net(_get('f:${word.form}'));
    var strength = exact.toDouble();
    if (word.lemma.isNotEmpty) {
      // The lemma's tally includes this form's own readings: credit only the
      // other forms', at the reader's share.
      strength += p.lemmaWeight * math.max(0, net(_get('l:${word.lemma}')) - exact);
    }
    return strength + calibration.startStrength(bandOf(word, bands), p.hideAfter);
  }

  /// Whether a band floor holds this word: its band is one the reader knows
  /// and they have not shown otherwise by asking.
  bool hasFloor(LearnWord word) {
    if (!word.isWord || !calibration.floorBands.contains(bandOf(word, bands))) return false;
    final asked = math.max(_get('f:${word.form}')?.asked ?? 0, _get(word.key)?.asked ?? 0);
    return asked < floorLostAfterAsks;
  }

  /// Whether this word's gloss is covered. The question the mode exists to
  /// answer; asked before an exposure is booked, so a word is judged on what
  /// was known when the reader reached it.
  bool isHidden(LearnWord word, LearnParams p, int now) {
    if (!word.isWord || word.gloss.isEmpty) return false;
    if (hasFloor(word)) return true;
    switch (p.mechanic) {
      case LearnMechanic.count:
        // Two dials doing different jobs. hideAfter is when a word becomes
        // eligible; hideRate is how fast eligible words actually go. At 1
        // they all go at once and a page that read comfortably yesterday is
        // bare today; lower, only that share goes at the threshold and the
        // rest follow as they are met again, so a page thins out gradually.
        final over = strengthOf(word, p) - p.hideAfter;
        if (over < 0) return false;
        final share = math.min(1.0, p.hideRate * (1 + over));
        return spread(word.lemma.isNotEmpty ? word.lemma : word.form) < share;
      case LearnMechanic.spaced:
        final e = _get(word.key);
        if (e == null || e.interval <= 0) return false;
        // Decayed: unseen for long past its due date, so the gloss returns.
        return !_decayed(e, now);
    }
  }

  /// Books one reading of [word]; [hidden] is what [isHidden] said when it was
  /// drawn. Callers count each occurrence once ever (LearnProgress does).
  void noteExposure(LearnWord word, LearnParams p, int now, {required bool hidden}) {
    if (!word.isWord) return;
    _count(word, now);
    if (p.mechanic != LearnMechanic.spaced) return;

    final e = _touch(word.key);
    if (e.interval <= 0) {
      // Still being learned: it is scheduled once it has been read enough.
      if (strengthOf(word, p) >= p.hideAfter) _schedule(e, 1, now);
      return;
    }
    if (hidden) {
      // Read without its gloss and not asked about: a successful review —
      // but only once it is due. Thirty sightings on one page are one
      // review, not thirty, or an interval would reach years in a sitting.
      if (now >= e.due) _schedule(e, e.interval * p.growth, now);
    } else if (_decayed(e, now)) {
      // Its gloss was back because it had decayed: this reading is a
      // refresher. Shorter than before, and hidden again from the next one.
      _schedule(e, math.max(1, e.interval / 2), now);
    }
    // Shown for any other reason — a word with no gloss to hide (a bare
    // particle), or one the reader opened (already booked as asked) — says
    // nothing about the schedule.
  }

  bool _decayed(LearnEntry e, int now) => now >= e.due + (decayIntervals * e.interval * _day).round();

  /// One more reading of [word]: the counters only.
  void _count(LearnWord word, int now) {
    _touch('f:${word.form}')
      ..seen += 1
      ..last = now;
    if (word.lemma.isNotEmpty) {
      _touch('l:${word.lemma}')
        ..seen += 1
        ..last = now;
    }
  }

  /// The reader asked for the translation: evidence against knowing it.
  /// Under spaced repetition the schedule starts again from nothing.
  void noteAsked(LearnWord word, LearnParams p, int now) {
    if (!word.isWord) return;
    _touch('f:${word.form}').asked += 1;
    if (word.lemma.isNotEmpty) _touch('l:${word.lemma}').asked += 1;
    final e = _touch(word.key);
    e
      ..interval = 0
      ..due = 0
      ..changed = now;
  }

  /// A flashcard answered "knew it": a review, due or not (the reader chose
  /// to be tested). Counts as a reading too.
  void noteRecalled(LearnWord word, LearnParams p, int now) {
    if (!word.isWord) return;
    _count(word, now);
    if (p.mechanic != LearnMechanic.spaced) return;
    final e = _touch(word.key);
    if (e.interval > 0) {
      _schedule(e, e.interval * p.growth, now);
    } else if (strengthOf(word, p) >= p.hideAfter) {
      _schedule(e, 1, now);
    }
  }

  void _schedule(LearnEntry e, double days, int now) {
    e
      ..interval = days
      ..due = now + (days * _day).round()
      ..changed = now;
  }

  /// Merges another device's entries in; returns the keys whose values changed.
  Set<String> mergeAll(Map<String, LearnEntry> incoming) {
    final changed = <String>{};
    for (final MapEntry(:key, :value) in incoming.entries) {
      final mine = entries[key];
      final merged = mine == null ? value.copy() : LearnEntry.merge(mine, value);
      if (mine == null || !merged.sameAs(mine)) {
        entries[key] = merged;
        changed.add(key);
      }
    }
    return changed;
  }

  /// Words the reader struggles with, worst first: most asked, then weakest.
  /// Only keys with something to show ([hasExample]), and only while they
  /// are still a struggle: a word asked about once and read cleanly since is
  /// known again, and leaves the deck — or a single slip would keep it at the
  /// top for good.
  List<String> struggling(LearnParams p, bool Function(String key) hasExample, int now, {int limit = 40}) {
    final scored = <(String, int, int)>[];
    for (final MapEntry(:key, :value) in entries.entries) {
      if (!hasExample(key)) continue;
      final net = value.seen - missPenalty * value.asked;
      if (value.asked == 0 && value.seen < 2) continue;
      final known = switch (p.mechanic) {
        LearnMechanic.count => net >= p.hideAfter,
        // Scheduled and not yet due: it is being remembered.
        LearnMechanic.spaced => value.interval > 0 && now < value.due,
      };
      if (known) continue;
      scored.add((key, value.asked, net));
    }
    scored.sort((a, b) => a.$2 != b.$2 ? b.$2.compareTo(a.$2) : a.$3.compareTo(b.$3));
    return [for (final s in scored.take(limit)) s.$1];
  }

  /// Distinct forms met, and how many of those are past the threshold.
  (int met, int known) progress(LearnParams p) {
    var met = 0, known = 0;
    for (final MapEntry(:key, :value) in entries.entries) {
      if (!key.startsWith('f:')) continue;
      met++;
      if (value.seen - missPenalty * value.asked >= p.hideAfter) known++;
    }
    return (met, known);
  }
}
