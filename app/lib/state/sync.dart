import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api.dart' show ArtScrollApiError, HttpStatusError;
import '../core/bnh.dart';
import '../core/catalog.dart';
import 'library.dart';
import 'session.dart';

/// What a record needs from the volume's contents to look right in the
/// official app: `page_id` above all (it resolves the page from it), then
/// the names it lists the record under. Null when the contents cannot be
/// had right now.
typedef PageInfoResolver = Future<Map<String, String>?> Function(String sku, String filename);

/// The device's bookmarks, notes, highlights and ribbons, and their two-way
/// sync with the ArtScroll account.
///
/// Every record lives here whether or not an account is linked: a reader
/// who never links keeps them on the device, and the first sync after
/// linking uploads them. Changes are queued as dirty records and survive
/// restarts; a sync pulls, reconciles (see [mergeRecord]), then pushes.
class SyncStore extends ChangeNotifier {
  SyncStore(this._prefs, {required this.deviceId}) {
    _load();
  }

  final SharedPreferences _prefs;

  /// This device's id, written into every record it makes.
  final String Function() deviceId;

  static const _recordsKey = 'openscroll.bnh.records.v1';
  static const _colorsKey = 'openscroll.bnh.colors.v1';
  static const _tagsKey = 'openscroll.bnh.tags.v1';
  static const _categoriesKey = 'openscroll.bnh.categories.v1';
  static const _cursorKey = 'openscroll.bnh.cursor.v1';
  static const _accountKey = 'openscroll.bnh.account.v1';
  static const _migratedKey = 'openscroll.bnh.migrated.v1';
  static const _syncedAtKey = 'openscroll.bnh.synced-at.v1';

  final Map<String, BnhRecord> _records = {};
  List<HighlightColor> colors = const [];
  List<BnhLabel> tags = const [];
  List<BnhLabel> categories = const [];

  /// The newest server stamp seen, for the next incremental pull.
  String cursor = '';

  /// The account the server rows came from (`user_id`).
  String account = '';

  bool syncing = false;
  int lastSyncedAt = 0;

  /// Why the last sync stopped short, if it did: the server's own words, or
  /// empty with [offline] when it could not be reached.
  String lastError = '';
  bool offline = false;

  // ── Reading ───────────────────────────────────────────────────────────────

  /// Every record, deleted ones included (they are kept until the server
  /// has the deletion).
  Iterable<BnhRecord> get all => _records.values;

  /// What the reader and the Saved page show.
  List<BnhRecord> get visible => [for (final r in _records.values) if (r.active && r.kind != null) r];

  BnhRecord? byId(String id) => _records[id];

  Map<String, List<BnhRecord>>? _byFile;

  /// The live records on one file of a volume.
  List<BnhRecord> onFile(String filename) {
    final index = _byFile ??= () {
      final m = <String, List<BnhRecord>>{};
      for (final r in visible) {
        m.putIfAbsent(r.filename, () => []).add(r);
      }
      return m;
    }();
    return index[filename] ?? const [];
  }

  /// Changes not yet on the server.
  int get pending => _records.values.where((r) => r.dirty).length;

  /// The picker's colours (see [paletteOf]).
  List<HighlightColor> get palette => paletteOf(colors);

  /// A record's highlight colour: its own colour id looked up across every
  /// row (inactive ones too, a record can outlive its colour), else the hex
  /// the server or this device stored with it.
  int? colorOf(BnhRecord r) {
    if (r.colorId.isNotEmpty) {
      for (final c in [...colors, ...fallbackPalette]) {
        if (c.id == r.colorId && c.hex.isNotEmpty) return c.argb;
      }
    }
    if (r.color.isNotEmpty) return 0xff000000 | (int.tryParse(r.color, radix: 16) ?? 0);
    return r.kind == BnhKind.highlight ? palette.first.argb : null;
  }

  String tagTitle(String id) => tags.where((t) => t.id == id).firstOrNull?.title ?? '';

  // ── Changing ──────────────────────────────────────────────────────────────

