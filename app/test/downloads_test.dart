import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:openscroll/core/api.dart';
import 'package:openscroll/core/catalog.dart';
import 'package:openscroll/core/daily_learning.dart';
import 'package:openscroll/core/entry_codec.dart';
import 'package:openscroll/core/storage.dart';
import 'package:openscroll/core/transport.dart';
import 'package:openscroll/core/workers.dart';
import 'package:openscroll/state/downloads.dart';
import 'package:openscroll/state/session.dart';
import 'package:openscroll/state/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Made-up volumes behind a connection that can be cut.
class _Api extends ArtScrollApi {
  _Api(this.volumes) : super('0123456789abcdef0123456789abcdef', Transport());
  final Map<String, List<String>> volumes;
  bool down = false;

  /// Files that fail this many more times.
  final Map<String, int> flaky = {};
  int inFlight = 0, most = 0;
  final asked = <String>[];

  @override
  Future<void> registerDevice() async {
    if (down) throw const SocketException('down');
    token = 't';
  }

  @override
  Future<String> getContents(String sku) async {
    if (down) throw const SocketException('down');
    if (!volumes.containsKey(sku)) throw ArtScrollApiError('No access to $sku');
    return jsonEncode([for (final f in volumes[sku]!) {'filename': f}]);
  }

  @override
  Future<Uint8List> getFile(String filename) async {
    asked.add(filename);
    most = max(most, ++inFlight);
    await Future<void>.delayed(const Duration(milliseconds: 2));
    inFlight--;
    final left = flaky[filename] ?? 0;
    if (left > 0) flaky[filename] = left - 1;
    if (down || left > 0) throw const SocketException('down');
    return Uint8List.fromList(utf8.encode('$filename ' * 50));
  }
}

int _add((int, int) m) => m.$1 + m.$2;
int _fail(int m) => throw ArtScrollApiError('no $m');

CatalogBook _book(String id, List<String> skus) => CatalogBook(
      id: id,
      slug: id,
      category: 'talmud',
      cat1: '',
      lang: 'en',
      title: id,
      description: '',
      volumes: [for (final s in skus) CatalogVolume(sku: s, label: s, seq: null, range: '', span: null, subtitle: '')],
    );

