import 'dart:convert';
import 'dart:math';

/// Bookmarks, notes, highlights and ribbons ("BNH"), as ArtScroll's own sync
/// service stores them.
///
/// The shapes here are the official Android app's, field for field
/// (`p036s/g.java`, `p032q/b.java` in its decompiled client): a record that
/// looks like theirs is one the official app shows, edits and syncs back.

/// What a record is.
enum BnhKind {
  bookmark('B'),
  note('N'),
  highlight('H'),
  ribbon('R');

  const BnhKind(this.code);
  final String code;

  static BnhKind? fromCode(String code) {
    for (final k in values) {
      if (k.code == code) return k;
    }
    return null;
  }
}

/// The keys of `set_bookmark`'s `bookmark=` JSON, in the order the official
/// app writes them. Nothing else goes on the wire: the server stamps
/// `date_modified` and `id` itself, and stores a client's `date_modified`
/// verbatim if one is sent, which breaks every cursor after it.
const bnhWireKeys = [
  'bookmark_id',
  'device_id',
  'entity_format',
  'entity_type',
  'filename',
  'record_type',
  'section',
  'sku',
  'text',
  'title',
  'toc_name1',
  'toc_name2',
  'tractate_volume',
  'type',
  'volume_title',
  'volume_tractate_name',
  'entity_id',
  'is_active',
  'page_id',
  'entity_offset_start',
  'entity_offset_end',
  'date_added',
  'highlightcolor_id',
  'icon',
  'category_id',
  'tag_ids',
];

/// A server value as a plain string: the API sends `null` for some empty
/// columns and the official app's own parser turns the word "null" into
/// nothing as well.
String bnhString(Object? v) {
  if (v == null) return '';
  final s = '$v';
  return s == 'null' ? '' : s;
}

/// One BNH record, as this device holds it.
///
/// [fields] is exactly the wire JSON; the rest is bookkeeping that never
/// leaves the device.
class BnhRecord {
  BnhRecord(
    Map<String, String> fields, {
    this.dirty = false,
    this.serverKnown = false,
    this.editedAt = 0,
    this.serverModified = '',
    this.serverRowId = 0,
    this.userId = '',
    this.color = '',
    this.revision = 0,
    this.pushed = '',
  }) : fields = {for (final k in bnhWireKeys) k: fields[k] ?? ''};

  /// A row of `get_bookmark`.
  factory BnhRecord.fromServer(Map<String, dynamic> row) => BnhRecord(
        {for (final k in bnhWireKeys) k: bnhString(row[k])},
        serverKnown: true,
        serverModified: bnhString(row['date_modified']),
        serverRowId: int.tryParse(bnhString(row['id'])) ?? 0,
        userId: bnhString(row['user_id']),
        color: bnhString(row['highlightcolor_color']),
      );

  factory BnhRecord.fromLocal(Map<String, dynamic> j) => BnhRecord(
        {for (final e in ((j['f'] as Map?) ?? const {}).entries) '${e.key}': bnhString(e.value)},
        dirty: j['dirty'] == true,
        serverKnown: j['known'] == true,
        editedAt: (j['edited'] as num?)?.toInt() ?? 0,
        serverModified: bnhString(j['modified']),
        serverRowId: (j['row'] as num?)?.toInt() ?? 0,
        userId: bnhString(j['user']),
        color: bnhString(j['color']),
        revision: (j['rev'] as num?)?.toInt() ?? 0,
        pushed: bnhString(j['pushed']),
      );

  final Map<String, String> fields;

  /// Changed here and not yet accepted by the server.
  bool dirty;

  /// The server has a row with this `bookmark_id`: an upload must say
  /// `exists=1`, or the server appends a second row instead of updating.
  bool serverKnown;

  /// When this device last changed the record (UTC milliseconds).
  int editedAt;

  /// The server's `date_modified` (US Eastern wall time) of the row this
  /// record was last reconciled with: a pull that returns the same stamp
  /// means nobody else has touched it.
  String serverModified;

  /// The server's row id, to break ties between duplicate rows.
  int serverRowId;

  /// The account a server row belongs to.
  String userId;

  /// The highlight colour as hex, kept with the record so it paints even
  /// when the colour table has not been fetched (or no longer has the row).
  String color;

  /// Bumped on every local edit, so an upload that finishes after another
  /// edit does not mark the newer edit as synced.
  int revision;

