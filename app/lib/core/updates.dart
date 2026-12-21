import 'dart:convert';

import 'api.dart';
import 'storage.dart';

// ── How the server says a file changed ─────────────────────────────────────
//
// Every file the API serves carries a `date_modified`, and every row of a
// volume's contents carries `file_date_modified`, the same date for the
// file that row names. (Checked against the live API: asking `file` with
// `since_date` set to a row's `file_date_modified` answers `{"total":0}`.)
// So one request for a volume's contents says which of its files changed,
// without asking for any of them.
//
// `page` with a `since_date` is no help here: it filters on the row's own
// date, not the file's — a volume whose file changed in 2025 answers
// nothing since 2023 — and its answer is not the whole contents, so it must
// never be stored as them.
//
// Dates are the server's own strings ("2026-04-30 14:44:32", in whatever
// zone the server keeps), compared as strings (the format sorts) and sent
// back verbatim. The device's clock is used only for files stored before
// dates were kept: see [heldDate].

/// How far before a file's fetch time its server date may be and the copy
/// still be taken as that version. The server's zone is unknown; a day
/// covers any of them.
const legacySlack = Duration(days: 1);

/// [time] as the server writes dates, in UTC.
String serverStamp(DateTime time) {
  final t = time.toUtc();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${t.year.toString().padLeft(4, '0')}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
}

/// The newest server date the stored copy of a file can be vouched for.
///
/// Its own `date_modified` when it was stored with one. A file stored before
/// dates were kept has only its fetch time: what it holds is at least the
/// version of a day before that ([legacySlack]). Erring early only costs a
/// `since_date` request that may bring the file again — never a missed
/// update, and never every old file flagged at once.
String? heldDate({String? served, int? fetchedAt}) {
  if (served != null && served.isNotEmpty) return served;
  if (fetchedAt == null) return null;
  return serverStamp(DateTime.fromMillisecondsSinceEpoch(fetchedAt).subtract(legacySlack));
}

/// What changed on the server in one downloaded volume.
class VolumeChanges {
  const VolumeChanges({
    required this.sku,
    this.changed = const {},
    this.current = const {},
    this.added = const [],
    this.needsExtras = false,
  });

  factory VolumeChanges.fromJson(Map<String, dynamic> j) => VolumeChanges(
        sku: '${j['sku']}',
        changed: _strings(j['changed']),
        current: _strings(j['current']),
        added: [for (final n in (j['added'] as List? ?? const [])) '$n'],
        needsExtras: j['needsExtras'] == true,
      );

  static Map<String, String> _strings(Object? m) => m is Map ? m.map((k, v) => MapEntry('$k', '$v')) : const {};

  final String sku;

  /// Stored files the server has a newer copy of, each with the date of the
  /// copy held: sent as `since_date`, so a file that turns out unchanged
  /// costs a few bytes.
  final Map<String, String> changed;

  /// The server's date for each changed file, recorded once it is fetched.
  final Map<String, String> current;

  /// Files the contents list now that are not on the device.
  final List<String> added;

  /// Downloaded before diagrams and cited passages were fetched with a
  /// volume (core/extras.dart): an update fetches them.
  final bool needsExtras;

  bool get any => changed.isNotEmpty || added.isNotEmpty || needsExtras;
  int get files => changed.length + added.length;

  Map<String, dynamic> toJson() => {
        'sku': sku,
        'changed': changed,
        'current': current,
        'added': added,
        'needsExtras': needsExtras,
      };
}

/// Compares a volume's contents as the server has them now ([rows]) and the
/// dates of its files kept apart ([extraDates], from `extra_files`) with
/// what is stored. [adopt] hears of stored files with no date of their own
/// that turned out current, with the server's date for them, so the next
/// check (and the 30-day refresh) can ask by date.
VolumeChanges diffVolume({
  required String sku,
  required List<dynamic> rows,
  Map<String, String> extraDates = const {},
  required bool Function(String name) isStored,
  required String? Function(String name) servedDate,
  required int? Function(String name) fetchedAt,
  bool needsExtras = false,
  void Function(String name, String date)? adopt,
}) {
  // A file named by several rows has one date; take the newest seen.
  final dates = <String, String>{};
  final order = <String>[];
  for (final row in rows) {
    if (row is! Map) continue;
    final name = row['filename'];
    if (name is! String || name.isEmpty) continue;
    if (!dates.containsKey(name)) order.add(name);
    final date = row['file_date_modified'];
    final had = dates[name] ?? '';
    dates[name] = date is String && date.compareTo(had) > 0 ? date : had;
  }
  final changed = <String, String>{}, current = <String, String>{};
  final added = <String>[];
  void compare(String name, String date) {
    // No date from the server says nothing changed.
    if (date.isEmpty) return;
    final served = servedDate(name);
    final held = heldDate(served: served, fetchedAt: fetchedAt(name));
    if (held == null) return;
    if (date.compareTo(held) > 0) {
      changed[name] = held;
      current[name] = date;
    } else if (served == null) {
      adopt?.call(name, date);
    }
  }

  for (final name in order) {
    if (!isStored(name)) {
      added.add(name);
    } else {
      compare(name, dates[name]!);
    }
  }
  for (final MapEntry(key: name, value: date) in extraDates.entries) {
    if (!dates.containsKey(name) && isStored(name)) compare(name, date);
  }
  return VolumeChanges(sku: sku, changed: changed, current: current, added: added, needsExtras: needsExtras);
}

/// The contents rows of [sku] as the server has them now. Throws when the
/// server refuses or cannot be reached; null for an answer with no rows,
/// which is never taken as "the volume is empty now".
Future<List<dynamic>?> freshContents(ArtScrollApi api, String sku) async {
  final rows = jsonDecode(await api.getContents(sku));
  return rows is List && rows.isNotEmpty ? rows : null;
}

/// The `extra_files` dates of [sku], when it has stored files kept apart
/// from its contents to compare them with; nothing otherwise (one request
/// fewer per volume) or when the server will not say.
Future<Map<String, String>> extraDatesFor(ContentStore store, ArtScrollApi api, String sku) async {
  if (store.extrasOf(sku).isEmpty) return const {};
  try {
    return await api.getExtraFiles(sku);
  } catch (_) {
    return const {};
  }
}

/// Checks one downloaded volume: one request for its contents (and one for
/// its extra files when it has any), no file fetched, nothing of its
/// contents rewritten. Null when the server answered with nothing to go by.
Future<VolumeChanges?> checkVolume(ContentStore store, ArtScrollApi api, String sku) async {
  final rows = await freshContents(api, sku);
  if (rows == null) return null;
  final extras = await extraDatesFor(store, api, sku);
  final adopted = <String, String>{};
  final changes = store.diff(sku, rows, extraDates: extras, adopt: (n, d) => adopted[n] = d);
  for (final MapEntry(key: name, value: date) in adopted.entries) {
    await store.adoptServedDate(name, date);
  }
  return changes;
}

/// Whether the daily check is due: never run, or run a day ago or more.
bool checkDue(int? lastRunMs, DateTime now) =>
    lastRunMs == null || now.millisecondsSinceEpoch - lastRunMs >= const Duration(days: 1).inMilliseconds || now.millisecondsSinceEpoch < lastRunMs;
