import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter/services.dart' show rootBundle;
import 'package:hive_ce/hive.dart';

import '../core/learn_client.dart';
import '../core/learn_model.dart';
import '../core/learn_text.dart';
import '../core/storage.dart';
import 'session.dart';
import 'settings.dart';

/// How far a hidden word has been opened: nothing, its hint, its gloss.
enum Reveal { hint, gloss }

/// A word in the context it was met in, for the review deck. Local only:
/// it is the publisher's text, and it never leaves the device.
class LearnExample {
  const LearnExample({required this.tokens, required this.at, required this.gloss, this.hint = '', this.file = ''});

  /// A few tokens either side of the word, as printed.
  final List<String> tokens;

  /// The word's index in [tokens].
  final int at;
  final String gloss, hint, file;

  /// The example for word [index] of a phrase's [words]: up to four either side.
  static LearnExample of(List<LearnWord> words, int index, String file) {
    final start = (index - 4).clamp(0, words.length);
    final end = (index + 5).clamp(0, words.length);
    return LearnExample(
      tokens: [for (final w in words.sublist(start, end)) w.text],
      at: index - start,
      gloss: words[index].gloss,
      hint: words[index].hint,
      file: file,
    );
  }

  Map<String, Object> toJson() => {'s': tokens, 'a': at, 'g': gloss, if (hint.isNotEmpty) 'h': hint, if (file.isNotEmpty) 'f': file};

  static LearnExample? fromJson(Object? raw) {
    if (raw is! Map || raw['s'] is! List || raw['a'] is! int) return null;
    final tokens = [for (final t in raw['s'] as List) '$t'];
    final at = raw['a'] as int;
    if (at < 0 || at >= tokens.length) return null;
    return LearnExample(tokens: tokens, at: at, gloss: '${raw['g'] ?? ''}', hint: '${raw['h'] ?? ''}', file: '${raw['f'] ?? ''}');
  }
}

/// Where progress is kept. An interface so tests keep it in memory.
abstract class LearnStorage {
  Future<Map<String, dynamic>?> load();
  Future<void> save(Map<String, dynamic> data);
}

/// Progress in its own Hive box: thousands of entries are no burden there,
/// where in SharedPreferences every write would rewrite every setting.
class HiveLearnStorage implements LearnStorage {
  Box<String>? _box;

  Future<Box<String>> _open() async => _box ??= await Hive.openBox<String>('learn_progress');

  @override
  Future<Map<String, dynamic>?> load() async {
    final raw = (await _open()).get('v1');
    if (raw == null) return null;
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> save(Map<String, dynamic> data) async => (await _open()).put('v1', jsonEncode(data));
}

class MemoryLearnStorage implements LearnStorage {
  Map<String, dynamic>? data;
  @override
  Future<Map<String, dynamic>?> load() async => data;
  @override
  Future<void> save(Map<String, dynamic> value) async => data = jsonDecode(jsonEncode(value)) as Map<String, dynamic>;
}

/// The frequency bands, from the asset built by tool/build_learn_bands.dart.
Future<Map<String, int>> loadLearnBands() async {
  try {
    return parseLearnBands(await rootBundle.loadString('assets/data/learn_bands.json'));
  } catch (e) {
    debugPrint('OpenScroll: learn bands unavailable ($e)');
    return const {};
  }
}

Map<String, int> parseLearnBands(String json) {
  final decoded = jsonDecode(json);
  final bands = decoded is Map ? decoded['bands'] : null;
  if (bands is! List) return const {};
  return {
    for (final (n, band) in bands.indexed)
      if (band is List)
        for (final form in band) '$form': n + 1,
  };
}

/// What the reader has learned, how it is shown, and its sync.
///
/// Counting is per occurrence — one word, in one phrase, in one file — and
/// each occurrence counts once while the app runs. Not once per build: the list
/// lays a paragraph out again whenever it scrolls back into range, and a
/// reader who scrolled up to re-read a line would otherwise have "met" its
/// words a dozen times.
class LearnStore extends ChangeNotifier {
  LearnStore({required this.settings, LearnStorage? storage, int Function()? clock, Map<String, int> bands = const {}})
      : _storage = storage ?? HiveLearnStorage(),
        now = clock ?? (() => DateTime.now().millisecondsSinceEpoch) {
    book.bands = bands;
    _paramsSeen = _paramsKey();
    settings.addListener(_settingsChanged);
  }

