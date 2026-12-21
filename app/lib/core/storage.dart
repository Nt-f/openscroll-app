import 'dart:async';
import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:hive_ce/hive.dart';

import 'api.dart';
import 'updates.dart';

/// The server answered, but with nothing in it.
///
/// Stored, an empty file is worse than a missing one: it reads as "cached"
/// forever and renders as a blank page with no error.
class BlankContentError implements Exception {
  BlankContentError(this.key);
  final String key;
  @override
  String toString() => 'Empty content for "$key"';
}

class DownloadProgress {
  DownloadProgress({
    this.phase = 'toc',
    this.tocDone = 0,
    this.tocTotal = 0,
    this.filesDone = 0,
    this.filesTotal = 0,
    this.failed = 0,
    this.extrasDone = 0,
    this.extrasTotal = 0,
  });

  /// 'toc', then 'files', then 'extras': the diagrams and cited passages
  /// fetched once the volume itself is here (core/extras.dart).
  String phase;
  int tocDone, tocTotal, filesDone, filesTotal, failed;
  int extrasDone, extrasTotal;

  double get ratio {
    if (phase == 'toc') return tocTotal == 0 ? 0 : 0.05 * tocDone / tocTotal;
    if (phase == 'files') return filesTotal == 0 ? 0.92 : 0.05 + 0.87 * filesDone / filesTotal;
    // While the volume's pages are still being read for what they cite,
    // there is no total yet: the bar holds where the files left it.
    return extrasTotal == 0 ? 0.92 : 0.92 + 0.08 * extrasDone / extrasTotal;
  }
}

/// How a file fetched beside a volume's own contents is stored.
enum StoreAs {
  /// Arrived by reading (or the prefetch, which reads ahead): kept from
  /// reading, and may complete its volume.
  reading,

  /// Part of a volume being downloaded: what the download marks.
  download,

  /// Fetched for another volume's sake — a page that volume cites. Kept
  /// from reading under its own volume, but never completes it: having
  /// downloaded one book must not mark a second downloaded behind the
  /// reader's back.
  aside,
}

class DownloadResult {
  DownloadResult({
    required this.completed,
    required this.incomplete,
    required this.failedFiles,
    required this.stopped,
  });
  final List<String> completed;
  final List<String> incomplete;
  final List<String> failedFiles;
  final bool stopped;
  bool get ok => incomplete.isEmpty && !stopped;
}

enum FileState { absent, stale, fresh }

/// What of one volume is on this device: how many of the files its
/// contents name are stored, and how many bytes they take.
///
/// A volume is *downloaded* when the reader asked for all of it (or every
/// file arrived by reading, which is the same thing; see
/// [ContentStore.presence]). Anything less is *kept from reading*: pages
/// opened once and stored so they open again without a connection.
@immutable
class VolumePresence {
  const VolumePresence({required this.sku, this.files = 0, this.stored = 0, this.bytes = 0, this.downloaded = false});
  final String sku;

  /// Files the volume's contents name, and how many of them are stored.
  final int files, stored;
  final int bytes;
  final bool downloaded;

  bool get any => stored > 0;
  double get fraction => files == 0 ? (downloaded ? 1 : 0) : (stored / files).clamp(0.0, 1.0);

  /// The share of the volume on the device because it was downloaded, and
  /// the share kept from reading. One of the two is always zero.
  double get downloadedFraction => downloaded ? fraction : 0;
  double get keptFraction => downloaded ? 0 : fraction;
}

/// The device's storage split the way the Offline page shows it.
@immutable
class StorageTotals {
  const StorageTotals({this.total = 0, this.downloaded = 0});
  final int total;

  /// Downloaded volumes, their contents, and the search indexes built from
  /// them: everything the reading limit never touches.
  final int downloaded;
  int get kept => total - downloaded;
}

/// The offline library.
///
/// Every file the API serves — a volume's contents, its XML sections, its
/// PDFs and diagrams — is stored here deflate-compressed under its own name,
/// with the time it was fetched. Entries older than [ttl] are refreshed when
/// online and served stale when not, so a downloaded volume reads on a plane.
///
/// A page opened while reading is stored the same way as a downloaded one,
/// so it opens again without a connection. To say how much of each volume is
/// here without reading any of it, the store keeps an index beside the files:
/// each file's size and when it was last read, and each volume's file list
/// (from its stored contents). From those, [presence] and [totals] are
/// arithmetic, and [evict] can let go of the pages read longest ago when the
/// reader sets a limit — never a downloaded volume's.
///
/// Backed by Hive, which is IndexedDB on the web and a log-structured file
/// natively; the files box is lazy, so only the keys live in memory.
class ContentStore {
  ContentStore._(this._files, this._meta, this._index, [Uint8List? key]) : _cipher = key == null ? null : HiveAesCipher(key) {
    _loadTocs();
    indexed = _reconcile();
    // After the index, which reads the same entries.
    sealed = indexed.then((_) => _sealAll());
  }

  /// Encrypts what is stored (see [_pack]); null when no key could be had,
  /// and then nothing new is encrypted (see ContentKey).
  final HiveAesCipher? _cipher;

  /// Done when every entry stored before encryption is encrypted.
  late final Future<void> sealed;

  static const ttl = Duration(days: 30);
  static const _fileConcurrency = 6;

  /// Volumes whose contents are fetched at once, before their files.
  static const _tocConcurrency = 4;

  /// Batches in flight at once on the web (each carrying several files).
  static const _batchLanes = 3;

  /// How old a file's last-read time may get before a read rewrites it.
  /// Eviction only asks which page was read longest ago, so an hour is close
  /// enough, and turning a page does not write the index every time.
  static const _touchEvery = Duration(hours: 1);

  /// Pages opened while [keepReading] is off are held in memory for the
  /// session instead, up to this many bytes, oldest first out.
  static const _transientLimit = 64 << 20;

  final LazyBox<Uint8List> _files;
  final Box<dynamic> _meta;