  /// The wire JSON this device last uploaded: a pulled row that matches it
  /// is this device's own edit coming back, not someone else's.
  String pushed;

  Map<String, dynamic> toLocal() => {
        'f': fields,
        'dirty': dirty,
        'known': serverKnown,
        'edited': editedAt,
        'modified': serverModified,
        'row': serverRowId,
        'user': userId,
        'color': color,
        'rev': revision,
        'pushed': pushed,
      };

  /// The `bookmark=` JSON: the wire keys, all strings, nothing more.
  Map<String, String> toWire() => {for (final k in bnhWireKeys) k: fields[k] ?? ''};

  BnhRecord copy() => BnhRecord.fromLocal(toLocal());

  String get id => fields['bookmark_id']!;
  BnhKind? get kind => BnhKind.fromCode(fields['record_type']!);
  bool get active => fields['is_active'] == '1';
  String get sku => fields['sku']!;
  String get filename => fields['filename']!;
  String get entityId => fields['entity_id']!;
  String get entityType => fields['entity_type']!;
  String get entityFormat => fields['entity_format']!;
  String get title => fields['title']!;
  String get text => fields['text']!;
  String get pageId => fields['page_id']!;
  String get colorId => fields['highlightcolor_id']!;
  String get type => fields['type']!;
  String get dateAdded => fields['date_added']!;
  List<String> get tagIds => [for (final t in fields['tag_ids']!.split(',')) if (t.trim().isNotEmpty) t.trim()];

  /// The ids this record covers: one, or the first and last of a range
  /// (`a:b`, entity_type `range` or `multiple`).
  List<String> get anchorIds {
    final e = entityId;
    if (e.isEmpty) return const [];
    return [for (final p in e.split(':')) if (p.isNotEmpty) p];
  }

  /// Where to land when the record is opened.
  String get landingId => anchorIds.firstOrNull ?? '';

  /// Whether the record is anchored to words of a Vilna page.
  bool get onVilnaWords => entityFormat == 'words';
}

/// A colour of the highlight palette, from `get_highlightcolor`.
class HighlightColor {
  HighlightColor({required this.id, required this.hex, required this.title, this.isDefault = false, this.sortOrder = 0, this.active = true});

  factory HighlightColor.fromServer(Map<String, dynamic> row) => HighlightColor(
        id: bnhString(row['highlight_color_id']),
        hex: bnhString(row['color']).replaceFirst('#', '').toLowerCase(),
        title: bnhString(row['title']),
        isDefault: bnhString(row['is_default']) == '1',
        sortOrder: int.tryParse(bnhString(row['sort_order'])) ?? 0,
        active: bnhString(row['is_active']) != '0',
      );

  factory HighlightColor.fromLocal(Map<String, dynamic> j) => HighlightColor(
        id: bnhString(j['id']),
        hex: bnhString(j['hex']),
        title: bnhString(j['title']),
        isDefault: j['default'] == true,
        sortOrder: (j['sort'] as num?)?.toInt() ?? 0,
        active: j['active'] != false,
      );

  final String id, hex, title;
  final bool isDefault, active;
  final int sortOrder;

  Map<String, dynamic> toLocal() => {'id': id, 'hex': hex, 'title': title, 'default': isDefault, 'sort': sortOrder, 'active': active};

  /// The colour as ARGB, opaque.
  int get argb => 0xff000000 | (int.tryParse(hex, radix: 16) ?? 0xf9f7a9);

  /// Whether [id] names one of [fallbackPalette], made on this device before
  /// any palette was fetched.
  static bool isLocal(String id) => id.startsWith('local-');
}

/// The official app's own starting palette (`AbstractC0678e.w`, and what the
/// server holds for every account that has not changed it), for a device
/// that has never fetched one. Ids are local: on upload a highlight in one
/// of these is moved to the account's colour of the same hex.
final fallbackPalette = [
  HighlightColor(id: 'local-yellow', hex: 'f9f7a9', title: 'Yellow', isDefault: true, sortOrder: 1),
  HighlightColor(id: 'local-pink', hex: 'f9bac7', title: 'Pink', isDefault: true, sortOrder: 2),
  HighlightColor(id: 'local-purple', hex: 'ebb8f0', title: 'Purple', isDefault: true, sortOrder: 3),
  HighlightColor(id: 'local-green', hex: 'b5f7af', title: 'Green', isDefault: true, sortOrder: 4),
  HighlightColor(id: 'local-blue', hex: 'b3c4f0', title: 'Blue', isDefault: true, sortOrder: 5),
];