  final Settings settings;
  final LearnStorage _storage;
  final int Function() now;

  final LearnBook book = LearnBook();

  /// Key → the word met in context, for the review deck.
  final Map<String, LearnExample> examples = {};

  // ── Sync state ──
  /// The account's epoch, as last agreed with the server (see progress.ts).
  int epoch = 0;

  /// The server's cursor: rows changed after it have not been pulled.
  int cursor = 0;

  /// The account this device last synced as (an opaque tag from the
  /// server); empty before the first sync and after unlinking. The epoch is
  /// only meaningful for that account: "start over" on a device that has
  /// never synced, or that synced as someone else, must not wipe this
  /// account's progress.
  String syncAccount = '';

  /// Keys changed here since they were last pushed.
  final Set<String> _dirty = {};
  bool _calibrationDirty = false;
  int lastSyncedAt = 0;
  String syncError = '';
  bool syncing = false;

  LearnParams get params => LearnParams(
        mechanic: settings.learnMechanic,
        hideAfter: settings.learnHideAfter.toDouble(),
        hideRate: settings.learnHideRate,
        lemmaWeight: settings.learnLemmaWeight,
      );

  Future<void> load() async {
    final data = await _storage.load();
    if (data == null) return;
    final entries = data['entries'];
    if (entries is Map) {
      for (final e in entries.entries) {
        if (e.value is Map) book.entries['${e.key}'] = LearnEntry.fromWire(e.value as Map);
      }
    }
    book.calibration = Calibration.fromJson(data['calibration']);
    final ex = data['examples'];
    if (ex is Map) {
      for (final e in ex.entries) {
        final example = LearnExample.fromJson(e.value);
        if (example != null) examples['${e.key}'] = example;
      }
    }
    epoch = data['epoch'] is int ? data['epoch'] as int : 0;
    cursor = data['cursor'] is int ? data['cursor'] as int : 0;
    syncAccount = data['account'] is String ? data['account'] as String : '';
    _dirty.addAll([for (final k in (data['dirty'] as List? ?? const [])) '$k']);
    _calibrationDirty = data['calibrationDirty'] == true;
    notifyListeners();
  }

  Map<String, dynamic> _snapshot() => {
        'entries': {for (final e in book.entries.entries) e.key: e.value.toWire(e.key)},
        'calibration': book.calibration.toJson(),
        'examples': {for (final e in examples.entries) e.key: e.value.toJson()},
        'epoch': epoch,
        'cursor': cursor,
        'account': syncAccount,
        'dirty': _dirty.toList(),
        'calibrationDirty': _calibrationDirty,
      };

  Timer? _saveTimer;

