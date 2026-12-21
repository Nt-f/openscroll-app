import 'package:flutter_test/flutter_test.dart';
import 'package:openscroll/core/catalog.dart';
import 'package:openscroll/core/daily_learning.dart';
import 'package:openscroll/core/prefetch.dart';
import 'package:openscroll/core/schedules.dart';
import 'package:openscroll/core/storage.dart' show FileState;
import 'package:openscroll/core/toc.dart';

/// 2026-11-15 is a Sunday.
final sunday = DateTime(2026, 11, 15);
DateTime day(int offset) => DateTime(sunday.year, sunday.month, sunday.day + offset);

final bavli = categoryById('talmud-bavli')!;

CatalogBook book(String lang, String sku) => CatalogBook.fromJson({
      'id': 'shabbos-$lang',
      'slug': 'shabbos',
      'category': 'talmud-bavli',
      'lang': lang,
      'title': 'Shabbos',
      'volumes': [
        {'sku': sku, 'span': [2, 40]},
      ],
    });

final catalog = Catalog([book('english', 'EN'), book('hebrew', 'HE')]);

/// A volume's contents: one file per amud, `prefix-2a.xml` … `prefix-40b.xml`.
List<TocEntry> dafToc(String prefix) => [
      for (var d = 2; d <= 40; d++)
        for (final a in ['a', 'b']) TocEntry({'toc_name2': 'pg$d$a', 'filename': '$prefix-$d$a.xml', 'page_type': 'text'}),
    ];

/// Daf Yomi starting at daf 10 on [sunday], one daf a day.
List<(Category, DailyReading)> dafYomi(DateTime d) {
  final daf = 10 + d.difference(sunday).inDays;
  return [
    (bavli, DailyReading(calendar: 'dafyomi', label: 'Daf Yomi', reference: 'Shabbos $daf', book: 'Shabbat', position: daf)),
  ];
}

class FakeSource implements PrefetchSource {
  FakeSource({this.tocs = const {}, this.refused = const {}, this.states = const {}});
  final Map<String, List<TocEntry>> tocs;
  final Set<String> refused;
  final Map<String, FileState> states;
  final List<String> asked = [];

  @override
  Future<List<TocEntry>?> contents(String sku) async {
    asked.add(sku);
    if (refused.contains(sku)) throw PrefetchRefused(sku);
    return tocs[sku];
  }

  @override
  Future<FileState> state(String name) async => states[name] ?? FileState.absent;
}

Future<PrefetchPlan> plan(
  FakeSource source, {
  int days = 3,
  List<(Category, DailyReading)> Function(DateTime)? readings,
  List<LearningSchedule> schedules = const [],
  Map<String, bool> access = const {},
  List<({String name, bool optional})> Function(String, String)? companions,
  void Function(String, bool)? noteAccess,
}) =>
    planPrefetch(
      today: sunday,
      days: days,
      catalog: catalog,
      readings: readings ?? dafYomi,
      editions: (_) => const ['english', 'hebrew'],
      schedules: schedules,
      isDone: (_, _) => false,
      access: access,
      source: source,
      companions: companions,
      noteAccess: noteAccess,
    );

LearningSchedule schedule({Set<String>? daysOff, Set<int>? weekdays, bool paused = false, String sku = 'K'}) => LearningSchedule(
      id: 'k',
      name: 'Kitzur',
      bookId: 'kitzur',
      bookTitle: 'Kitzur',
      category: 'halachah',
      kind: UnitKind.siman,
      units: [for (var i = 1; i <= 20; i++) ScheduleUnit(sku: sku, files: ['k-$i.xml'], label: 'Siman $i')],
      start: sunday,
      daysOff: daysOff,
      weekdays: weekdays,
      paused: paused,
    );

List<String> names(Iterable<PrefetchFile> files) => [for (final f in files) f.name];