/// The picker's colours: active rows, one per hex (every device that ever
/// synced seeded its own copy of the defaults), in the account's order.
List<HighlightColor> paletteOf(Iterable<HighlightColor> colors) {
  final byHex = <String, HighlightColor>{};
  for (final c in colors) {
    if (!c.active || c.hex.isEmpty) continue;
    final seen = byHex[c.hex];
    if (seen == null || c.sortOrder < seen.sortOrder) byHex[c.hex] = c;
  }
  final out = byHex.values.toList()..sort((a, b) => a.sortOrder != b.sortOrder ? a.sortOrder.compareTo(b.sortOrder) : a.hex.compareTo(b.hex));
  return out.isEmpty ? fallbackPalette : out;
}

/// A tag or a category: `get_tag` / `get_category` rows have the same shape
/// apart from the name of their id.
class BnhLabel {
  BnhLabel({required this.id, required this.title, this.active = true});

  factory BnhLabel.fromServer(Map<String, dynamic> row, String idKey) =>
      BnhLabel(id: bnhString(row[idKey]), title: bnhString(row['title']), active: bnhString(row['is_active']) != '0');

  factory BnhLabel.fromLocal(Map<String, dynamic> j) => BnhLabel(id: bnhString(j['id']), title: bnhString(j['title']), active: j['active'] != false);

  final String id, title;
  final bool active;

  Map<String, dynamic> toLocal() => {'id': id, 'title': title, 'active': active};
}

/// Reduces `get_bookmark` rows to one per `bookmark_id`.
///
/// The server keeps every row ever appended for an id (an upload without
/// `exists=1` adds one), so the same id can come back several times. The
/// latest `date_modified` wins, then the highest row id. Rows with no id
/// at all are skipped: there is nothing to reconcile them with.
Map<String, BnhRecord> reduceRows(Iterable<Map<String, dynamic>> rows) {
  final out = <String, BnhRecord>{};
  for (final row in rows) {
    final r = BnhRecord.fromServer(row);
    if (r.id.isEmpty) continue;
    final seen = out[r.id];
    if (seen == null || _newer(r, seen)) out[r.id] = r;
  }
  return out;
}

bool _newer(BnhRecord a, BnhRecord b) {
  final c = a.serverModified.compareTo(b.serverModified);
  if (c != 0) return c > 0;
  return a.serverRowId > b.serverRowId;
}

/// What a pull does to one record.
enum MergeOutcome { took, keptLocal }

/// Reconciles one server row with this device's copy.
///
/// The server wins, unless this device has an edit it has not uploaded and
/// either nobody else has touched the record since this device last saw it,
/// or the local edit is the later of the two.
(BnhRecord, MergeOutcome) mergeRecord(BnhRecord? local, BnhRecord server) {
  if (local == null || !local.dirty) return (server, MergeOutcome.took);
  // Nobody else has touched it: the row is the one this device last saw, or
  // exactly what this device last sent.
  final untouched = (local.serverModified.isNotEmpty && local.serverModified == server.serverModified) ||
      (local.pushed.isNotEmpty && local.pushed == jsonEncode(server.toWire()));
  final serverAt = easternToUtc(server.serverModified);
  final localWins = untouched || serverAt == null || local.editedAt > serverAt.millisecondsSinceEpoch;
  if (!localWins) return (server, MergeOutcome.took);
  final kept = local.copy()
    ..serverKnown = true
    ..serverModified = server.serverModified
    ..serverRowId = server.serverRowId
    ..userId = server.userId;
  if (kept.color.isEmpty) kept.color = server.color;
  return (kept, MergeOutcome.keptLocal);
}

// ── Time ────────────────────────────────────────────────────────────────────

final _stamp = RegExp(r'^(\d{4})-(\d{2})-(\d{2})[ T](\d{2}):(\d{2}):(\d{2})');

/// A server `date_modified` — US Eastern wall time, `yyyy-MM-dd HH:mm:ss` —
/// as an instant. Measured: rows stamped in November are UTC−5, in August
/// and September UTC−4, so it follows New York's daylight saving.
DateTime? easternToUtc(String stamp) {
  final m = _stamp.firstMatch(stamp);
  if (m == null) return null;
  final p = [for (var i = 1; i <= 6; i++) int.parse(m[i]!)];
  if (p[0] < 1970) return null;
  final wall = DateTime.utc(p[0], p[1], p[2], p[3], p[4], p[5]);
  final offset = _easternDst(wall) ? 4 : 5;
  return wall.add(Duration(hours: offset));
}