  /// Written a moment after it settles: drawing a paragraph books an exposure
  /// for every word in it, and serialising thousands of entries on each of
  /// those would spend the scroll's frame budget on JSON.
  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 1500), flush);
    onChanged?.call();
  }

  /// Called after a change worth syncing (the sync driver listens).
  VoidCallback? onChanged;

  Future<void> flush() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    await _storage.save(_snapshot());
  }

  // ── What is shown ─────────────────────────────────────────────────────────

  /// Occurrence → whether its gloss was hidden when the reader reached it.
  ///
  /// Decided once per sitting and then held: a word read once more crosses
  /// the threshold, and if every other word of the page were re-judged as
  /// that happened, glosses would vanish under the reader's eyes.
  final Map<String, bool> _decided = {};

  /// Occurrence → how far the reader opened it. Not persisted: it is where
  /// the eye is, not something the reader decided. By occurrence, so opening
  /// one instance of a common word does not open every other one.
  final Map<String, Reveal> revealed = {};

  /// Occurrences already counted, for the life of the app (see [endSitting]).
  final Set<String> _counted = {};

  /// Whether [word] at [occurrence] is drawn without its gloss.
  bool hiddenAt(String occurrence, LearnWord word) =>
      _decided[occurrence] ??= book.isHidden(word, params, now());

  /// Books what was just drawn. Called after the frame, never during a
  /// build: booking changes what is known, and the build must not depend on
  /// state it is itself writing.
  void noteDrawn(Iterable<(String occurrence, LearnWord word, List<LearnWord> phrase, int index, String file)> drawn) {
    var any = false;
    final p = params;
    final t = now();
    for (final (occurrence, word, phrase, index, file) in drawn) {
      if (!word.isWord || !_counted.add(occurrence)) continue;
      final hidden = hiddenAt(occurrence, word);
      book.noteExposure(word, p, t, hidden: hidden && revealed[occurrence] != Reveal.gloss);
      _markDirty(word);
      if (word.gloss.isNotEmpty) examples.putIfAbsent(word.key, () => LearnExample.of(phrase, index, file));
      any = true;
    }
    if (any) _scheduleSave();
  }

  /// One tap on a hidden word: its hint, then its gloss, then covered again.
  /// The gloss is what costs — a hint is the reader working it out with a
  /// nudge, which is the mode doing its job.
  void reveal(String occurrence, LearnWord word, {LearnExample? example}) {
    final current = revealed[occurrence];
    if (current == null) {
      if (word.hint.isNotEmpty) {
        revealed[occurrence] = Reveal.hint;
      } else {
        revealed[occurrence] = Reveal.gloss;
        _asked(word, example);
      }
    } else if (current == Reveal.hint) {
      revealed[occurrence] = Reveal.gloss;
      _asked(word, example);
    } else {
      // Put it back, so the reader can test themselves again.
      revealed.remove(occurrence);
    }
    notifyListeners();
  }

  void _asked(LearnWord word, LearnExample? example) {
    book.noteAsked(word, params, now());
    _markDirty(word);
    // The context they struggled in is the one worth reviewing.
    if (example != null) examples[word.key] = example;
    _scheduleSave();
  }

  void _markDirty(LearnWord word) {
    _dirty.add('f:${word.form}');
    if (word.lemma.isNotEmpty) _dirty.add('l:${word.lemma}');
  }

  /// Forgets this sitting's decisions and reveals, on leaving the reader.
  ///
  /// Silent: it is called from a page's dispose, when the tree is locked and
  /// a notification would be an error — and nothing on screen needs it.
  /// The occurrences already counted are kept for the life of the app, as
  /// the web app kept them for the life of the tab: opening the same daf five
  /// times in an evening is not reading its words five times.
  void endSitting() {
    _decided.clear();
    revealed.clear();
  }

  String _paramsKey() {
    final p = params;
    return '${p.mechanic.name}|${p.hideAfter}|${p.hideRate}|${p.lemmaWeight}';
  }

  late String _paramsSeen;
  void _settingsChanged() {
    final key = _paramsKey();
    if (key == _paramsSeen) return;
    _paramsSeen = key;
    _decided.clear();
    notifyListeners();
  }

  // ── Review deck ───────────────────────────────────────────────────────────

  List<String> reviewKeys({int limit = 40}) => book.struggling(params, examples.containsKey, now(), limit: limit);

  /// The word a review card is about, as the model saw it.
  LearnWord wordFor(String key) {
    final example = examples[key]!;
    final text = example.tokens[example.at];
    return LearnWord(
      text: text,
      form: wordForm(text),
      lemma: key.startsWith('l:') ? key.substring(2) : '',
      gloss: example.gloss,
      hint: example.hint,
    );
  }

  void answerCard(String key, {required bool knew}) {
    final word = wordFor(key);
    if (knew) {
      book.noteRecalled(word, params, now());
    } else {
      book.noteAsked(word, params, now());
    }
    _markDirty(word);
    _scheduleSave();
    notifyListeners();
  }

  // ── Calibration ───────────────────────────────────────────────────────────

  void calibrate(Calibration calibration) {
    book.calibration = calibration;
    _calibrationDirty = true;
    _decided.clear();
    _scheduleSave();
    notifyListeners();
  }

  /// Every word unknown again — here, and (by the epoch) on every device.
  void resetProgress() {
    book.entries.clear();
    book.calibration = Calibration.none;
    examples.clear();
    _dirty.clear();
    epoch++;
    cursor = 0;
    _calibrationDirty = false;
    _decided.clear();
    revealed.clear();
    _counted.clear();
    _scheduleSave();
    notifyListeners();
  }

  (int, int) get progress => book.progress(params);

  // ── Sync ──────────────────────────────────────────────────────────────────

  bool get hasUnsynced => _dirty.isNotEmpty || _calibrationDirty;

  /// The account was unlinked: the next sync starts afresh with whichever
  /// account is linked then. Progress stays; it is this device's.
  void forgetAccount() {
    if (syncAccount.isEmpty) return;
    syncAccount = '';
    cursor = 0;
    // Everything here goes up to the next account as if new.
    _dirty.addAll(book.entries.keys);
    _calibrationDirty = !book.calibration.isEmpty;
    _scheduleSave();
  }

  /// One sync: pushes what changed here (in pieces the server takes), pulls
  /// what changed elsewhere, merges. Local first: a failure leaves the
  /// device's progress exactly as it was, still dirty for next time.
  Future<void> sync(LearnClient client, String token) async {
    if (syncing) return;
    syncing = true;
    syncError = '';
    notifyListeners();
    try {
      var more = true;
      var rounds = 0;
      while (more && rounds++ < 50) {
        final keys = _dirty.take(LearnLimits.entriesPerPush).toList();
        final reply = await client.syncProgress(token, {
          'epoch': epoch,
          'account': syncAccount,
          // Not yet synced as anyone: have the server ask ArtScroll afresh
          // rather than trust a cached answer from before a relink.
          if (syncAccount.isEmpty) 'fresh': true,
          'since': cursor,
          'entries': [for (final k in keys) ?book.entries[k]?.toWire(k)],
          if (_calibrationDirty) 'calib': {'t': book.calibration.taken, 'data': jsonEncode(book.calibration.toJson())},
        });
        more = _absorb(reply, keys) || _dirty.isNotEmpty;
      }
      lastSyncedAt = now();
      await flush();
    } on LearnUnavailable catch (e) {
      syncError = e.message;
    } on LearnFailed catch (e) {
      syncError = e.message;
    } catch (e) {
      syncError = '$e';
    } finally {
      syncing = false;
      notifyListeners();
    }
  }

  /// Takes in one sync reply; true when the server has more to send.
  bool _absorb(Map<String, dynamic> reply, List<String> pushed) {
    final serverEpoch = reply['epoch'] is int ? reply['epoch'] as int : epoch;
    if (reply['reset'] == true) {
      // Another device started over: what is here is from before.
      book.entries.clear();
      examples.clear();
      _dirty.clear();
      book.calibration = Calibration.none;
      _calibrationDirty = false;
      _decided.clear();
    } else {
      _dirty.removeAll(pushed);
      _calibrationDirty = false;
    }
    epoch = serverEpoch;
    final incoming = <String, LearnEntry>{
      for (final e in (reply['entries'] as List? ?? const []))
        if (e is Map && e['k'] is String) e['k'] as String: LearnEntry.fromWire(e),
    };
    if (book.mergeAll(incoming).isNotEmpty) _decided.clear();
    final calib = reply['calib'];
    if (calib is Map && calib['data'] is String) {
      try {
        final theirs = Calibration.fromJson(jsonDecode(calib['data'] as String));
        if (theirs.taken > book.calibration.taken) book.calibration = theirs;
      } catch (_) {}
    }
    if (reply['cursor'] is int) cursor = reply['cursor'] as int;
    if (reply['account'] is String) syncAccount = reply['account'] as String;
    return reply['more'] == true;
  }

  @override
  void dispose() {
    settings.removeListener(_settingsChanged);
    _saveTimer?.cancel();
    super.dispose();
  }
}