  /// A new record, queued for upload. [fields] are wire fields; the rest are
  /// filled in as the official app fills them.
  BnhRecord create(BnhKind kind, Map<String, String> fields, {String color = ''}) {
    final now = DateTime.now();
    final r = BnhRecord({
      'entity_type': 'single',
      'entity_offset_start': '0',
      'entity_offset_end': '0',
      ...fields,
      'bookmark_id': newBnhId(),
      'device_id': deviceId(),
      'record_type': kind.code,
      'is_active': '1',
      'date_added': localStamp(now),
    }, dirty: true, editedAt: now.millisecondsSinceEpoch, color: color);
    _records[r.id] = r;
    _changed();
    return r;
  }

  /// Edits a record. Only wire fields change; the edit is queued.
  BnhRecord update(BnhRecord record, Map<String, String> fields, {String? color}) {
    final r = (_records[record.id] ?? record).copy();
    r.fields.addAll({for (final e in fields.entries) if (bnhWireKeys.contains(e.key)) e.key: e.value});
    r
      ..dirty = true
      ..editedAt = DateTime.now().millisecondsSinceEpoch
      ..revision += 1;
    if (color != null) r.color = color;
    _records[r.id] = r;
    _changed();
    return r;
  }

  /// Deletes as the official app does: the record stays, inactive, until
  /// the server has heard.
  void delete(BnhRecord record) => update(record, {'is_active': '0'});

  /// The live record of [kind] on exactly these words, if any.
  BnhRecord? find(BnhKind kind, String filename, String entityId) {
    for (final r in onFile(filename)) {
      if (r.kind == kind && r.entityId == entityId) return r;
    }
    return null;
  }

  /// A page's ribbon. Asked of every record, deleted ones too: re-ribboning a
  /// page brings its old record back, as the official app does, rather than
  /// making another.
  BnhRecord? ribbonRecord(String filename) {
    BnhRecord? inactive;
    for (final r in _records.values) {
      if (r.kind != BnhKind.ribbon || r.filename != filename) continue;
      if (r.active) return r;
      inactive ??= r;
    }
    return inactive;
  }

  bool hasRibbon(String filename) => ribbonRecord(filename)?.active ?? false;

  /// Ribbons the page, or takes the ribbon off.
  void toggleRibbon(String filename, Map<String, String> fields) {
    final r = ribbonRecord(filename);
    if (r == null) {
      create(BnhKind.ribbon, {'entity_id': '', 'entity_format': '', ...fields, 'filename': filename});
    } else {
      update(r, {'is_active': r.active ? '0' : '1'});
    }
  }

  // ── Bringing the old bookmarks over ───────────────────────────────────────

  /// Turns the bookmarks this app kept before sync existed into B records,
  /// once. They have no `page_id` yet; [sync] fills it from the contents
  /// before they go up.
  void migrateLegacy(List<Bookmark> legacy) {
    if (_prefs.getBool(_migratedKey) ?? false) return;
    for (final b in legacy.reversed) {
      final translation = b.place.file.contains('-eng-');
      final at = DateTime.fromMillisecondsSinceEpoch(b.createdAt);
      final r = BnhRecord({
        'bookmark_id': newBnhId(),
        'device_id': deviceId(),
        'record_type': BnhKind.bookmark.code,
        'is_active': '1',
        'entity_type': 'single',
        'entity_format': b.place.anchor.isEmpty ? '' : 'phrase',
        'entity_id': b.place.anchor,
        'entity_offset_start': '0',
        'entity_offset_end': '0',
        'filename': b.place.file,
        'sku': b.place.sku,
        'section': 'T',
        'type': translation ? 'T' : 'O',
        'title': b.label,
        'text': b.note,
        'date_added': localStamp(at),
      }, dirty: true, editedAt: b.createdAt);
      _records[r.id] = r;
    }
    _prefs.setBool(_migratedKey, true);
    _changed();
  }

  // ── Syncing ───────────────────────────────────────────────────────────────

  Future<void>? _running;
  bool _again = false;
  bool _againFull = false;