  /// Per stored file: `[stored bytes, fetched at, last read at]`, and a
  /// fourth, the server's `date_modified` for the copy stored, when it is
  /// known (files stored before it was kept have three; see
  /// core/updates.dart for how those are judged). Kept in its own
  /// (non-lazy, so in-memory) box: sizes are needed for every file at once,
  /// and reading them off the blobs would read the whole library.
  final Box<dynamic> _index;

  /// Whether the last network call failed — a cheap stand-in for
  /// `navigator.onLine`, which has no equivalent on every platform.
  bool offline = false;

  /// Whether pages opened while reading are stored (see Settings). When off
  /// they are still used for the session, from memory, but never written:
  /// "not kept" should mean not on the disk.
  bool keepReading = true;

  /// Bytes of pages kept from reading allowed before the oldest-read go;
  /// 0 is no limit.
  int readingLimit = 0;

  /// Bumped, a little after the fact and coalesced, whenever what is stored
  /// changes: the Offline page and the book page listen.
  final ValueNotifier<int> changes = ValueNotifier(0);

  /// Completes when the index has caught up with the files: at once, except
  /// on the first launch after an update, when existing files are measured.
  late final Future<void> indexed;

  /// Each volume's files, from its stored contents, and the reverse.
  final Map<String, List<String>> _tocs = {};
  final Map<String, Set<String>> _owners = {};

  final Map<String, Uint8List> _transient = {};
  int _transientBytes = 0;

  /// Downloads writing right now. Their volumes are marked downloaded only
  /// at the end, so until then their files look like reading's: eviction
  /// waits, or it would delete a download from under itself.
  int _jobs = 0;

  final Map<String, VolumePresence> _presence = {};
  StorageTotals? _totals;
  Timer? _notify;
  bool _evictQueued = false;

  /// [key] encrypts the books at rest (ContentKey); without one they are
  /// stored as before.
  static Future<ContentStore> open(String? directory, {Uint8List? key}) async {
    if (!kIsWeb && directory != null) Hive.init(directory);
    final files = await Hive.openLazyBox<Uint8List>('content');
    final meta = await Hive.openBox<dynamic>('content_meta');
    final index = await Hive.openBox<dynamic>('content_index');
    return ContentStore._(files, meta, index, key);
  }

  /// A volume's contents are stored under its SKU, which never has a dot;
  /// every file its contents name has an extension. `gen:` is derived data.
  /// `sefaria:` is a cited passage from sefaria.org (see [sefariaKey]).
  static bool isVolumeKey(String key) => !key.contains('.') && !key.startsWith('gen:') && !key.startsWith('sefaria:');

  // ── Entry encoding ────────────────────────────────────────────────────────
  //
  //   [8-byte timestamp][zlib payload]                     before encryption
  //   [8-byte timestamp][0x00 0x01][16-byte IV][AES-256-CBC of the zlib payload]
  //
  // A zlib stream starts 0x78, never 0x00, so the two cannot be mistaken
  // for each other. The timestamp stays in the clear: freshness is judged
  // from it without decrypting anything, and it says nothing of the text.

  static const _sealedMark = 0x01;

  static bool _isSealed(Uint8List entry) => entry.length > 10 && entry[8] == 0x00 && entry[9] == _sealedMark;

  Uint8List _pack(Uint8List data, {int? at}) {
    final compressed = Uint8List.fromList(const ZLibEncoder().encode(data, level: 6));
    final now = at ?? DateTime.now().millisecondsSinceEpoch;
    final cipher = _cipher;
    final Uint8List out;
    if (cipher == null) {
      out = Uint8List(8 + compressed.length)..setRange(8, 8 + compressed.length, compressed);
    } else {
      final sealed = Uint8List(cipher.maxEncryptedSize(compressed));
      final n = cipher.encrypt(compressed, 0, compressed.length, sealed, 0);
      out = Uint8List(10 + n)
        ..[8] = 0x00
        ..[9] = _sealedMark
        ..setRange(10, 10 + n, sealed);
    }
    final view = ByteData.sublistView(out);
    // Two 32-bit halves: 64-bit ByteData accessors do not exist on the web.
    view.setUint32(0, now ~/ 0x100000000);
    view.setUint32(4, now % 0x100000000);
    return out;
  }

  static int _stamp(Uint8List entry) {
    final view = ByteData.sublistView(entry);
    return view.getUint32(0) * 0x100000000 + view.getUint32(4);
  }

  Uint8List? _unpack(Uint8List? entry) {
    if (entry == null || entry.length <= 8) return null;
    try {
      var compressed = Uint8List.sublistView(entry, 8);
      if (_isSealed(entry)) {
        // Encrypted with a key this install no longer has (or none could be
        // had this time): as good as absent, so it is fetched again.
        final cipher = _cipher;
        if (cipher == null) return null;
        final body = Uint8List.sublistView(entry, 10);
        final out = Uint8List(body.length);
        final n = cipher.decrypt(body, 0, body.length, out, 0);
        compressed = Uint8List.sublistView(out, 0, n);
      }
      final data = const ZLibDecoder().decodeBytes(compressed);
      return data.isEmpty ? null : Uint8List.fromList(data);
    } catch (_) {
      return null;
    }
  }

  bool _isStale(Uint8List entry) =>
      DateTime.now().millisecondsSinceEpoch - _stamp(entry) > ttl.inMilliseconds;

  /// Whether a file can be read without the network: stored, or held for
  /// this session. Nothing empty is ever written (see [BlankContentError]),
  /// so the key alone answers it without reading bytes.
  Future<bool> has(String key) async => _files.containsKey(key) || _transient.containsKey(key);

  /// Whether a file is on the disk, now. Planning what to fetch asks this
  /// of hundreds of names at once; the key set is in memory.
  bool isStored(String key) => _files.containsKey(key);

  Future<Uint8List?> read(String key) async => _unpack(await _files.get(key)) ?? _transient[key];