/// The analysis of a section (or a Vilna page), however it was obtained.
class SectionAnalysis {
  SectionAnalysis(this.words, {this.complete = true});

  /// Phrase id → its words, glossed where the model answered.
  final Map<String, List<LearnWord>> words;

  /// Every phrase asked about came back. An incomplete analysis is shown for
  /// what it has, and the rest is asked for again after the backoff.
  bool complete;
}

final _stamps = Expando<String>();

/// Section analyses: memoised for the session, kept on the device (so Learn
/// mode reads offline after the first time), and asked for once.
///
/// Separate from the render on purpose: the analysis is a network round trip
/// the render queue must not wait on, and a section is drawn again on every
/// mode change and every scroll back into range, which this is memoised
/// against and the render is not.
class LearnAnalyses extends ChangeNotifier {
  LearnAnalyses({required this.store, required this.client, int Function()? clock})
      : _now = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  final ContentStore? store;
  final int Function() _now;

  /// Replaced when the server address changes.
  LearnClient Function() client;

  final Map<String, SectionAnalysis> _memory = {};
  final Set<String> _pending = {};
  final Map<String, int> _failedUntil = {};

  /// Set while the endpoint is missing or misconfigured; cleared by a success.
  String unavailable = '';
  int _unavailableUntil = 0;