  /// Pulls, reconciles and pushes. One at a time: asked again while running,
  /// it runs once more afterwards instead of a second time alongside.
  Future<void> sync(BnhApi api, {bool full = false, PageInfoResolver? resolve}) {
    if (_running != null) {
      _again = true;
      _againFull |= full;
      return _running!;
    }
    final run = _run(api, full: full, resolve: resolve);
    _running = run;
    return run;
  }

  Future<void> _run(BnhApi api, {required bool full, PageInfoResolver? resolve}) async {
    var wantFull = full;
    try {
      do {
        _again = false;
        _againFull = false;
        await _once(api, full: wantFull, resolve: resolve);
        wantFull = _againFull;
      } while (_again);
    } finally {
      _running = null;
    }
  }

  Future<void> _once(BnhApi api, {required bool full, PageInfoResolver? resolve}) async {
    syncing = true;
    notifyListeners();
    try {
      await _pull(api, full: full);
      _remapLocalColors();
      await _push(api, resolve);
      lastError = '';
      offline = false;
      lastSyncedAt = DateTime.now().millisecondsSinceEpoch;
      _prefs.setInt(_syncedAtKey, lastSyncedAt);
    } on ArtScrollApiError catch (e) {
      lastError = e.apiError;
      offline = false;
    } on http.ClientException catch (e) {
      _wentOffline(e);
    } on TimeoutException catch (e) {
      _wentOffline(e);
    } on HttpStatusError catch (e) {
      _wentOffline(e);
    } catch (e) {
      // Not the network: a reply this client could not read. Said as it is,
      // so it does not pass for a dropped connection.
      debugPrint('OpenScroll: sync failed ($e)');
      lastError = '$e';
      offline = false;
    } finally {
      syncing = false;
      _persist();
      _changed();
    }
  }

  /// The network, not the server: everything stays queued for next time.
  void _wentOffline(Object e) {
    debugPrint('OpenScroll: sync stopped ($e)');
    lastError = '';
    offline = true;
  }

  Future<void> _pull(BnhApi api, {required bool full}) async {
    final results = await Future.wait([api.getHighlightColors(), api.getTags(), api.getCategories()]);
    colors = [for (final row in results[0]) HighlightColor.fromServer(row)].where((c) => c.id.isNotEmpty).toList();
    tags = [for (final row in results[1]) BnhLabel.fromServer(row, 'tag_id')].where((t) => t.id.isNotEmpty).toList();
    categories = [for (final row in results[2]) BnhLabel.fromServer(row, 'category_id')].where((t) => t.id.isNotEmpty).toList();

    final since = full || cursor.isEmpty ? '0000-00-00' : pullCursor(cursor);
    final rows = await api.getBookmarks(since: since);
    final server = reduceRows(rows);

    // Another account's rows: what this device held from the last one is not
    // this one's to show, nor to upload into it.
    final owner = server.values.map((r) => r.userId).where((u) => u.isNotEmpty).firstOrNull;
    if (owner != null && account.isNotEmpty && owner != account) {
      _dropAccountRecords();
      if (since != '0000-00-00') return _pull(api, full: true);
    }
    if (owner != null) account = owner;

    for (final s in server.values) {
      final (merged, _) = mergeRecord(_records[s.id], s);
      _records[s.id] = merged;
      if (s.serverModified.compareTo(cursor) > 0) cursor = s.serverModified;
    }
  }

  /// Highlights made before any palette was fetched carry a local colour id;
  /// before they go up they take the account's colour of the same hex, so
  /// the official app paints them too.
  void _remapLocalColors() {
    if (colors.isEmpty) return;
    final byHex = {for (final c in palette) c.hex: c.id};
    for (final r in _records.values) {
      if (!r.dirty || !HighlightColor.isLocal(r.colorId)) continue;
      final local = fallbackPalette.where((c) => c.id == r.colorId).firstOrNull;
      final target = local == null ? null : byHex[local.hex];
      if (target != null) r.fields['highlightcolor_id'] = target;
    }
  }

