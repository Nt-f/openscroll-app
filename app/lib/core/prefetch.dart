import 'catalog.dart';
import 'daily_learning.dart';
import 'schedules.dart';
import 'storage.dart' show FileState;
import 'toc.dart';

/// The store refused a volume: the account does not own it.
class PrefetchRefused implements Exception {
  const PrefetchRefused(this.sku);
  final String sku;
  @override
  String toString() => 'Refused: $sku';
}

/// What the planner reads, so it runs against a fake in tests and against
/// the content store (online or not) in the app.
abstract interface class PrefetchSource {
  /// A volume's contents: fetched if it must be and can be, else the stored
  /// copy; null when neither is to be had now. Throws [PrefetchRefused] when
  /// the store refuses it.
  Future<List<TocEntry>?> contents(String sku);

  Future<FileState> state(String name);
}

/// One file a coming day's reading needs, under the volume it belongs to.
class PrefetchFile {
  const PrefetchFile(this.name, this.sku, this.day, {this.optional = false});
  final String name, sku;

  /// The earliest day in the window that needs it.
  final DateTime day;

  /// Fetched if it can be, but the reading opens without it (a traditional
  /// page's translation, which the free Vilna edition does without).
  final bool optional;

  @override
  String toString() => '$name@${dayKey(day)}';
}

class PrefetchPlan {
  PrefetchPlan({required this.wanted, required this.toFetch, required this.absent, required this.unresolved});

  /// Every file the window's readings open, earliest day first, each once.
  final List<PrefetchFile> wanted;

  /// Those not stored, or stored but due for a refresh.
  final List<PrefetchFile> toFetch;

  /// Those not stored at all, and needed: what would fail to open offline.
  final List<PrefetchFile> absent;

  /// Readings whose files could not be worked out — their contents were
  /// neither stored nor reachable.
  final int unresolved;

  /// Whether every reading in the window would open with no connection.
  bool get readyOffline => absent.isEmpty && unresolved == 0;
}

/// Works out which files the next [days] days of learning need (today
/// first), and which of them are not yet here.
///
/// Programmes resolve exactly as the reader resolves them when one is opened
/// ([resolveReading], over [editions] in order), so what is fetched ahead is
/// what will open. Custom schedules already name their files. A volume the
/// store refused ([access] false) is never asked for again; one refused now
/// is reported to [noteAccess]. [companions] adds files a section opens
/// beside its own — the traditional page's PDF and map, and optionally its
/// translation — when the shelf shows that page.
Future<PrefetchPlan> planPrefetch({
  required DateTime today,
  required int days,
  required Catalog catalog,
  required List<(Category, DailyReading)> Function(DateTime day) readings,
  required List<String?> Function(Category category) editions,
  required List<LearningSchedule> schedules,
  required bool Function(String calendar, DateTime day) isDone,
  required Map<String, bool> access,
  required PrefetchSource source,
  List<({String name, bool optional})> Function(String categoryId, String file)? companions,
  void Function(String sku, bool ok)? noteAccess,
}) async {
  final start = dateOnly(today);
  final refused = {for (final e in access.entries) if (!e.value) e.key};
  final wanted = <String, PrefetchFile>{};
  var unresolved = 0;

  // One volume's contents serve every day that reads from it.
  final tocs = <String, Future<List<TocEntry>?>>{};
  Future<List<TocEntry>?> contentsOf(String sku) => tocs.putIfAbsent(sku, () async {
        try {
          final toc = await source.contents(sku);
          if (toc != null) noteAccess?.call(sku, true);
          return toc;
        } on PrefetchRefused {
          refused.add(sku);
          noteAccess?.call(sku, false);
          rethrow;
        }
      });

  void want(String category, String sku, Iterable<String> files, DateTime day) {
    for (final f in files) {
      if (f.isEmpty) continue;
      for (final c in [(name: f, optional: false), ...?companions?.call(category, f)]) {
        final had = wanted[c.name];
        // Earliest day wins; needed anywhere is needed.
        if (had == null || (had.optional && !c.optional)) {
          wanted[c.name] = PrefetchFile(c.name, sku, had?.day ?? day, optional: c.optional);
        }
      }
    }
  }

  final engines = [
    for (final s in schedules)
      if (!s.paused) ScheduleEngine(s, isDoneOn: (d) => isDone(s.calendar, d), today: start),
  ];

  for (var i = 0; i < days; i++) {
    final day = DateTime(start.year, start.month, start.day + i);

    for (final (category, reading) in readings(day)) {
      var unavailable = false;
      final found = await resolveReading(
        catalog,
        category,
        reading,
        editions: editions(category),
        skip: refused.contains,
        contents: (sku) async {
          final toc = await contentsOf(sku);
          if (toc == null) {
            unavailable = true;
            throw StateError('No contents for $sku');
          }
          return toc;
        },
      );
      if (found.opened) {
        want(category.id, found.volume!.sku, found.entries.map((e) => e.filename), day);
      } else if (unavailable) {
        // Not one the account was refused: one this device cannot reach yet.
        unresolved++;
      }
    }

    for (final e in engines) {
      final a = e.assignmentFor(day);
      if (a == null) continue;
      for (final unit in a.units) {
        if (refused.contains(unit.sku)) continue;
        try {
          // The reader needs the volume's contents to open any of it.
          if (await contentsOf(unit.sku) == null) {
            unresolved++;
            continue;
          }
        } on PrefetchRefused {
          continue;
        }
        want(e.schedule.category, unit.sku, unit.files, day);
      }
    }
  }

  final toFetch = <PrefetchFile>[];
  final absent = <PrefetchFile>[];
  for (final f in wanted.values) {
    switch (await source.state(f.name)) {
      case FileState.fresh:
        break;
      case FileState.stale:
        toFetch.add(f);
      case FileState.absent:
        toFetch.add(f);
        if (!f.optional) absent.add(f);
    }
  }
  return PrefetchPlan(wanted: wanted.values.toList(), toFetch: toFetch, absent: absent, unresolved: unresolved);
}