  /// The last failure that was not the endpoint's absence — a rate limit, a
  /// model that did not answer — so the page can say why it has no glosses
  /// rather than look like a page of words already learned.
  String failed = '';

  /// How long a failure stands before it is tried again: long enough that a
  /// reader scrolling a volume does not re-ask on every section, short
  /// enough that fixing the server and coming back works without a restart.
  static const retryAfter = Duration(seconds: 30);

  int get pending => _pending.length;

  // ── Where the reader is ───────────────────────────────────────────────────

  /// For each phrase drawn now, by section key: how far it is from the
  /// middle of the screen, from each widget drawing it.
  final Map<String, Map<String, Map<Object, double Function()>>> _places = {};

  /// [owner] draws [ids] of [key]'s section, [distance] away from the
  /// middle of the screen. What is sent next is what is nearest (see
  /// [LearnClient.analyse]'s rank): the phrase being read is glossed first,
  /// not the top of the section.
  void place(String key, Iterable<String> ids, Object owner, double Function() distance) {
    final section = _places[key] ??= {};
    for (final id in ids) {
      (section[id] ??= {})[owner] = distance;
    }
  }

  void unplace(String key, Iterable<String> ids, Object owner) {
    final section = _places[key];
    if (section == null) return;
    for (final id in ids) {
      final owners = section[id];
      owners?.remove(owner);
      if (owners != null && owners.isEmpty) section.remove(id);
    }
    if (section.isEmpty) _places.remove(key);
  }

  double _rank(String key, String id) {
    var best = double.infinity;
    for (final d in _places[key]?[id]?.values ?? const <double Function()>[]) {
      final v = d();
      if (v < best) best = v;
    }
    return best;
  }

  // ── Progress ──────────────────────────────────────────────────────────────

  /// While [key]'s [segments] are being analysed: how many of them are in,
  /// of how many. Null when nothing is on its way (all in, or failed).
  (int, int)? progress(String key, List<LearnSegment> segments) {
    final stamp = _stamps[segments];
    if (stamp == null || !_pending.contains(stamp)) return null;
    final held = _memory[stamp]?.words;
    final done = held == null ? 0 : segments.where((s) => held.containsKey(s.id)).length;
    return (done, segments.length);
  }

  /// Whether phrase [id] of [key]'s [segments] is still on its way.
  bool waitingFor(String key, List<LearnSegment> segments, String id) {
    final stamp = _stamps[segments];
    if (stamp == null || !_pending.contains(stamp)) return false;
    return !(_memory[stamp]?.words.containsKey(id) ?? false);
  }

  /// Forgets the backoffs: turning the mode on is a deliberate act, often the
  /// one straight after fixing whatever was wrong.
  void retry() {
    _failedUntil.clear();
    _unavailableUntil = 0;
    unavailable = '';
    failed = '';
    notifyListeners();
  }

  /// The analysis of [key]'s [segments] as far as there is one (possibly
  /// incomplete); null when there is none yet. What is missing is fetched,
  /// and listeners hear when it lands.
  ///
  /// [segments] should be the same list object each time for the same
  /// section (sectionSegments memoises it): its digest is kept on it, so a
  /// rebuild — a pinch frame on the daf — does not hash the section again.
  SectionAnalysis? of(String key, List<LearnSegment> segments) {
    if (segments.isEmpty) return SectionAnalysis(const {});
    final stamp = _stamps[segments] ??= '$key:${learnDigest([for (final s in segments) (s.id, s.tokens, s.english)])}';
    final held = _memory[stamp];
    if (held != null && held.complete) return held;
    final t = _now();
    if (_pending.contains(stamp) || t < _unavailableUntil || t < (_failedUntil[stamp] ?? 0)) return held;
    final missing = held == null ? segments : [for (final s in segments) if (!held.words.containsKey(s.id)) s];
    _pending.add(stamp);
    // Heard only when it lands: this is called from build, which must not
    // be answered with a notification.
    _fetch(key, stamp, segments, missing, firstTime: held == null).whenComplete(() {
      _pending.remove(stamp);
      notifyListeners();
    });
    return held;
  }