  /// Whether a file is stored, and whether it is still within [ttl]. From
  /// the index when it has the file; otherwise (before the index has caught
  /// up) by reading the entry's timestamp.
  Future<FileState> fileState(String key) async {
    if (!_files.containsKey(key)) return FileState.absent;
    // The index has the fetch time without reading the file.
    final e = _index.get(key);
    if (e is List && e.length >= 2) {
      return DateTime.now().millisecondsSinceEpoch - (e[1] as int) > ttl.inMilliseconds ? FileState.stale : FileState.fresh;
    }
    final entry = await _files.get(key);
    if (entry == null || entry.length <= 8) return FileState.absent;
    return _isStale(entry) ? FileState.stale : FileState.fresh;
  }

  Future<String?> readText(String key) async {
    final bytes = await read(key);
    return bytes == null ? null : utf8.decode(bytes, allowMalformed: true);
  }

  /// Stores a file and indexes it. [reading] says it arrived because a page
  /// was opened, not by a download: only then can it complete a volume or
  /// push what is kept from reading over the limit.
  ///
  /// [complete] false keeps it from completing a volume all the same (see
  /// [StoreAs.aside]).
  /// [served] is the server's date for this copy, when it gave one.
  Future<void> _write(String key, Uint8List data, {bool reading = false, bool complete = true, String? served}) async {
    final packed = _pack(data);
    final now = _stamp(packed);
    await _files.put(key, packed);
    await _index.put(key, [packed.length, now, now, if (served != null && served.isNotEmpty) served]);
    if (isVolumeKey(key)) await _recordToc(key, data);
    // Remembered across launches, or the check on the next launch (see
    // [_reconcile]) would complete the volume after all.
    if (reading && !complete) {
      if (_aside.add(key)) await _meta.put('aside', _aside.toList());
    } else if (_aside.remove(key)) {
      await _meta.put('aside', _aside.toList());
    }
    if (reading) {
      if (complete) {
        for (final sku in _owners[key] ?? const <String>{}) {
          await _maybeComplete(sku);
        }
      }
      _scheduleEvict();
    }
    _changed();
  }

  Future<void> _remove(Iterable<String> keys) async {
    final list = keys.toList();
    if (list.isEmpty) return;
    if (list.where(_aside.remove).isNotEmpty) await _meta.put('aside', _aside.toList());
    await _files.deleteAll(list);
    await _index.deleteAll(list);
    for (final key in list.where(isVolumeKey)) {
      _forgetToc(key);
      await _meta.delete('toc:$key');
    }
    _changed();
  }