/// An instant as the server's Eastern wall time.
String utcToEastern(DateTime instant) {
  final utc = instant.toUtc();
  // Guess standard time, then check the guess against its own wall clock.
  var wall = utc.subtract(const Duration(hours: 5));
  if (_easternDst(wall.add(const Duration(hours: 1)))) wall = utc.subtract(const Duration(hours: 4));
  return formatStamp(wall);
}

/// Daylight saving in the US since 2007: from 2:00 on the second Sunday of
/// March to 2:00 on the first Sunday of November, local time.
bool _easternDst(DateTime wall) {
  final y = wall.year;
  final start = _nthSunday(y, 3, 2).add(const Duration(hours: 2));
  final end = _nthSunday(y, 11, 1).add(const Duration(hours: 2));
  return !wall.isBefore(start) && wall.isBefore(end);
}

DateTime _nthSunday(int year, int month, int n) {
  final first = DateTime.utc(year, month, 1);
  final toSunday = (DateTime.sunday - first.weekday) % 7;
  return first.add(Duration(days: toSunday + 7 * (n - 1)));
}

/// `yyyy-MM-dd HH:mm:ss` of a wall-clock time, as the API writes dates.
String formatStamp(DateTime t) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${t.year.toString().padLeft(4, '0')}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
}

/// The cursor to ask `get_bookmark` from: the newest row seen, less a day.
///
/// A day's margin because the stamp is the server's wall clock and a row
/// written around a pull can carry a stamp older than the newest one already
/// seen; re-reading a day of rows is cheap, and the merge is idempotent.
String pullCursor(String newestSeen) {
  final m = _stamp.firstMatch(newestSeen);
  if (m == null) return '0000-00-00';
  final p = [for (var i = 1; i <= 6; i++) int.parse(m[i]!)];
  final back = DateTime.utc(p[0], p[1], p[2], p[3], p[4], p[5]).subtract(const Duration(days: 1));
  return formatStamp(back);
}

// ── Ids ─────────────────────────────────────────────────────────────────────

/// A new `bookmark_id`: a v4 UUID in capitals, as the official app's newer
/// records carry (older ones are lower case; both are kept as sent).
String newBnhId([Random? random]) {
  final r = random ?? Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join().toUpperCase();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

/// `date_added` as the official app writes it: the device's own wall clock.
String localStamp([DateTime? now]) => formatStamp(now ?? DateTime.now());

/// Expands an anchor range over [order] (a document's ids in reading order):
/// `a:b` covers everything from a to b; a single id covers itself. Ids not
/// in [order] are returned as they are, so a phrase the renderer does not
/// know still resolves on its own.
List<String> expandAnchor(List<String> anchorIds, List<String> order) {
  if (anchorIds.length < 2) return anchorIds;
  final a = order.indexOf(anchorIds.first);
  final b = order.indexOf(anchorIds.last);
  if (a < 0 || b < 0) return anchorIds;
  final (lo, hi) = a <= b ? (a, b) : (b, a);
  return order.sublist(lo, hi + 1);
}

// ── Service ─────────────────────────────────────────────────────────────────

/// What `set_bookmark` answered.
class BnhReply {
  const BnhReply({this.dateModified = '', this.rowId = '', this.unmodified = false});

  /// The stamp the server gave the row. Unlike the rows `get_bookmark`
  /// returns this one is UTC, so it is not comparable with them and is never
  /// used as a cursor.
  final String dateModified;
  final String rowId;

  /// `ERROR_UNMODIFIED_SYNC_OBJECT`: the server already had exactly this.
  final bool unmodified;
}

/// The sync calls, apart from transport: [ArtScrollApi] speaks them to the
/// server, tests to a fake.
abstract interface class BnhApi {
  /// Rows changed since [since] (server wall time); everything for the default.
  Future<List<Map<String, dynamic>>> getBookmarks({String since = '0000-00-00'});
  Future<List<Map<String, dynamic>>> getHighlightColors();
  Future<List<Map<String, dynamic>>> getTags();
  Future<List<Map<String, dynamic>>> getCategories();

  /// Uploads one record. [exists] is required, never defaulted: without it
  /// the server appends a duplicate row rather than updating the one it has.
  Future<BnhReply> setBookmark(Map<String, String> wire, {required bool exists});
}