  Future<void> _fetch(String key, String stamp, List<LearnSegment> all, List<LearnSegment> missing, {required bool firstTime}) async {
    final tokensById = {for (final s in all) s.id: s.tokens};
    final cacheKey = 'learn:$stamp';
    try {
      if (firstTime) {
        final saved = await store?.loadDerived(cacheKey);
        if (saved is Map) {
          final words = {
            for (final e in saved.entries)
              if (tokensById['${e.key}'] case final tokens?) '${e.key}': restoreWords(tokens, e.value),
          };
          _memory[stamp] = SectionAnalysis(words);
          return;
        }
      }
      // Each request's phrases are drawn as they land; the section is
      // complete (and saved) only once every one is in.
      void merge(Map<String, List<Annotation>?> answered) {
        final words = <String, List<LearnWord>>{
          for (final e in answered.entries)
            if (e.value != null && tokensById[e.key] != null) e.key: mergeWords(tokensById[e.key]!, e.value!),
        };
        if (words.isEmpty) return;
        (_memory[stamp] ??= SectionAnalysis({}, complete: false)).words.addAll(words);
        failed = '';
        notifyListeners();
      }

      final answer = await client().analyse(missing, onPartial: merge, rank: (id) => _rank(key, id));
      final words = <String, List<LearnWord>>{
        for (final e in answer.entries)
          if (e.value != null && tokensById[e.key] != null) e.key: mergeWords(tokensById[e.key]!, e.value!),
      };
      if (words.isEmpty) throw const LearnFailed('the model did not answer');
      unavailable = '';
      failed = '';
      final analysis = _memory[stamp] ??= SectionAnalysis({}, complete: false);
      analysis.words.addAll(words);
      analysis.complete = all.every((s) => analysis.words.containsKey(s.id));
      if (analysis.complete) {
        // Kept only when complete, so a section the model half-failed is
        // asked again next time rather than read half-glossed for good.
        await store?.saveDerived(cacheKey, {for (final e in analysis.words.entries) e.key: [for (final w in e.value) w.toJson()]});
      } else {
        _failedUntil[stamp] = _now() + retryAfter.inMilliseconds;
      }
    } on LearnUnavailable catch (e) {
      unavailable = e.message;
      _unavailableUntil = _now() + retryAfter.inMilliseconds;
    } catch (e) {
      debugPrint('OpenScroll: learn analysis failed ($e)');
      failed = e is LearnFailed ? e.message : '$e';
      _failedUntil[stamp] = _now() + retryAfter.inMilliseconds;
    }
  }
}

/// When Learn progress syncs: on becoming linked and online, on resume, and
/// a little while after it changes — never in a reader's way, and never
/// unless the reader has it switched on and an account is linked.
class LearnSyncDriver {
  LearnSyncDriver({required this.store, required this.session, required this.settings, required this.client}) {
    session.addListener(_onSession);
    _lifecycle = AppLifecycleListener(onResume: syncNow);
    store.onChanged = () => syncSoon();
    _onSession();
  }

  final LearnStore store;
  final Session session;
  final Settings settings;
  final LearnClient Function() client;
  late final AppLifecycleListener _lifecycle;
  bool _wasReady = false;

  bool get canSync => settings.learnSync && session.linked && session.state == SessionState.ready && session.api.token.isNotEmpty;

  void _onSession() {
    if (!session.linked) store.forgetAccount();
    final ready = canSync;
    if (ready && !_wasReady) syncNow();
    _wasReady = ready;
  }

  Timer? _soon;

  /// Reading books exposures constantly; a minute's grace sends them up in
  /// one go rather than one request per paragraph.
  void syncSoon() {
    if (_soon?.isActive ?? false) return;
    _soon = Timer(const Duration(minutes: 1), syncNow);
  }

  Future<void> syncNow() async {
    _soon?.cancel();
    if (!canSync) return;
    await store.sync(client(), session.api.token);
  }

  void dispose() {
    _soon?.cancel();
    session.removeListener(_onSession);
    _lifecycle.dispose();
  }
}
