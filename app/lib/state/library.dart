import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A place in the library precise enough to reopen: a volume, a file of it,
/// and optionally an element inside that file.
class Place {
  const Place({required this.sku, required this.file, this.anchor = '', this.cat = ''});

  factory Place.fromJson(Map<String, dynamic> j) =>
      Place(sku: j['sku'] as String, file: (j['file'] ?? '') as String, anchor: (j['anchor'] ?? '') as String, cat: (j['cat'] ?? '') as String);

  final String sku;
  final String file;
  final String anchor;
  final String cat;

  Map<String, dynamic> toJson() => {'sku': sku, 'file': file, 'anchor': anchor, 'cat': cat};

  /// `/read/SKU?file=…&at=…` — every place is a link.
  String get route {
    final q = <String, String>{
      if (file.isNotEmpty) 'file': file,
      if (anchor.isNotEmpty) 'at': anchor,
      if (cat.isNotEmpty) 'cat': cat,
    };
    return Uri(path: '/read/${Uri.encodeComponent(sku)}', queryParameters: q.isEmpty ? null : q).toString();
  }
}

class RecentEntry {
  RecentEntry({required this.place, required this.title, required this.book, required this.at});

  factory RecentEntry.fromJson(Map<String, dynamic> j) => RecentEntry(
        place: Place.fromJson(j['place'] as Map<String, dynamic>),
        title: (j['title'] ?? '') as String,
        book: (j['book'] ?? '') as String,
        at: (j['at'] as num).toInt(),
      );

  Place place;
  String title;
  String book;
  int at;

  Map<String, dynamic> toJson() => {'place': place.toJson(), 'title': title, 'book': book, 'at': at};
}

class Bookmark {
  Bookmark({required this.id, required this.place, required this.label, required this.book, required this.section, required this.createdAt, this.note = ''});

  factory Bookmark.fromJson(Map<String, dynamic> j) => Bookmark(
        id: j['id'] as String,
        place: Place.fromJson(j['place'] as Map<String, dynamic>),
        label: (j['label'] ?? '') as String,
        book: (j['book'] ?? '') as String,
        section: (j['section'] ?? '') as String,
        createdAt: (j['createdAt'] as num).toInt(),
        note: (j['note'] ?? '') as String,
      );

  final String id;
  final Place place;
  final String label, book, section;
  final int createdAt;
  String note;

  Map<String, dynamic> toJson() =>
      {'id': id, 'place': place.toJson(), 'label': label, 'book': book, 'section': section, 'createdAt': createdAt, 'note': note};
}

/// Where a jump came from, so a bar can offer the way back by name.
class JumpOrigin {
  JumpOrigin({required this.place, required this.label});
  final Place place;
  final String label;
}

/// Recents, the last place in every volume, daily-learning
/// completions and the jump-back trail.
class LibraryState extends ChangeNotifier {
  LibraryState(this._prefs) {
    _load();
  }

  final SharedPreferences _prefs;
  static const _recentsKey = 'openscroll.recents.v2';
  static const _bookmarksKey = 'openscroll.bookmarks.v2';
  static const _placesKey = 'openscroll.places.v2';
  static const _doneKey = 'openscroll.learning-done.v1';
  static const _readKey = 'openscroll.read.v1';
  // v2: v1 kept refusals learned before the account was linked (see
  // [forgetAccess]); renamed so every device asks once more.
  static const _accessKey = 'openscroll.access.v2';
  static const _siyumKey = 'openscroll.siyumim.v1';
  static const recentLimit = 30;

  final List<RecentEntry> recents = [];

  /// The bookmarks kept here before sync: read once, and moved into the sync
  /// store as B records (see SyncStore.migrateLegacy). Left in place on disk.
  final List<Bookmark> legacyBookmarks = [];
  final Map<String, Place> _lastPlace = {};
  final Set<String> _done = {};

  /// Sections read to their end, as 'sku|file'.
  final Set<String> _read = {};

  /// What this device's account can open, learned from the store's answers:
  /// sku -> true (it served the contents) or false (it refused).
  final Map<String, bool> access = {};
  final Map<String, int> siyumim = {};
  final List<JumpOrigin> jumps = [];

  void _load() {
    List<dynamic> list(String key) {
      try {
        final v = jsonDecode(_prefs.getString(key) ?? '[]');
        return v is List ? v : const [];
      } catch (_) {
        return const [];
      }
    }

    for (final j in list(_recentsKey)) {
      try {
        recents.add(RecentEntry.fromJson(j as Map<String, dynamic>));
      } catch (_) {}
    }
    for (final j in list(_bookmarksKey)) {
      try {
        legacyBookmarks.add(Bookmark.fromJson(j as Map<String, dynamic>));
      } catch (_) {}
    }
    for (final j in list(_placesKey)) {
      try {
        final p = Place.fromJson(j as Map<String, dynamic>);
        _lastPlace[p.sku] = p;
      } catch (_) {}
    }
    _done.addAll(list(_doneKey).whereType<String>());
    _read.addAll(list(_readKey).whereType<String>());
    try {
      final raw = _prefs.getString(_accessKey);
      if (raw != null) access.addAll((jsonDecode(raw) as Map).map((k, v) => MapEntry('$k', v == true)));
    } catch (_) {}
    for (final j in list(_siyumKey)) {
      if (j is Map && j['key'] is String) siyumim[j['key'] as String] = (j['at'] as num?)?.toInt() ?? 0;
    }
  }

  void _persist(String key, Object value) => _prefs.setString(key, jsonEncode(value));