  void _touch(String key) {
    final e = _index.get(key);
    if (e is! List || e.length < 3) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - (e[2] as int) < _touchEvery.inMilliseconds) return;
    // Whatever follows the read time (the server's date) stays.
    _index.put(key, [e[0], e[1], now, ...e.skip(3)]);
  }

  /// The server's `date_modified` for the stored copy of [key], if known.
  String? servedDate(String key) {
    final e = _index.get(key);
    return e is List && e.length >= 4 && e[3] is String ? e[3] as String : null;
  }

  /// When [key] was last fetched (or confirmed current), in ms since epoch.
  int? fetchedAt(String key) {
    final e = _index.get(key);
    return e is List && e.length >= 2 ? e[1] as int : null;
  }

  /// The server said the stored copy of [key] is current: it counts as
  /// fetched now (so the 30-day refresh does not ask again tomorrow), and
  /// [served], when given, is recorded as its date. Only the 8-byte stamp
  /// changes; the content is written back as it was, never fetched.
  Future<void> confirmCurrent(String key, {String? served}) async {
    final entry = await _files.get(key);
    if (entry == null || entry.length <= 8) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final restamped = Uint8List.fromList(entry);
    final view = ByteData.sublistView(restamped);
    view.setUint32(0, now ~/ 0x100000000);
    view.setUint32(4, now % 0x100000000);
    await _files.put(key, restamped);
    final e = _index.get(key);
    final date = served ?? servedDate(key);
    await _index.put(key, [
      e is List && e.isNotEmpty ? e[0] : restamped.length,
      now,
      e is List && e.length >= 3 ? e[2] : now,
      if (date != null && date.isNotEmpty) date,
    ]);
  }

  void _hold(String key, Uint8List data) {
    final old = _transient.remove(key);
    if (old != null) _transientBytes -= old.length;
    _transient[key] = data;
    _transientBytes += data.length;
    while (_transientBytes > _transientLimit && _transient.length > 1) {
      final first = _transient.keys.first;
      _transientBytes -= _transient.remove(first)!.length;
    }
  }

  /// Cache-first fetch with stale-while-offline. A permission error drops the
  /// entry rather than serving it: the account no longer owns that content.
  ///
  /// [keep] stores what is fetched whatever [keepReading] says (the daily
  /// prefetch: fetched so it opens offline later); [download] does too, and
  /// says the file belongs to a volume download rather than to reading.
  ///
  /// [aside] stores it as [keep] does, without completing its volume (see
  /// [StoreAs.aside]).
  ///
  /// [revalidate], when given, refreshes a stale entry instead of [fetch]:
  /// it answers null when the server's copy has not changed, and the stored
  /// one is kept and counted fresh rather than downloaded again. [served]
  /// gives the server's date for whatever was just fetched.
  Future<Uint8List> _cached(
    String key,
    Future<Uint8List> Function() fetch, {
    bool keep = false,
    bool download = false,
    bool aside = false,
    Future<Uint8List?> Function()? revalidate,
    String? Function()? served,
  }) async {
    final entry = await _files.get(key);
    final cached = _unpack(entry);
    if (cached != null) {
      _touch(key);
      if (!_isStale(entry!) || offline) return cached;
      try {
        final fresh = revalidate != null ? await revalidate() : await fetch();
        offline = false;
        if (fresh == null) {
          await confirmCurrent(key);
          return cached;
        }
        if (fresh.isEmpty) throw BlankContentError(key);
        // Already here, so it stays here: refreshing is not keeping more.
        await _write(key, fresh, served: served?.call());
        return fresh;
      } on ArtScrollApiError {
        await _remove([key]);
        rethrow;
      } catch (_) {
        return cached;
      }
    }
    final held = _transient[key];
    if (held != null) {
      // Held for the session while keeping was off. A download (or the
      // prefetch, or keeping turned back on) wants it on the disk: write it
      // now rather than answer from memory, or a volume would be marked
      // downloaded with pages that vanish when the app closes.
      if (keep || download || aside || keepReading) {
        _transientBytes -= _transient.remove(key)!.length;
        await _write(key, held, reading: !download, complete: !aside);
      }
      return held;
    }
    try {
      final fresh = await fetch();
      if (fresh.isEmpty) throw BlankContentError(key);
      offline = false;
      if (keep || download || aside || keepReading) {
        await _write(key, fresh, reading: !download, complete: !aside, served: served?.call());
      } else {
        _hold(key, fresh);
      }
      return fresh;
    } on ArtScrollApiError {
      rethrow;
    } on BlankContentError {
      rethrow;
    } on FormatException {
      // The server answered, without the file (one it does not have): the
      // connection is fine, and the files after this one should still come.
      rethrow;
    } catch (_) {
      offline = true;
      rethrow;
    }
  }

  Future<Uint8List> file(ArtScrollApi api, String filename, {bool keep = false, bool download = false, bool aside = false}) {
    // A copy whose server date is known is refreshed by asking whether it
    // changed since then, as the official app does, not by fetching it again.
    final since = servedDate(filename);
    return _cached(
      filename,
      () => api.getFile(filename),
      keep: keep,
      download: download,
      aside: aside,
      revalidate: since == null ? null : () => api.getFileIfChanged(filename, since),
      served: () => api.takeServedDate(filename),
    );
  }

  /// Fetches [filename] again for an update, whatever its age: only if it
  /// changed after [since] (when given), else outright. Answers whether new
  /// content arrived. [current] is the server's date for the file, from the
  /// contents, recorded when the stored copy turns out to be it.
  Future<bool> refetch(ArtScrollApi api, String filename, {String? since, String? current}) async {
    final fresh = since == null ? await api.getFile(filename) : await api.getFileIfChanged(filename, since);
    offline = false;
    if (fresh == null) {
      await confirmCurrent(filename, served: current);
      return false;
    }
    if (fresh.isEmpty) throw BlankContentError(filename);
    await _write(filename, fresh, served: api.takeServedDate(filename) ?? current);
    return true;
  }

  /// A volume's table of contents as raw JSON.
  Future<String> contentsJson(ArtScrollApi api, String sku, {bool keep = false, bool download = false}) async {
    final bytes = await _cached(sku, () async => Uint8List.fromList(utf8.encode(await api.getContents(sku))), keep: keep, download: download);
    return utf8.decode(bytes);
  }

  Future<List<Map<String, dynamic>>?> cachedContents(String sku) async {
    final text = await readText(sku);
    if (text == null) return null;
    try {
      final parsed = jsonDecode(text);
      return parsed is List ? parsed.whereType<Map<String, dynamic>>().toList() : null;
    } catch (_) {
      return null;
    }
  }

  static List<String>? _filenamesIn(Uint8List contents) {
    try {
      final toc = jsonDecode(utf8.decode(contents, allowMalformed: true));
      if (toc is! List) return null;
      return toc
          .map((t) => t is Map ? t['filename'] : null)
          .whereType<String>()
          .where((f) => f.isNotEmpty)
          .toSet()
          .toList();
    } catch (_) {
      return null;
    }
  }

  // ── The presence index ───────────────────────────────────────────────────

  void _loadTocs() {
    for (final key in _meta.keys.whereType<String>().where((k) => k.startsWith('toc:'))) {
      final names = _meta.get(key);
      if (names is List) _setToc(key.substring(4), names.whereType<String>().toList());
    }
    final aside = _meta.get('aside');
    if (aside is List) _aside.addAll(aside.whereType<String>());
    for (final key in _meta.keys.whereType<String>().where((k) => k.startsWith('extra:'))) {
      final names = _meta.get(key);
      if (names is List) _extras[key.substring(6)] = names.whereType<String>().toSet();
    }
  }

  /// Files a volume's sections name that its contents do not: diagrams,
  /// and PDFs its pages cite as its own. They belong to the volume — counted
  /// in its presence, kept with it, deleted with it — but are recorded
  /// apart from the contents' list, which is rewritten whenever the contents
  /// are, and which alone decides when a volume is complete.
  final Map<String, Set<String>> _extras = {};

  /// Files stored only because another volume cited them ([StoreAs.aside]),
  /// until they are read or downloaded for themselves.
  final Set<String> _aside = {};

  /// Records [names] as [sku]'s own (see [_extras]). Recorded before they
  /// are fetched, so eviction never takes one that has just arrived.
  Future<void> claimExtras(String sku, Iterable<String> names) async {
    final had = _extras[sku] ?? const <String>{};
    final more = names.where((n) => n.isNotEmpty && !had.contains(n)).toList();
    if (more.isEmpty) return;
    final now = {...had, ...more};
    _extras[sku] = now;
    await _meta.put('extra:$sku', now.toList());
    _changed();
  }

  /// The files [sku]'s stored contents name; null before they are stored.
  List<String>? volumeFiles(String sku) => _tocs[sku];

  /// The files claimed as [sku]'s own beyond its contents (see [_extras]).
  Set<String> extrasOf(String sku) => _extras[sku] ?? const {};

  void _setToc(String sku, List<String> names) {
    _forgetToc(sku);
    _tocs[sku] = names;
    for (final n in names) {
      (_owners[n] ??= {}).add(sku);
    }
  }

  void _forgetToc(String sku) {
    for (final n in _tocs.remove(sku) ?? const <String>[]) {
      final owners = _owners[n];
      owners?.remove(sku);
      if (owners != null && owners.isEmpty) _owners.remove(n);
    }
  }

  Future<void> _recordToc(String sku, Uint8List contents) async {
    final names = _filenamesIn(contents);
    if (names == null) return;
    _setToc(sku, names);
    await _meta.put('toc:$sku', names);
  }

  /// A volume whose every file arrived by reading is as good as downloaded,
  /// so it is marked so: it then reads offline, joins search, and is never
  /// evicted, exactly as if the reader had pressed Download.
  Future<void> _maybeComplete(String sku) async {
    if (isMarkedDownloaded(sku)) return;
    final names = _tocs[sku];
    if (names == null || names.isEmpty || !names.every((n) => _files.containsKey(n) && !_aside.contains(n))) return;
    await _meta.put('dl:$sku', DateTime.now().millisecondsSinceEpoch);
  }

  /// Encrypts, in the background, every entry stored before encryption was
  /// on. Each keeps its own timestamp, so nothing looks freshly fetched. An
  /// entry written again meanwhile (a fresher copy) is left as written.
  Future<void> _sealAll() async {
    if (_cipher == null) return;
    try {
      var n = 0;
      for (final key in _files.keys.whereType<String>().toList()) {
        final entry = await _files.get(key);
        if (entry == null || entry.length <= 8 || _isSealed(entry)) continue;
        final data = _unpack(entry);
        if (data == null) continue;
        final at = _stamp(entry);
        final sealed = _pack(data, at: at);
        // No await between this check and the put: nothing can come between.
        final current = _index.get(key);
        if (current is List && current.length >= 2 && (current[0] != entry.length || current[1] != at)) continue;
        await _files.put(key, sealed);
        if (current is List && current.isNotEmpty) await _index.put(key, [sealed.length, ...current.skip(1)]);
        // Let frames through on a large library.
        if (++n % 16 == 0) await Future<void>.delayed(Duration.zero);
      }
    } catch (e) {
      debugPrint('[storage] encrypting stored books failed: $e');
    }
  }

  /// Brings the index level with the files. Normally a quick check; the
  /// first time after an update that introduced it, every file stored before
  /// is read once for its size and every stored contents for its file list.
  Future<void> _reconcile() async {
    try {
      final orphans = _index.keys.where((k) => !_files.containsKey(k)).toList();
      if (orphans.isNotEmpty) await _index.deleteAll(orphans);
      var n = 0;
      for (final key in _files.keys.whereType<String>().toList()) {
        final unsized = !_index.containsKey(key);
        final unlisted = isVolumeKey(key) && !_tocs.containsKey(key);
        if (!unsized && !unlisted) continue;
        final entry = await _files.get(key);
        if (entry == null) continue;
        if (unsized) {
          final at = entry.length > 8 ? _stamp(entry) : 0;
          await _index.put(key, [entry.length, at, at]);
        }
        if (unlisted) {
          final data = _unpack(entry);
          if (data != null) await _recordToc(key, data);
        }
        // Let frames through on a large library.
        if (++n % 64 == 0) await Future<void>.delayed(Duration.zero);
      }
      for (final sku in _tocs.keys.toList()) {
        await _maybeComplete(sku);
      }
    } catch (e) {
      debugPrint('[storage] index rebuild failed: $e');
    }
    _changed();
  }

  void _changed() {
    _presence.clear();
    _totals = null;
    _notify ??= Timer(const Duration(milliseconds: 250), () {
      _notify = null;
      changes.value++;
    });
  }

  int _bytesOf(String key) {
    final e = _index.get(key);
    return e is List && e.isNotEmpty ? e[0] as int : 0;
  }

  /// How much of a volume is here. Its contents alone do not count: they are
  /// fetched for volumes nobody opened (to learn which editions the account
  /// owns), and a volume with nothing readable stored is not on the device.
  VolumePresence presence(String sku) => _presence[sku] ??= () {
        final downloaded = isMarkedDownloaded(sku);
        final names = _tocs[sku];
        if (names == null) return VolumePresence(sku: sku, downloaded: downloaded);
        var stored = 0, bytes = 0;
        for (final n in names) {
          if (!_files.containsKey(n)) continue;
          stored++;
          bytes += _bytesOf(n);
        }
        // A diagram counts once it is here, and not before: one that failed
        // to arrive must not hold a downloaded volume under 100%.
        var extra = 0;
        for (final n in _extras[sku] ?? const <String>{}) {
          if (!_files.containsKey(n) || _owners[n]?.contains(sku) == true) continue;
          extra++;
          bytes += _bytesOf(n);
        }
        if (stored > 0) bytes += _bytesOf(sku);
        return VolumePresence(sku: sku, files: names.length + extra, stored: stored + extra, bytes: bytes, downloaded: downloaded);
      }();

  /// Every volume with anything readable on the device.
  List<String> get storedSkus => [
        for (final sku in {..._tocs.keys, ...downloadedSkus})
          if (presence(sku).any || isMarkedDownloaded(sku)) sku,
      ];

  /// What eviction may never touch: every file a downloaded volume lists
  /// (files are shared between volumes, so this is a union), and the
  /// downloaded volumes' contents.
  Set<String> _protected() => {
        for (final sku in downloadedSkus) ...[sku, ...?_tocs[sku], ...?_extras[sku]],
      };

  StorageTotals totals() => _totals ??= () {
        final protected = _protected();
        var total = 0, downloaded = 0;
        for (final key in _index.keys.whereType<String>()) {
          final b = _bytesOf(key);
          total += b;
          if (protected.contains(key) || key.startsWith('gen:')) downloaded += b;
        }
        return StorageTotals(total: total, downloaded: downloaded);
      }();

  // ── Eviction ─────────────────────────────────────────────────────────────

  /// Which files to let go so that what is kept from reading fits [limit]:
  /// the read longest ago first. [entries] is key → (bytes, last read).
  /// Never a [protected] (downloaded) file, a search index, or a volume's
  /// contents — those are small, and without them a volume's other pages
  /// could not be found or counted.
  @visibleForTesting
  static List<String> evictionOrder(Map<String, (int, int)> entries, Set<String> protected, int limit) {
    if (limit <= 0) return const [];
    final candidates = [
      for (final e in entries.entries)
        if (!protected.contains(e.key) && !e.key.startsWith('gen:') && !isVolumeKey(e.key)) e,
    ];
    var kept = candidates.fold<int>(0, (s, e) => s + e.value.$1);
    if (kept <= limit) return const [];
    candidates.sort((a, b) => a.value.$2.compareTo(b.value.$2));
    final out = <String>[];
    for (final e in candidates) {
      if (kept <= limit) break;
      out.add(e.key);
      kept -= e.value.$1;
    }
    return out;
  }

  /// Lets go of pages kept from reading, oldest-read first, until they fit
  /// [readingLimit]. Waits while a download is writing (see [_jobs]).
  Future<void> evict() async {
    if (readingLimit <= 0 || _jobs > 0) return;
    // Until the first index of an older store is done, a downloaded volume's
    // file list may not be known yet, so its files would look unprotected.
    await indexed;
    if (readingLimit <= 0 || _jobs > 0) return;
    final entries = <String, (int, int)>{};
    for (final key in _index.keys.whereType<String>()) {
      final e = _index.get(key);
      if (e is List && e.length >= 3) entries[key] = (e[0] as int, e[2] as int);
    }
    final drop = evictionOrder(entries, _protected(), readingLimit);
    if (drop.isNotEmpty) await _remove(drop);
  }

  void _scheduleEvict() {
    if (readingLimit <= 0 || _evictQueued) return;
    _evictQueued = true;
    Future(() async {
      _evictQueued = false;
      await evict();
    });
  }

  // ── Downloads ────────────────────────────────────────────────────────────

  bool isMarkedDownloaded(String sku) => _meta.get('dl:$sku') != null;

  List<String> get downloadedSkus => _meta.keys
      .whereType<String>()
      .where((k) => k.startsWith('dl:'))
      .map((k) => k.substring(3))
      .toList();

  Future<List<String>?> _tocFilenames(ArtScrollApi api, String sku, {void Function(VolumeChanges)? onChanges}) async {
    try {
      if (onChanges != null) {
        // Updating: the contents as the server has them now, not as stored,
        // so a section added since shows up, and compared with what is
        // stored before they replace it (core/updates.dart).
        final rows = await freshContents(api, sku);
        if (rows == null) throw BlankContentError(sku);
        final extras = await extraDatesFor(this, api, sku);
        onChanges(diff(sku, rows, extraDates: extras, adopt: (n, d) => adoptServedDate(n, d)));
        final fresh = Uint8List.fromList(utf8.encode(jsonEncode(rows)));
        await _write(sku, fresh);
        return _filenamesIn(fresh);
      }
      return _filenamesIn(Uint8List.fromList(utf8.encode(await contentsJson(api, sku, download: true))));
    } catch (e) {
      debugPrint('[download] contents failed for $sku: $e');
      return null;
    }
  }

  // ── Updates (core/updates.dart) ──────────────────────────────────────────

  /// What of [sku] changed, judging fresh contents [rows] against the dates
  /// stored with its files.
  VolumeChanges diff(String sku, List<dynamic> rows, {Map<String, String> extraDates = const {}, void Function(String, String)? adopt}) => diffVolume(
        sku: sku,
        rows: rows,
        extraDates: extraDates,
        isStored: isStored,
        servedDate: servedDate,
        fetchedAt: fetchedAt,
        needsExtras: isMarkedDownloaded(sku) && !extrasDone(sku),
        adopt: adopt,
      );

  /// Records [date] as the server's for a stored file that had none. Only
  /// the index changes; the file is as it was.
  Future<void> adoptServedDate(String key, String date) async {
    final e = _index.get(key);
    if (e is! List || e.length < 3 || servedDate(key) != null) return;
    await _index.put(key, [e[0], e[1], e[2], date]);
  }

  /// Whether [sku]'s diagrams and cited passages were looked for since it
  /// was downloaded. Volumes downloaded before that was done have no mark.
  /// Claimed diagrams are no evidence: the daily prefetch claims those of
  /// the few sections it fetched, not the volume's.
  bool extrasDone(String sku) => _meta.get('xd:$sku') != null;

  Future<void> markExtrasDone(String sku) => _meta.put('xd:$sku', DateTime.now().millisecondsSinceEpoch);

  /// The last check's findings, by volume, kept so "updates available"
  /// survives a relaunch until they are applied.
  Map<String, VolumeChanges> get pendingUpdates {
    final out = <String, VolumeChanges>{};
    for (final key in _meta.keys.whereType<String>().where((k) => k.startsWith('upd:'))) {
      final raw = _meta.get(key);
      if (raw is! String) continue;
      try {
        final c = VolumeChanges.fromJson(jsonDecode(raw) as Map<String, dynamic>);
        if (isMarkedDownloaded(c.sku)) out[c.sku] = c;
      } catch (_) {}
    }
    return out;
  }

  Future<void> setPendingUpdate(VolumeChanges changes) =>
      changes.any ? _meta.put('upd:${changes.sku}', jsonEncode(changes.toJson())) : _meta.delete('upd:${changes.sku}');

  Future<void> clearPendingUpdate(String sku) => _meta.delete('upd:$sku');

  /// Downloads whole volumes: every file their contents name.
  ///
  /// Contents first, in [_tocConcurrency] lanes (needed to know the file
  /// list), then every missing file across all volumes in [_fileConcurrency]
  /// lanes.
  /// A volume is marked downloaded only once every one of its files is here.
  ///
  /// [refresh] updates a downloaded volume: its contents are fetched again,
  /// and only the files they say changed are fetched with them — each asked
  /// for with the date of the copy held, so one that has not changed after
  /// all costs a few bytes (core/updates.dart).
  Future<DownloadResult> download(
    ArtScrollApi api,
    List<String> wanted, {
    void Function(DownloadProgress)? onProgress,
    bool Function()? stop,
    bool refresh = false,
  }) async {
    _jobs++;
    try {
      return await _download(api, wanted, onProgress: onProgress, stop: stop, refresh: refresh);
    } finally {
      _jobs--;
      _changed();
      _scheduleEvict();
    }
  }

  Future<DownloadResult> _download(
    ArtScrollApi api,
    List<String> wanted, {
    void Function(DownloadProgress)? onProgress,
    bool Function()? stop,
    required bool refresh,
  }) async {
    final skus = wanted.toSet().toList();
    final progress = DownloadProgress(tocTotal: skus.length);
    void report() => onProgress?.call(progress);
    bool stopped() => stop?.call() ?? false;
    report();

    final filesBySku = <String, List<String>>{};
    final incomplete = <String>{};
    // Updating: name → the held copy's date, and the server's date for it.
    final since = <String, String>{}, current = <String, String>{};
    // Contents in [_tocConcurrency] lanes: each volume's is its own request,
    // and a long shelf (all of Shas) would otherwise wait on every one in
    // turn before the first file. Gathered by position, so the files are
    // fetched in the order the volumes were asked for, whichever answered
    // first.
    final found = List<List<String>?>.filled(skus.length, null);
    final tried = List<bool>.filled(skus.length, false);
    var nextToc = 0;
    Future<void> tocWorker() async {
      while (nextToc < skus.length && !stopped()) {
        final i = nextToc++;
        found[i] = await _tocFilenames(api, skus[i], onChanges: !refresh ? null : (c) {
          since.addAll(c.changed);
          current.addAll(c.current);
        });
        tried[i] = true;
        progress.tocDone++;
        report();
      }
    }

    await Future.wait(List.generate(skus.length < _tocConcurrency ? skus.length : _tocConcurrency, (_) => tocWorker()));
    for (var i = 0; i < skus.length; i++) {
      if (!tried[i]) continue;
      final names = found[i];
      if (names == null || names.isEmpty) {
        incomplete.add(skus[i]);
      } else {
        filesBySku[skus[i]] = names;
      }
    }
    if (stopped()) {
      return DownloadResult(completed: const [], incomplete: skus, failedFiles: const [], stopped: true);
    }

    final all = filesBySku.values.expand((f) => f).toSet().toList();
    // Stored, not merely held in memory for this session: a download is for
    // reading after the app is closed.
    final present = all.where(_files.containsKey).toSet();
    // Changed files of the volume's own kept apart from its contents
    // (diagrams) are refetched too, though they do not count towards it.
    final outdated = since.keys.where(_files.containsKey).toList();
    present.removeAll(outdated);
    final queue = [...all.where((f) => !present.contains(f) && !since.containsKey(f)), ...outdated];
    progress
      ..phase = 'files'
      ..filesTotal = present.length + queue.length
      ..filesDone = present.length;
    report();

    final failed = <String>[];
    // Files an update replaced: the search index built from them is stale.
    final rewritten = <String>{};
    Future<void> worker() async {
      while (queue.isNotEmpty && !stopped()) {
        final name = queue.removeAt(0);
        try {
          if (since.containsKey(name)) {
            // Changed: fetched whatever its age, which [file] would not.
            if (await refetch(api, name, since: since[name], current: current[name])) rewritten.add(name);
          } else {
            await file(api, name, download: true);
          }
          present.add(name);
          progress.filesDone++;
        } catch (e) {
          failed.add(name);
          progress.failed++;
        }
        report();
      }
    }

    // On the web every request is a round trip through the proxy, so files
    // go in batches: a few lanes, each taking the next [ArtScrollApi.batchSize]
    // names and fetching them with one request. Native builds talk to
    // ArtScroll directly and keep one request per file.
    Future<void> batchWorker() async {
      while (queue.isNotEmpty && !stopped()) {
        if (!api.canBatch) return worker();
        final take = queue.length < ArtScrollApi.batchSize ? queue.length : ArtScrollApi.batchSize;
        final names = queue.sublist(0, take);
        queue.removeRange(0, take);
        Map<String, Object> got;
        try {
          got = await api.getFilesIfChanged(names, {for (final n in names) if (since[n] != null) n: since[n]!});
        } catch (e) {
          got = {for (final n in names) n: e};
        }
        for (final name in names) {
          final value = got[name];
          // Empty is a failure here as it is in [file]: a blank file is
          // never stored as if it were the content.
          if (value is Uint8List && value.isNotEmpty) {
            offline = false;
            await _write(name, value, served: api.takeServedDate(name) ?? current[name]);
            if (since.containsKey(name)) rewritten.add(name);
            present.add(name);
            progress.filesDone++;
          } else if (value is FileUnchanged) {
            offline = false;
            await confirmCurrent(name, served: current[name]);
            present.add(name);
            progress.filesDone++;
          } else {
            failed.add(name);
            progress.failed++;
          }
        }
        report();
      }
    }

    final lanes = api.canBatch ? _batchLanes : _fileConcurrency;
    await Future.wait(List.generate(queue.isEmpty ? 1 : (queue.length < lanes ? queue.length : lanes), (_) => api.canBatch ? batchWorker() : worker()));

    for (final entry in filesBySku.entries) {
      // Rebuilt from the new text the next time the volume is searched.
      if (entry.value.any(rewritten.contains)) await dropDerived('search:${entry.key}');
    }
    final completed = <String>[];
    for (final entry in filesBySku.entries) {
      if (entry.value.every(present.contains)) {
        await _meta.put('dl:${entry.key}', DateTime.now().millisecondsSinceEpoch);
        completed.add(entry.key);
      } else {
        incomplete.add(entry.key);
      }
    }
    return DownloadResult(
      completed: completed,
      incomplete: incomplete.toList(),
      failedFiles: failed,
      stopped: stopped(),
    );
  }

  /// Fetches loose files — not whole volumes, so nothing is marked
  /// downloaded — in [lanes] lanes, batched on the web as [download] is.
  ///
  /// They are stored whatever [keepReading] says (the prefetcher fetches
  /// them so they open offline) but count as kept from reading, read at the
  /// time they arrive: under a limit, eviction takes pages read long ago
  /// before the upcoming ones just fetched.
  ///
  /// [proceed] is awaited before every request and may hold it back (to let
  /// a foreground fetch go first) or answer false to stop. A dropped
  /// connection stops the rest too: every later request would fail the same
  /// way. Answers the names that failed, with why.
  ///
  /// [storeAs] says whose they are (see [StoreAs]). [skip] is asked of each
  /// name as its turn comes, so what one answer rules out (a refused
  /// volume) is not asked for after it. [onEach] hears of every name
  /// fetched or failed (with why), for a progress count.
  Future<Map<String, Object>> fetchFiles(
    ArtScrollApi api,
    List<String> names, {
    int lanes = 2,
    Future<bool> Function()? proceed,
    StoreAs storeAs = StoreAs.reading,
    bool Function(String name)? skip,
    void Function(String name, Object? error)? onEach,
  }) async {
    final queue = names.toSet().toList();
    final failed = <String, Object>{};
    var halt = false;
    void drop() {
      if (skip == null) return;
      queue.removeWhere((n) {
        if (!skip(n)) return false;
        onEach?.call(n, null);
        return true;
      });
    }

    Future<void> lane() async {
      while (queue.isNotEmpty && !halt) {
        if (proceed != null && !await proceed()) {
          halt = true;
          return;
        }
        drop();
        if (queue.isEmpty || halt) return;
        final take = api.canBatch ? (queue.length < ArtScrollApi.batchSize ? queue.length : ArtScrollApi.batchSize) : 1;
        final batch = queue.sublist(0, take);
        queue.removeRange(0, take);
        if (take == 1) {
          try {
            await file(api, batch.first, keep: true, download: storeAs == StoreAs.download, aside: storeAs == StoreAs.aside);
            onEach?.call(batch.first, null);
          } catch (e) {
            failed[batch.first] = e;
            onEach?.call(batch.first, e);
          }
        } else {
          Map<String, Object> got;
          try {
            got = await api.getFiles(batch);
          } catch (e) {
            offline = true;
            got = {for (final n in batch) n: e};
          }
          for (final name in batch) {
            final value = got[name];
            if (value is Uint8List && value.isNotEmpty) {
              offline = false;
              await _write(name, value, reading: storeAs != StoreAs.download, complete: storeAs == StoreAs.reading, served: api.takeServedDate(name));
              onEach?.call(name, null);
            } else {
              failed[name] = value ?? BlankContentError(name);
              onEach?.call(name, failed[name]);
            }
          }
        }
        if (offline) halt = true;
      }
    }

    await Future.wait(List.generate(lanes < 1 ? 1 : lanes, (_) => lane()));
    return failed;
  }

  /// Removes a volume — downloaded, or kept from reading — keeping any file
  /// another downloaded volume also lists.
  Future<void> delete(String sku) async {
    final mine = {...?_tocs[sku], ...?_extras[sku]};
    for (final other in downloadedSkus) {
      if (other == sku) continue;
      mine.removeAll(_tocs[other] ?? const <String>[]);
      mine.removeAll(_extras[other] ?? const <String>{});
    }
    await _meta.delete('dl:$sku');
    await _meta.delete('xd:$sku');
    await _meta.delete('upd:$sku');
    _extras.remove(sku);
    await _meta.delete('extra:$sku');
    await _remove([...mine, sku]);
    await dropDerived('search:$sku');
  }

  Future<void> clearAll() async {
    await _files.clear();
    await _index.clear();
    await _meta.clear();
    _tocs.clear();
    _owners.clear();
    _extras.clear();
    _aside.clear();
    _transient.clear();
    _transientBytes = 0;
    _changed();
  }

  // ── Cited passages from Sefaria ──────────────────────────────────────────

  /// Where a Sefaria passage is stored. Hive keys are at most 255 bytes, and
  /// a ref is whatever a citation spelled: percent-encoded it is plain
  /// ASCII, and one too long for a key is stored under a hash of itself.
  static String sefariaKey(String ref) {
    final encoded = Uri.encodeComponent(ref);
    if (encoded.length <= 240) return 'sefaria:$encoded';
    // FNV-1a, 32 bits twice (seeded apart): no crypto package, and the web
    // has no 64-bit integers to do it in one go.
    var a = 0x811c9dc5, b = 0x050c5d1f;
    for (final unit in encoded.codeUnits) {
      a = ((a ^ unit) * 0x01000193) & 0xffffffff;
      b = ((b ^ unit) * 0x01000193) & 0xffffffff;
    }
    return 'sefaria:#${a.toRadixString(16).padLeft(8, '0')}${b.toRadixString(16).padLeft(8, '0')}:${encoded.length}';
  }

  bool hasSefaria(String ref) => _files.containsKey(sefariaKey(ref));

  /// The stored answer of Sefaria's texts API for [ref], as it came.
  Future<Uint8List?> sefaria(String ref) => read(sefariaKey(ref));

  /// Keeps a passage for previews offline. It counts as kept from reading,
  /// read now: under a limit it goes with the pages read longest ago, and
  /// never before a downloaded volume's files, which are never let go.
  Future<void> keepSefaria(String ref, Uint8List body) async {
    if (body.isEmpty) return;
    await _write(sefariaKey(ref), body, reading: true, complete: false);
  }

  // ── Derived data (search indexes) ────────────────────────────────────────

  Future<void> saveDerived(String key, Object value) =>
      _write('gen:$key', Uint8List.fromList(utf8.encode(jsonEncode(value))));

  Future<dynamic> loadDerived(String key) async {
    final text = await readText('gen:$key');
    if (text == null) return null;
    try {
      return jsonDecode(text);
    } catch (_) {
      return null;
    }
  }

  Future<void> dropDerived(String key) => _remove(['gen:$key']);
}