  Future<void> _push(BnhApi api, PageInfoResolver? resolve) async {
    String? refused;
    for (final r in _records.values.where((r) => r.dirty).toList()) {
      // A place in the free edition is this device's alone: ArtScroll has no
      // such volume.
      if (isFreeSku(r.sku)) continue;
      // Made and unmade here before the server ever saw it: nothing to send.
      if (!r.active && !r.serverKnown) {
        _records.remove(r.id);
        continue;
      }
      if (r.pageId.isEmpty && r.filename.isNotEmpty && resolve != null) {
        final info = await resolve(r.sku, r.filename);
        if (info != null) {
          for (final e in info.entries) {
            if (e.value.isNotEmpty && (r.fields[e.key] ?? '').isEmpty) r.fields[e.key] = e.value;
          }
        }
      }
      // The official app resolves the page from its id; one it cannot find is
      // a record it cannot show. It waits until the contents can be read.
      if (r.pageId.isEmpty && r.filename.isNotEmpty) continue;
      final sent = r.revision;
      final BnhReply reply;
      try {
        reply = await api.setBookmark(r.toWire(), exists: r.serverKnown);
      } on ArtScrollApiError catch (e) {
        // Refused, not lost: say so, keep it queued, and carry on with the
        // rest. A dropped connection (anything else) stops the whole push.
        refused = e.apiError;
        continue;
      }
      final now = _records[r.id];
      if (now == null) continue;
      now
        ..serverKnown = true
        ..pushed = jsonEncode(r.toWire());
      // The reply's stamp is UTC; as the server's own wall time it is what
      // the next pull will show for this row, if nobody else changes it.
      final at = DateTime.tryParse('${reply.dateModified.replaceFirst(' ', 'T')}Z');
      if (at != null) now.serverModified = utcToEastern(at);
      if (reply.rowId.isNotEmpty) now.serverRowId = int.tryParse(reply.rowId) ?? now.serverRowId;
      if (now.revision == sent) now.dirty = false;
      _persist();
    }
    if (refused != null) throw ArtScrollApiError(refused);
  }

  /// Forgets what came from the linked account (signing out, or linking
  /// another): only records made on this device and never uploaded remain.
  void forgetAccount() {
    _dropAccountRecords();
    colors = const [];
    tags = const [];
    categories = const [];
    account = '';
    _persist();
    _changed();
  }

  void _dropAccountRecords() {
    _records.removeWhere((_, r) => r.serverKnown);
    cursor = '';
  }

  // ── Storage ───────────────────────────────────────────────────────────────

  void _load() {
    List<dynamic> list(String key) {
      try {
        final v = jsonDecode(_prefs.getString(key) ?? '[]');
        return v is List ? v : const [];
      } catch (_) {
        return const [];
      }
    }

    for (final j in list(_recordsKey)) {
      if (j is! Map<String, dynamic>) continue;
      final r = BnhRecord.fromLocal(j);
      if (r.id.isNotEmpty) _records[r.id] = r;
    }
    colors = [for (final j in list(_colorsKey)) if (j is Map<String, dynamic>) HighlightColor.fromLocal(j)];
    tags = [for (final j in list(_tagsKey)) if (j is Map<String, dynamic>) BnhLabel.fromLocal(j)];
    categories = [for (final j in list(_categoriesKey)) if (j is Map<String, dynamic>) BnhLabel.fromLocal(j)];
    cursor = _prefs.getString(_cursorKey) ?? '';
    account = _prefs.getString(_accountKey) ?? '';
    lastSyncedAt = _prefs.getInt(_syncedAtKey) ?? 0;
  }

  void _persist() {
    _prefs.setString(_recordsKey, jsonEncode([for (final r in _records.values) r.toLocal()]));
    _prefs.setString(_colorsKey, jsonEncode([for (final c in colors) c.toLocal()]));
    _prefs.setString(_tagsKey, jsonEncode([for (final t in tags) t.toLocal()]));
    _prefs.setString(_categoriesKey, jsonEncode([for (final t in categories) t.toLocal()]));
    _prefs.setString(_cursorKey, cursor);
    _prefs.setString(_accountKey, account);
  }