  bool isRead(String sku, String file) => _read.contains('$sku|$file');

  /// Forgets what was learned of the account's library. A refusal learned
  /// before the reader linked their account (the library page asks as soon
  /// as it opens) would otherwise stand after it: links, search and
  /// "download all" pass over a volume known to be refused, and the reader
  /// was told a book was not theirs that the server would now serve.
  void forgetAccess() {
    if (access.isEmpty) return;
    access.clear();
    _persist(_accessKey, access);
    notifyListeners();
  }

  void noteAccess(String sku, bool ok) {
    if (access[sku] == ok) return;
    access[sku] = ok;
    _persist(_accessKey, access);
    notifyListeners();
  }

  /// [noteAccess] for many volumes at once, written and told of once.
  void noteAccessAll(Map<String, bool> learned) {
    final news = {for (final e in learned.entries) if (access[e.key] != e.value) e.key: e.value};
    if (news.isEmpty) return;
    access.addAll(news);
    _persist(_accessKey, access);
    notifyListeners();
  }

  /// Whether the store refused this text to this device: an error that says
  /// so, rather than a dropped connection.
  static bool isRefusal(Object error) => '$error'.contains('Access') || '$error'.contains('access');

  /// Sections read to their end across the given volumes.
  int readCount(Iterable<String> skus) {
    final prefixes = skus.map((s) => '$s|').toList();
    return _read.where((k) => prefixes.any(k.startsWith)).length;
  }

  /// Marks a section read once its end has been on screen.
  void markRead(String sku, String file) {
    if (file.isEmpty || !_read.add('$sku|$file')) return;
    _persist(_readKey, _read.toList());
    notifyListeners();
  }

  // ── Recents & places ──────────────────────────────────────────────────────

  Place? lastPlaceIn(String sku) => _lastPlace[sku];

  /// Called as the reader moves. Cheap: the reader throttles it.
  void notePlace(Place place, {required String title, required String book}) {
    _lastPlace[place.sku] = place;
    final existing = recents.indexWhere((r) => r.place.sku == place.sku && r.place.file == place.file);
    final now = DateTime.now().millisecondsSinceEpoch;
    if (existing == 0) {
      recents[0]
        ..place = place
        ..title = title.isNotEmpty ? title : recents[0].title
        ..at = now;
    } else {
      if (existing > 0) recents.removeAt(existing);
      recents.insert(0, RecentEntry(place: place, title: title, book: book, at: now));
      if (recents.length > recentLimit) recents.removeRange(recentLimit, recents.length);
    }
    _persist(_recentsKey, recents);
    _persist(_placesKey, _lastPlace.values.toList());
    notifyListeners();
  }

  void removeRecent(RecentEntry entry) {
    recents.remove(entry);
    _persist(_recentsKey, recents);
    notifyListeners();
  }

  void clearRecents() {
    recents.clear();
    _persist(_recentsKey, recents);
    notifyListeners();
  }

  // ── Daily learning ────────────────────────────────────────────────────────

  static String _dayKey(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  bool isDone(String calendar, [DateTime? day]) => _done.contains('${_dayKey(day ?? DateTime.now())}|$calendar');

  /// Consecutive days, ending today or yesterday, on which [calendar] was done.
  int streak(String calendar) {
    var day = DateTime.now();
    if (!isDone(calendar, day)) day = day.subtract(const Duration(days: 1));
    var count = 0;
    while (isDone(calendar, day)) {
      count++;
      day = day.subtract(const Duration(days: 1));
    }
    return count;
  }

  /// Hears every tick and untick, for the learning log (chazarah and
  /// stats): it needs to know the day a tick was actually made.
  void Function(String calendar, DateTime day, bool done)? onDone;

  void setDone(String calendar, bool done, [DateTime? day]) {
    // A review ('review:…', from the reader) is the learning log's to keep:
    // it is not a day's learning and must not count as one.
    if (calendar.startsWith('review:')) {
      onDone?.call(calendar, day ?? DateTime.now(), done);
      return;
    }
    final key = '${_dayKey(day ?? DateTime.now())}|$calendar';
    final changed = done ? _done.add(key) : _done.remove(key);
    if (!changed) return;
    _persist(_doneKey, _done.toList());
    onDone?.call(calendar, day ?? DateTime.now(), done);
    notifyListeners();
  }

  /// Every (day, calendar) marked learned, as stored: 'yyyy-mm-dd|calendar'.
  Iterable<String> get doneKeys => _done;

  // ── Siyumim ───────────────────────────────────────────────────────────────

  bool celebrated(String key) => siyumim.containsKey(key);

  void markSiyum(String key) {
    siyumim[key] = DateTime.now().millisecondsSinceEpoch;
    _persist(_siyumKey, siyumim.entries.map((e) => {'key': e.key, 'at': e.value}).toList());
    notifyListeners();
  }

  // ── Jumps ─────────────────────────────────────────────────────────────────

  void pushJump(JumpOrigin origin) {
    if (jumps.isNotEmpty) {
      final top = jumps.last.place;
      if (top.sku == origin.place.sku && top.file == origin.place.file && top.anchor == origin.place.anchor) return;
    }
    jumps.add(origin);
    if (jumps.length > 12) jumps.removeAt(0);
    notifyListeners();
  }

  JumpOrigin? popJump() {
    if (jumps.isEmpty) return null;
    final origin = jumps.removeLast();
    notifyListeners();
    return origin;
  }

  void clearJumps() {
    if (jumps.isEmpty) return;
    jumps.clear();
    notifyListeners();
  }
}
