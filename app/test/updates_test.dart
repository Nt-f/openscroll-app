import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openscroll/app.dart';
import 'package:openscroll/core/api.dart';
import 'package:openscroll/core/catalog.dart';
import 'package:openscroll/core/daily_learning.dart';
import 'package:openscroll/core/storage.dart';
import 'package:openscroll/core/transport.dart';
import 'package:openscroll/core/updates.dart';
import 'package:openscroll/state/downloads.dart';
import 'package:openscroll/state/session.dart';
import 'package:openscroll/state/settings.dart';
import 'package:openscroll/state/updates.dart';
import 'package:openscroll/ui/downloads_page.dart';
import 'package:openscroll/ui/theme.dart';
import 'package:pointycastle/export.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A server file: its content and its `date_modified`.
class ServerFile {
  ServerFile(this.content, this.date);
  String content;
  String date;
}

/// Serves made-up volumes the way the API does: contents rows carry each
/// file's `file_date_modified`, files carry their `date_modified`, and a
/// file asked for with a `since_date` it has not changed since comes back
/// as nothing.
class FakeApi extends ArtScrollApi {
  FakeApi(this.volumes, this.files, {this.extras = const {}}) : super('0123456789abcdef0123456789abcdef', Transport());
  final Map<String, List<String>> volumes;
  final Map<String, ServerFile> files;

  /// `extra_files` per volume: names of files kept apart from the contents.
  final Map<String, List<String>> extras;

  /// A contents row's date when it differs from the file's own.
  final Map<String, String> rowDates = {};

  int contentsCalls = 0;
  final List<String> fetched = [];
  final List<String> asked = [];
  final Map<String, String> _dates = {};

  @override
  Future<void> registerDevice() async => token = 't';

  @override
  Future<String> getContents(String sku) async {
    contentsCalls++;
    return jsonEncode([
      for (final f in volumes[sku]!) {'filename': f, 'file_date_modified': rowDates[f] ?? files[f]!.date},
    ]);
  }

  @override
  Future<Uint8List> getFile(String filename) async {
    fetched.add(filename);
    final f = files[filename]!;
    _dates[filename] = f.date;
    return Uint8List.fromList(utf8.encode(f.content));
  }

  /// Files that fail to arrive, as a dropped connection would.
  final Set<String> failing = {};

  @override
  Future<Uint8List?> getFileIfChanged(String filename, String since) async {
    asked.add(filename);
    if (failing.contains(filename)) throw const SocketException('down');
    final f = files[filename]!;
    if (f.date.compareTo(since) <= 0) return null;
    return getFile(filename);
  }

  @override
  String? takeServedDate(String filename) => _dates.remove(filename);

  @override
  Future<Map<String, String>> getExtraFiles(String sku) async => {for (final n in extras[sku] ?? const <String>[]) n: files[n]!.date};
}

String _section(String body) => '<section>$body</section>';

const _device = '0123456789abcdef0123456789abcdef';

/// An /api envelope with [payload] encrypted to the device id, as ArtScroll
/// answers.
String _envelope(Object payload) {
  final cipher = PaddedBlockCipherImpl(PKCS7Padding(), CBCBlockCipher(AESEngine()))
    ..init(true, PaddedBlockCipherParameters(ParametersWithIV(KeyParameter(Uint8List.fromList(utf8.encode(_device))), Uint8List(16)), null));
  return jsonEncode({'data': base64.encode(cipher.process(Uint8List.fromList(utf8.encode(jsonEncode(payload)))))});
}