  void _changed() {
    _byFile = null;
    _persist();
    notifyListeners();
  }
}

/// Runs [SyncStore.sync] when it should: once the session is up on a linked
/// device, whenever the app comes back to the foreground, and on demand.
class SyncDriver {
  SyncDriver({required this.store, required this.session}) {
    session.addListener(_onSession);
    _lifecycle = AppLifecycleListener(onResume: () => syncNow());
    _onSession();
  }

  final SyncStore store;
  final Session session;
  late final AppLifecycleListener _lifecycle;
  bool _wasReady = false;

  bool get canSync => session.linked && session.state == SessionState.ready;

  void _onSession() {
    final ready = canSync;
    if (ready && !_wasReady) syncNow();
    _wasReady = ready;
  }

  Timer? _soon;

  /// After an edit: a moment's grace, so a burst of edits goes up together.
  void syncSoon() {
    _soon?.cancel();
    _soon = Timer(const Duration(seconds: 2), syncNow);
  }

  /// Syncs now if an account is linked; [full] re-reads every row rather
  /// than those since the last pull.
  Future<void> syncNow({bool full = false}) async {
    if (!canSync) return;
    await store.sync(session.api, full: full, resolve: _resolve);
  }

  /// The contents row for [filename], from the volume's (cached) contents.
  Future<Map<String, String>?> _resolve(String sku, String filename) async {
    try {
      final rows = jsonDecode(await session.contents(sku));
      if (rows is! List) return null;
      final row = rows.whereType<Map>().where((r) => r['filename'] == filename).firstOrNull;
      if (row == null) return null;
      return pageFields(session.catalog, sku, row.map((k, v) => MapEntry('$k', v)));
    } catch (_) {
      return null;
    }
  }

  void dispose() {
    _soon?.cancel();
    session.removeListener(_onSession);
    _lifecycle.dispose();
  }
}

/// The page fields of a record, from its contents row: what the official app
/// reads from its own copy of the same row.
Map<String, String> pageFields(Catalog catalog, String sku, Map<String, dynamic> row) {
  final book = catalog.bookBySku(sku);
  final volume = catalog.volumeBySku(sku);
  final vilna = bnhString(row['volume_language']) == 'vilna' || book?.lang == 'vilna';
  final tractate = bnhString(row['tractate_name']);
  return {
    'page_id': bnhString(row['id']),
    'toc_name1': bnhString(row['toc_name1']),
    'toc_name2': bnhString(row['toc_name2']),
    'volume_title': [?book?.title, if ((volume?.label ?? '').isNotEmpty) volume!.label].join(' '),
    'volume_tractate_name': tractate.isNotEmpty ? tractate : (book?.title ?? ''),
    'tractate_volume': vilna ? '' : (volume?.label ?? ''),
  };
}

/// The free Vilna edition's volume holding [file]'s daf, for a mark made on
/// the traditional page: the official app files those under the Vilna
/// volume, whichever edition was open. Found through the catalog (the same
/// book in the `vilna` edition, the volume whose span has the daf), not
/// guessed from the sku's spelling.
String? vilnaSkuFor(Catalog catalog, String sku, String file) {
  final book = catalog.bookBySku(sku);
  if (book == null) return null;
  final vilna = book.lang == 'vilna' ? book : catalog.sibling(book, 'vilna');
  if (vilna == null || vilna.volumes.isEmpty) return null;
  final daf = RegExp(r'-(\d+)[ab]\.xml$').firstMatch(file);
  final n = daf == null ? null : int.parse(daf[1]!);
  if (n != null) {
    for (final v in vilna.volumes) {
      final span = v.span;
      if (span != null && n >= span.$1 && n <= span.$2) return v.sku;
    }
  }
  final label = catalog.volumeBySku(sku)?.label;
  for (final v in vilna.volumes) {
    if (label != null && label.isNotEmpty && v.label == label) return v.sku;
  }
  return vilna.volumes.length == 1 ? vilna.volumes.first.sku : null;
}