void main() {
  group('workers', () {
    test('answer, and fail, as the work itself would', () async {
      final all = await Future.wait([for (var i = 0; i < 40; i++) Workers.run(_add, (i, 1), weight: 1 << 20)]);
      expect(all, [for (var i = 0; i < 40; i++) i + 1]);
      await expectLater(Workers.run(_fail, 7, weight: 1 << 20), throwsA(isA<ArtScrollApiError>()));
    });
  });

  group('an entry', () {
    final plain = Uint8List.fromList(utf8.encode([for (var i = 0; i < 4000; i++) 'word$i אבג'].join(' ')));
    final key = Uint8List.fromList(List.generate(32, (i) => i));

    test('made of what the server compressed reads back the same, and is a zlib stream', () {
      final gzip = Uint8List.fromList(GZipCodec(level: 9).encode(plain));
      final z = zlibOfGzip(gzip, plain)!;
      expect(ZLibCodec().decode(z), plain, reason: 'checksum and all, by another reader');
      for (final k in [null, key]) {
        final entry = packEntry((data: plain, gzip: gzip, at: 1700000000000, key: k));
        expect(entryStamp(entry), 1700000000000);
        expect(isSealed(entry), k != null);
        expect(unpackEntry((entry: entry, key: k)), plain);
      }
    });

    test('is compressed afresh when the stream is not this file, or is not a plain gzip', () {
      final other = Uint8List.fromList(GZipCodec().encode(utf8.encode('something else')));
      final cut = Uint8List.fromList(GZipCodec().encode(plain)).sublist(0, 200);
      for (final bad in [other, cut, Uint8List(0), Uint8List(30)]) {
        expect(zlibOfGzip(bad, plain), isNull);
        expect(unpackEntry((entry: packEntry((data: plain, gzip: bad, at: 1, key: key)), key: key)), plain);
      }
      // Named, as a gzip made of a file is: the name is stepped over.
      final named = Uint8List.fromList(const GZipEncoder().encode(plain));
      final body = named.sublist(10);
      final withName = Uint8List.fromList([...named.sublist(0, 3), 8, ...named.sublist(4, 10), ...ascii.encode('a.xml'), 0, ...body]);
      expect(ZLibCodec().decode(zlibOfGzip(withName, plain)!), plain);
    });
  });

  group('the queue', () {
    late Directory dir;
    late SharedPreferences prefs;
    late ContentStore store;
    late Session session;
    late _Api api;

    setUpAll(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      dir = await Directory.systemTemp.createTemp('downloads_test');
      Hive.init(dir.path);
    });
    tearDownAll(() async {
      await Hive.close();
      await dir.delete(recursive: true);
    });

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      store = await ContentStore.open(null);
      await store.indexed;
      await store.clearAll();
      store.retryDelays = const [Duration.zero, Duration.zero];
      api = _Api({
        for (var v = 0; v < 8; v++) 'V$v': [for (var i = 0; i < 20; i++) 'v$v-$i.xml'],
      });
      session = Session(prefs: prefs, settings: Settings(prefs)..fetchSefaria = false, store: store, catalog: Catalog(const []), learning: await LearningTable.load());
      session.api = api;
      await session.connect();
    });

    Future<void> until(bool Function() done) async {
      final end = DateTime.now().add(const Duration(seconds: 10));
      while (!done()) {
        if (DateTime.now().isAfter(end)) fail('it never came');
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    test('several books at once, sharing the requests; each is marked as it is done', () async {
      final d = Downloads(session);
      for (var v = 0; v < 8; v++) {
        d.enqueue('Book $v', ['V$v']);
      }
      expect(d.jobs.where((j) => j.active).length, 3);
      await until(() => !d.busy);
      expect([for (var v = 0; v < 8; v++) d.isDownloaded('V$v')], everyElement(isTrue));
      expect(api.most, greaterThan(6));
      expect(api.most, lessThanOrEqualTo(12));
      expect(api.asked.toSet().length, api.asked.length, reason: 'nothing twice');
      expect(d.jobFor('V0'), isNull);
      expect(d.jobs.length, 5, reason: 'the last few done are kept to be seen');
      d.dispose();
    });

    test('a file the connection lost is asked for again', () async {
      api.flaky.addAll({'v0-3.xml': 1, 'v0-7.xml': 2});
      final r = await store.download(api, ['V0']);
      expect(r.ok, isTrue);
      expect(r.failedFiles, isEmpty);
    });

    test('with no connection the queue waits, and goes on from there once it is back', () async {
      final d = Downloads(session)..enqueue('One', ['V0'])..enqueue('Two', ['V1']);
      await until(() => api.asked.length > 6);
      api.down = true;
      await until(() => d.waitingForConnection && !d.jobs.any((j) => j.active));
      expect(d.unfinished, 2, reason: 'waiting, not failed');
      final here = [for (final f in api.volumes['V0']!) if (store.isStored(f)) f];
      api
        ..down = false
        ..asked.clear();
      await session.connect();
      await until(() => !d.busy);
      expect(d.isDownloaded('V0') && d.isDownloaded('V1'), isTrue);
      expect(api.asked.toSet().intersection(here.toSet()), isEmpty, reason: 'what was here is not fetched again');
      d.dispose();
    });

    test('a closed app takes its queue up again', () async {
      api.down = true;
      final d = Downloads(session, prefs: prefs)..enqueue('One', ['V0'])..enqueue('Two', ['V1', 'V2']);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      d.dispose();
      api.down = false;
      await session.connect();
      final again = Downloads(session, prefs: prefs)..restore();
      expect([for (final j in again.jobs) j.title], ['One', 'Two']);
      await until(() => !again.busy);
      expect(store.downloadedSkus.toSet(), {'V0', 'V1', 'V2'});
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(prefs.getString('openscroll.downloads.queue.v1'), isNull);
      again.dispose();
    });

    test('download everything takes what the account opens, a job a book, and Stop all ends it', () async {
      final d = Downloads(session);
      final queued = await d.downloadAll('All', [_book('A', ['V0', 'V1']), _book('B', ['nope']), _book('C', ['V2'])]);
      expect(queued, 3);
      expect({for (final j in d.jobs) j.title: j.skus}, {'A': ['V0', 'V1'], 'C': ['V2']});
      d.cancelAll();
      await until(() => !d.busy && !d.jobs.any((j) => j.active));
      expect(d.unfinished, 0);
      expect(d.jobFor('V0'), isNull, reason: 'free to be asked for again');
      d.dispose();
    });
  });
}