Map<String, dynamic> _fileAnswer(String name, String content, String date) => {
      'total': 1,
      'start': 0,
      'limit': 1,
      'files': [
        {'filename': name, 'date_modified': date, 'base64': base64.encode(const GZipEncoder().encodeBytes(utf8.encode(content)))},
      ],
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('API', () {
    test('a file answer leaves its date for the store, once', () async {
      final api = ArtScrollApi(_device, Transport(client: MockClient((r) async => http.Response(_envelope(_fileAnswer('a.xml', 'A', '2026-05-01 10:00:00')), 200))));
      expect(utf8.decode(await api.getFile('a.xml')), 'A');
      expect(api.takeServedDate('a.xml'), '2026-05-01 10:00:00');
      expect(api.takeServedDate('a.xml'), isNull);
    });

    test('asked with a since_date, {"total":0} is "unchanged", and the date is sent', () async {
      late Map<String, String> sent;
      final api = ArtScrollApi(_device, Transport(client: MockClient((r) async {
        sent = Uri.splitQueryString(r.body);
        return http.Response(_envelope({'total': 0}), 200);
      })));
      expect(await api.getFileIfChanged('a.xml', '2026-05-01 10:00:00'), isNull);
      expect(sent['since_date'], '2026-05-01 10:00:00');
      expect(sent['filename'], 'a.xml');
      expect(sent['limit'], '1');
    });

    test('asked with a since_date, a newer file comes back whole', () async {
      final api = ArtScrollApi(_device, Transport(client: MockClient((r) async => http.Response(_envelope(_fileAnswer('a.xml', 'A2', '2026-05-09 10:00:00')), 200))));
      expect(utf8.decode((await api.getFileIfChanged('a.xml', '2026-05-01 10:00:00'))!), 'A2');
      expect(api.takeServedDate('a.xml'), '2026-05-09 10:00:00');
    });

    test('a batch answers unchanged files as FileUnchanged', () async {
      final api = ArtScrollApi(_device, Transport(client: MockClient((r) async {
        final forms = ((jsonDecode(r.body) as Map)['requests'] as List).cast<String>();
        return http.Response(
          jsonEncode({
            'responses': [
              for (final f in forms)
                {
                  'status': 200,
                  'body': Uri.splitQueryString(f)['since_date'] == '0000-00-00'
                      ? _envelope(_fileAnswer(Uri.splitQueryString(f)['filename']!, 'new', '2026-05-09 10:00:00'))
                      : _envelope({'total': 0}),
                },
            ],
          }),
          200,
        );
      })))
        ..debugForceBatch = true;
      final got = await api.getFilesIfChanged(['a.xml', 'b.xml'], {'b.xml': '2026-05-01 10:00:00'});
      expect(utf8.decode(got['a.xml']! as Uint8List), 'new');
      expect(got['b.xml'], isA<FileUnchanged>());
    });

    test('extra_files pairs each name with its date', () async {
      final api = ArtScrollApi(_device, Transport(client: MockClient((r) async => http.Response(
            _envelope({
              'total': 2,
              'extra_files': ['d1.png', 'd2.png'],
              'extra_files_dates': ['2026-05-06 20:07:20', '2026-05-07 10:00:00'],
            }),
            200,
          ))));
      expect(await api.getExtraFiles('V'), {'d1.png': '2026-05-06 20:07:20', 'd2.png': '2026-05-07 10:00:00'});
    });
  });

  group('diffVolume', () {
    final fetched = DateTime.utc(2026, 6, 1, 12).millisecondsSinceEpoch;
    VolumeChanges diff(List<Map<String, String>> rows, {Map<String, String> served = const {}, Set<String> stored = const {}, Map<String, String>? adopted}) =>
        diffVolume(
          sku: 'V',
          rows: rows,
          isStored: stored.contains,
          servedDate: (n) => served[n],
          fetchedAt: (n) => fetched,
          adopt: adopted == null ? null : (n, d) => adopted[n] = d,
        );

    test('a file whose date matches the stored copy is unchanged', () {
      final c = diff([{'filename': 'a.xml', 'file_date_modified': '2026-05-01 10:00:00'}], served: {'a.xml': '2026-05-01 10:00:00'}, stored: {'a.xml'});
      expect(c.any, isFalse);
    });

    test('a newer date is a change, asked for with the held copy\'s date', () {
      final c = diff([
        {'filename': 'a.xml', 'file_date_modified': '2026-05-02 09:00:00'},
        {'filename': 'b.xml', 'file_date_modified': '2026-05-01 10:00:00'},
      ], served: {'a.xml': '2026-05-01 10:00:00', 'b.xml': '2026-05-01 10:00:00'}, stored: {'a.xml', 'b.xml'});
      expect(c.changed, {'a.xml': '2026-05-01 10:00:00'});
      expect(c.current, {'a.xml': '2026-05-02 09:00:00'});
      expect(c.added, isEmpty);
    });

    test('a file the contents newly name is added', () {
      final c = diff([{'filename': 'new.xml', 'file_date_modified': '2020-01-01 00:00:00'}]);
      expect(c.added, ['new.xml']);
      expect(c.files, 1);
    });

    test('a file stored without a date is current if dated well before it was fetched', () {
      final adopted = <String, String>{};
      final c = diff([
        {'filename': 'old.xml', 'file_date_modified': '2026-05-01 10:00:00'},
        // Within a day of the fetch: the server's zone is unknown, so it
        // could be newer than what was fetched.
        {'filename': 'near.xml', 'file_date_modified': '2026-06-01 02:00:00'},
      ], stored: {'old.xml', 'near.xml'}, adopted: adopted);
      expect(c.changed.keys, ['near.xml']);
      expect(c.changed['near.xml'], '2026-05-31 12:00:00');
      expect(adopted, {'old.xml': '2026-05-01 10:00:00'});
    });

    test('rows with no date say nothing changed', () {
      expect(diff([{'filename': 'a.xml'}], stored: {'a.xml'}).any, isFalse);
    });

    test('the dates persist and read back', () {
      const c = VolumeChanges(sku: 'V', changed: {'a': '1'}, current: {'a': '2'}, added: ['b'], needsExtras: true);
      final back = VolumeChanges.fromJson(jsonDecode(jsonEncode(c.toJson())) as Map<String, dynamic>);
      expect(back.changed, c.changed);
      expect(back.current, c.current);
      expect(back.added, c.added);
      expect(back.needsExtras, isTrue);
    });

    test('once a day', () {
      final now = DateTime(2026, 11, 19, 9);
      expect(checkDue(null, now), isTrue);
      expect(checkDue(now.subtract(const Duration(hours: 23)).millisecondsSinceEpoch, now), isFalse);
      expect(checkDue(now.subtract(const Duration(hours: 24)).millisecondsSinceEpoch, now), isTrue);
      // A clock set back is not "checked in the future".
      expect(checkDue(now.add(const Duration(hours: 2)).millisecondsSinceEpoch, now), isTrue);
    });
  });

  group('store', () {
    late Directory dir;
    late ContentStore store;
    late FakeApi api;

    setUpAll(() async {
      dir = await Directory.systemTemp.createTemp('updates_test');
      Hive.init(dir.path);
    });
    tearDownAll(() async {
      await Hive.close();
      await dir.delete(recursive: true);
    });

    setUp(() async {
      store = await ContentStore.open(null);
      store.retryDelays = const [Duration.zero, Duration.zero];
      await store.indexed;
      await store.clearAll();
      api = FakeApi({
        'V': ['a.xml', 'b.xml', 'c.xml'],
      }, {
        'a.xml': ServerFile('a1', '2026-05-01 10:00:00'),
        'b.xml': ServerFile('b1', '2026-05-01 10:00:00'),
        'c.xml': ServerFile('c1', '2026-05-01 10:00:00'),
        'new.xml': ServerFile('n1', '2026-05-03 10:00:00'),
      });
    });

    test('a download keeps the server date of every file', () async {
      await store.download(api, ['V']);
      expect(store.servedDate('a.xml'), '2026-05-01 10:00:00');
      expect(store.servedDate('c.xml'), '2026-05-01 10:00:00');
    });

    test('a check fetches no files and finds nothing when nothing changed', () async {
      await store.download(api, ['V']);
      await store.markExtrasDone('V');
      api.fetched.clear();
      final c = await checkVolume(store, api, 'V');
      expect(c!.any, isFalse);
      expect(api.fetched, isEmpty);
      expect(api.asked, isEmpty);
    });

    test('a check finds what changed; the update fetches only that', () async {
      await store.download(api, ['V']);
      await store.markExtrasDone('V');
      api.files['b.xml']!
        ..content = 'b2'
        ..date = '2026-05-09 10:00:00';
      api.volumes['V']!.add('new.xml');
      api.fetched.clear();

      final c = (await checkVolume(store, api, 'V'))!;
      expect(c.changed.keys, ['b.xml']);
      expect(c.added, ['new.xml']);
      expect(api.fetched, isEmpty, reason: 'checking fetches nothing');
      // Nor does it touch the stored contents: the volume is as it was.
      expect(store.volumeFiles('V'), ['a.xml', 'b.xml', 'c.xml']);

      final result = await store.download(api, ['V'], refresh: true);
      expect(result.ok, isTrue);
      expect(api.fetched.toSet(), {'b.xml', 'new.xml'});
      expect(api.asked, ['b.xml'], reason: 'the changed file is asked for by date');
      expect(await store.readText('b.xml'), 'b2');
      expect(await store.readText('a.xml'), 'a1');
      expect(store.servedDate('b.xml'), '2026-05-09 10:00:00');
      expect(store.volumeFiles('V'), contains('new.xml'));

      // And afterwards it is current.
      expect((await checkVolume(store, api, 'V'))!.any, isFalse);
    });

    test('a file stored without a date, long before its last change, is adopted with no request', () async {
      await store.download(_Undated(api), ['V']);
      await store.markExtrasDone('V');
      expect(store.servedDate('a.xml'), isNull);
      api.fetched.clear();
      // Fetched today; the server dates it in May: the copy is that one.
      expect((await checkVolume(store, api, 'V'))!.any, isFalse);
      expect(api.fetched, isEmpty);
      expect(api.asked, isEmpty);
      expect(store.servedDate('a.xml'), '2026-05-01 10:00:00');
    });

    test('a file the contents call changed but the server does not costs no download', () async {
      await store.download(api, ['V']);
      await store.markExtrasDone('V');
      // The contents row moves on; the file itself does not.
      api.rowDates['c.xml'] = '2026-05-20 10:00:00';
      api.fetched.clear();
      final result = await store.download(api, ['V'], refresh: true);
      expect(result.ok, isTrue);
      expect(api.asked, ['c.xml']);
      expect(api.fetched, isEmpty);
      expect(await store.readText('c.xml'), 'c1');
      // Recorded as the contents' date, so it is not asked for again.
      expect(store.servedDate('c.xml'), '2026-05-20 10:00:00');
      expect((await checkVolume(store, api, 'V'))!.any, isFalse);
    });

    test('changed diagrams kept apart from the contents are found by their own dates', () async {
      api = FakeApi({
        'V': ['a.xml'],
      }, {
        'a.xml': ServerFile(_section('<img src="app_images/d1.png"/>'), '2026-05-01 10:00:00'),
        'd1.png': ServerFile('png1', '2026-05-01 10:00:00'),
      }, extras: {
        'V': ['d1.png'],
      });
      await store.download(api, ['V']);
      await store.claimExtras('V', ['d1.png']);
      await store.fetchFiles(api, ['d1.png'], storeAs: StoreAs.download);
      expect(store.servedDate('d1.png'), '2026-05-01 10:00:00');
      api.files['d1.png']!
        ..content = 'png2'
        ..date = '2026-05-10 10:00:00';
      final c = (await checkVolume(store, api, 'V'))!;
      expect(c.changed.keys, ['d1.png']);
      api.fetched.clear();
      await store.download(api, ['V'], refresh: true);
      expect(api.fetched, ['d1.png']);
      expect(await store.readText('d1.png'), 'png2');
    });

    test('a volume downloaded before extras were fetched needs them', () async {
      await store.download(api, ['V']);
      // The daily prefetch claims the diagrams of the few sections it
      // fetched: that is not the volume's pass.
      await store.claimExtras('V', ['d9.png']);
      final c = (await checkVolume(store, api, 'V'))!;
      expect(c.needsExtras, isTrue);
      expect(c.any, isTrue);
      expect(c.files, 0);
      await store.markExtrasDone('V');
      expect((await checkVolume(store, api, 'V'))!.any, isFalse);
    });

    test('an update that rewrites a file drops the volume\'s search index', () async {
      await store.download(api, ['V']);
      await store.markExtrasDone('V');
      await store.saveDerived('search:V', {'v': 1});
      await store.download(api, ['V'], refresh: true);
      expect(await store.loadDerived('search:V'), isNotNull, reason: 'nothing changed');
      api.files['a.xml']!
        ..content = 'a2'
        ..date = '2026-05-09 10:00:00';
      await store.download(api, ['V'], refresh: true);
      expect(await store.loadDerived('search:V'), isNull);
    });

    test('pending updates persist, and go with the volume', () async {
      await store.download(api, ['V']);
      await store.setPendingUpdate(const VolumeChanges(sku: 'V', added: ['x.xml']));
      expect(store.pendingUpdates.keys, ['V']);
      await store.delete('V');
      expect(store.pendingUpdates, isEmpty);
    });
  });

  group('Updates', () {
    late Directory dir;
    late ContentStore store;
    late FakeApi api;
    late Session session;
    late Settings settings;
    late SharedPreferences prefs;
    late Downloads downloads;
    late DateTime now;

    setUpAll(() async {
      dir = await Directory.systemTemp.createTemp('updates_state_test');
      Hive.init(dir.path);
    });
    tearDownAll(() async {
      await Hive.close();
      await dir.delete(recursive: true);
    });

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      settings = Settings(prefs)
        ..fetchSefaria = false
        // The banner's tests; the automatic ones turn it on.
        ..autoUpdate = false;
      store = await ContentStore.open(null);
      store.retryDelays = const [Duration.zero, Duration.zero];
      await store.indexed;
      await store.clearAll();
      api = FakeApi({
        'V': ['a.xml'],
      }, {
        'a.xml': ServerFile(_section('<img src="app_images/d1.png"/>'), '2026-05-01 10:00:00'),
        'd1.png': ServerFile('png', '2026-05-01 10:00:00'),
      });
      session = Session(prefs: prefs, settings: settings, store: store, catalog: Catalog(const []), learning: await LearningTable.load());
      session.api = api;
      await session.connect();
      downloads = Downloads(session);
      now = DateTime(2026, 11, 19, 9);
      // Downloaded as before extras: no diagrams, no mark.
      await store.download(api, ['V']);
    });

    Updates make() => Updates(prefs: prefs, session: session, settings: settings, downloads: downloads, clock: () => now);

    test('the launch check runs at most once a day', () async {
      final updates = make();
      await updates.maybeCheck();
      expect(api.contentsCalls, 2, reason: 'the download, then the check');
      expect(updates.lastCheck, now.millisecondsSinceEpoch);
      expect(updates.maybeCheck(), isNull);
      now = now.add(const Duration(hours: 20));
      expect(updates.maybeCheck(), isNull);
      now = now.add(const Duration(hours: 5));
      await updates.maybeCheck();
      expect(api.contentsCalls, 3);
      updates.dispose();
    });

    test('off in settings, or offline, it does not run; by hand it does', () async {
      settings.checkUpdates = false;
      final updates = make();
      expect(updates.maybeCheck(), isNull);
      await updates.check();
      expect(api.contentsCalls, 2);
      settings.checkUpdates = true;
      now = now.add(const Duration(days: 2));
      session.state = SessionState.offline;
      expect(updates.maybeCheck(), isNull);
      updates.dispose();
    });

    test('installed automatically: a check queues what it found, and the banner stays empty', () async {
      await store.markExtrasDone('V');
      settings.autoUpdate = true;
      final updates = make();
      api.files['a.xml']!.date = '2026-05-09 10:00:00';
      await updates.check(background: true);
      expect(updates.count, 0, reason: 'applied, not offered');
      expect(downloads.jobFor('V'), isNotNull);
      while (downloads.busy) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(api.fetched.where((f) => f == 'a.xml').length, 2, reason: 'the download, then the update');
      expect(store.pendingUpdates, isEmpty);
      updates.dispose();
    });

    test('installed automatically, a failure is not retried until the next check', () async {
      await store.markExtrasDone('V');
      settings.autoUpdate = true;
      final updates = make();
      api.files['a.xml']!.date = '2026-05-09 10:00:00';
      api.failing.add('a.xml');
      await updates.check();
      while (downloads.busy) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(downloads.busy, isFalse, reason: 'no job queued again on its own');
      expect(updates.count, 1, reason: 'back in the banner');
      updates.dispose();
    });

    test('a check cut short is not stamped as the day\'s', () async {
      final updates = make();
      api.volumes.remove('V'); // the contents request throws
      await updates.check(background: true);
      expect(updates.lastCheck, isNull);
      updates.dispose();
    });

    test('backfill: an old download is offered its diagrams, and Update fetches them', () async {
      final updates = make();
      await updates.check();
      expect(updates.count, 1);
      expect(updates.of('V')!.needsExtras, isTrue);
      expect(store.isStored('d1.png'), isFalse);

      updates.applyAll();
      expect(updates.count, 0);
      while (downloads.busy) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(store.isStored('d1.png'), isTrue, reason: 'the second phase ran');
      expect(store.extrasDone('V'), isTrue);
      expect(store.pendingUpdates, isEmpty);
      // Nothing more to offer: the files were current all along.
      expect(api.fetched.where((f) => f == 'a.xml').length, 1);
      now = now.add(const Duration(days: 1));
      await updates.check();
      expect(updates.count, 0);
      expect(updates.upToDate, isTrue);
      updates.dispose();
    });

    test('an update that fails comes back to the banner when the queue is done', () async {
      await store.markExtrasDone('V');
      final updates = make();
      api.files['a.xml']!.date = '2026-05-09 10:00:00';
      api.failing.add('a.xml');
      await updates.check();
      expect(updates.count, 1);
      updates.applyAll();
      expect(updates.count, 0);
      while (downloads.busy) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await Future<void>.delayed(Duration.zero);
      expect(updates.count, 1);
      updates.dispose();
    });

    testWidgets('the Offline page shows the banner, and Update all applies it', (tester) async {
      late Updates updates;
      await tester.runAsync(() async {
        updates = make();
        await updates.check();
      });
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final onError = FlutterError.onError;
      FlutterError.onError = (details) {
        // The test font's glyphs are full em squares; see l10n_test.
        if (details.exceptionAsString().contains('RenderFlex overflowed')) return;
        onError?.call(details);
      };
      addTearDown(() => FlutterError.onError = onError);
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: settings),
          ChangeNotifierProvider.value(value: session),
          ChangeNotifierProvider.value(value: downloads),
          ChangeNotifierProvider.value(value: updates),
        ],
        child: MaterialApp(
          theme: buildTheme(Paper.light(0), Brightness.light),
          localizationsDelegates: localizationsDelegates,
          supportedLocales: supportedLocales,
          home: const Scaffold(body: DownloadsPage()),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('1 update available'), findsOneWidget);
      // Tapped in real time: the job it starts writes to the store, whose
      // I/O cannot finish under the widget test's fake clock.
      await tester.runAsync(() async {
        await tester.tap(find.text('Update all'));
        expect(downloads.jobs.single.refresh, isTrue);
        while (downloads.busy) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('1 update available'), findsNothing);
      expect(store.isStored('d1.png'), isTrue);
      expect(tester.takeException(), isNull);
    });

    test('what a check found survives a relaunch', () async {
      final updates = make();
      await updates.check();
      updates.dispose();
      final again = make();
      expect(again.count, 1);
      again.dispose();
    });
  });
}

/// [FakeApi] as the store saw files before it kept their dates: none.
class _Undated extends FakeApi {
  _Undated(FakeApi of) : super(of.volumes, of.files);

  @override
  String? takeServedDate(String filename) => null;
}