void main() {
  group('programmes', () {
    test('each day of the window, today first, both amudim of the daf', () async {
      final p = await plan(FakeSource(tocs: {'EN': dafToc('en')}));
      expect(names(p.wanted), ['en-10a.xml', 'en-10b.xml', 'en-11a.xml', 'en-11b.xml', 'en-12a.xml', 'en-12b.xml']);
      expect(p.wanted.first.day, sunday);
      expect(p.wanted.last.day, day(2));
      expect(p.wanted.every((f) => f.sku == 'EN'), isTrue);
    });

    test('the window is exactly the days asked for', () async {
      expect((await plan(FakeSource(tocs: {'EN': dafToc('en')}), days: 1)).wanted, hasLength(2));
      expect((await plan(FakeSource(tocs: {'EN': dafToc('en')}), days: 7)).wanted, hasLength(14));
      expect((await plan(FakeSource(tocs: {'EN': dafToc('en')}), days: 0)).wanted, isEmpty);
    });

    test('a volume already refused is never asked for: the next edition is used', () async {
      final source = FakeSource(tocs: {'EN': dafToc('en'), 'HE': dafToc('he')});
      final p = await plan(source, access: {'EN': false});
      expect(source.asked, isNot(contains('EN')));
      expect(names(p.wanted).first, 'he-10a.xml');
    });

    test('a refusal met now is remembered, and the next edition used', () async {
      final noted = <String, bool>{};
      final source = FakeSource(tocs: {'HE': dafToc('he')}, refused: {'EN'});
      final p = await plan(source, noteAccess: (sku, ok) => noted[sku] = ok);
      expect(noted, {'EN': false, 'HE': true});
      expect(names(p.wanted), everyElement(startsWith('he-')));
      expect(source.asked.where((s) => s == 'EN'), hasLength(1), reason: 'asked once, then skipped on later days');
      expect(p.unresolved, 0, reason: 'a refusal is not ownership missing offline');
    });

    test('nothing owned: nothing wanted, nothing unresolved', () async {
      final p = await plan(FakeSource(refused: {'EN', 'HE'}));
      expect(p.wanted, isEmpty);
      expect(p.unresolved, 0);
      expect(p.readyOffline, isTrue);
    });

    test('contents neither stored nor reachable leave the day unresolved', () async {
      final p = await plan(FakeSource());
      expect(p.wanted, isEmpty);
      expect(p.unresolved, 3);
      expect(p.readyOffline, isFalse);
    });

    test('fresh files are not fetched again; stale ones are, but still open offline', () async {
      final p = await plan(FakeSource(tocs: {'EN': dafToc('en')}, states: {
        'en-10a.xml': FileState.fresh,
        'en-10b.xml': FileState.fresh,
        'en-11a.xml': FileState.stale,
      }));
      expect(names(p.toFetch), ['en-11a.xml', 'en-11b.xml', 'en-12a.xml', 'en-12b.xml']);
      expect(names(p.absent), ['en-11b.xml', 'en-12a.xml', 'en-12b.xml']);
    });

    test('everything stored and fresh is ready offline with nothing to fetch', () async {
      final toc = dafToc('en');
      final p = await plan(FakeSource(tocs: {'EN': toc}, states: {for (final e in toc) e.filename: FileState.fresh}));
      expect(p.toFetch, isEmpty);
      expect(p.readyOffline, isTrue);
    });

    test('a file two days share is wanted once, under the earlier day', () async {
      // A review day re-reads the amud of the day before.
      List<(Category, DailyReading)> review(DateTime d) => [
            (bavli, DailyReading(calendar: 'oraysa', label: 'Oraysa', reference: 'Shabbos 10a', book: 'Shabbos', position: 10, amud: 'a')),
          ];
      final p = await plan(FakeSource(tocs: {'EN': dafToc('en')}), readings: review);
      expect(names(p.wanted), ['en-10a.xml']);
      expect(p.wanted.single.day, sunday);
    });

    test('companions come with the section that opens them', () async {
      final p = await plan(
        FakeSource(tocs: {'EN': dafToc('en')}),
        days: 1,
        companions: (cat, file) => cat == 'talmud-bavli' ? [(name: '$file.pdf', optional: false)] : const [],
      );
      expect(names(p.wanted), ['en-10a.xml', 'en-10a.xml.pdf', 'en-10b.xml', 'en-10b.xml.pdf']);
    });

    test('an optional companion is fetched but does not keep the day from being ready', () async {
      final toc = dafToc('en');
      final p = await plan(
        FakeSource(tocs: {'EN': toc}, states: {for (final e in toc) e.filename: FileState.fresh}),
        days: 1,
        companions: (_, file) => [(name: '$file.eng', optional: true)],
      );
      expect(names(p.toFetch), ['en-10a.xml.eng', 'en-10b.xml.eng']);
      expect(p.absent, isEmpty);
      expect(p.readyOffline, isTrue);
    });

    test('a file needed as a section is not demoted by being optional elsewhere', () async {
      final p = await plan(
        FakeSource(tocs: {'EN': dafToc('en')}),
        days: 1,
        companions: (_, file) => file == 'en-10a.xml' ? [(name: 'en-10b.xml', optional: true)] : const [],
      );
      expect(names(p.absent), ['en-10a.xml', 'en-10b.xml']);
    });
  });

  group('schedules', () {
    test("each learning day's units, contents asked for", () async {
      final source = FakeSource(tocs: {'K': const []});
      final p = await plan(source, readings: (_) => const [], schedules: [schedule()]);
      expect(names(p.wanted), ['k-1.xml', 'k-2.xml', 'k-3.xml']);
      expect(source.asked, ['K']);
    });

    test('days off and non-learning weekdays add nothing', () async {
      // Sunday on, Monday off, Tuesday not a learning weekday, Wednesday on.
      final s = schedule(daysOff: {dayKey(day(1))}, weekdays: {DateTime.sunday, DateTime.monday, DateTime.wednesday});
      final p = await plan(FakeSource(tocs: {'K': const []}), days: 4, readings: (_) => const [], schedules: [s]);
      expect(names(p.wanted), ['k-1.xml', 'k-2.xml']);
      expect(p.wanted.map((f) => f.day), [day(0), day(3)]);
    });

    test('a paused schedule is left alone', () async {
      final p = await plan(FakeSource(tocs: {'K': const []}), readings: (_) => const [], schedules: [schedule(paused: true)]);
      expect(p.wanted, isEmpty);
    });

    test('a refused volume is skipped', () async {
      final p = await plan(FakeSource(tocs: {'K': const []}), readings: (_) => const [], schedules: [schedule()], access: {'K': false});
      expect(p.wanted, isEmpty);
      expect(p.unresolved, 0);
    });

    test('without its contents the volume cannot open offline', () async {
      final p = await plan(FakeSource(), readings: (_) => const [], schedules: [schedule()]);
      expect(p.unresolved, 3);
      expect(p.readyOffline, isFalse);
    });

    test('programmes and schedules together', () async {
      final p = await plan(FakeSource(tocs: {'EN': dafToc('en'), 'K': const []}), days: 1, schedules: [schedule()]);
      expect(names(p.wanted), ['en-10a.xml', 'en-10b.xml', 'k-1.xml']);
    });
  });

  test('editionOrder: shown, then owned, then the rest, each once', () {
    expect(editionOrder(['english', 'french', 'hebrew'], 'hebrew', {'french'}), ['hebrew', 'french', 'english']);
    expect(editionOrder(const [], null, const {}), [null]);
  });
}
