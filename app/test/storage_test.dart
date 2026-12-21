import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:openscroll/core/api.dart';
import 'package:openscroll/core/storage.dart';
import 'package:openscroll/core/transport.dart';

/// Serves made-up volumes from memory: each file's content is its name,
/// padded so sizes differ.
class FakeApi extends ArtScrollApi {
  FakeApi(this.volumes) : super('0123456789abcdef0123456789abcdef', Transport());
  final Map<String, List<String>> volumes;
  int fetches = 0;

  @override
  Future<String> getContents(String sku) async => jsonEncode([for (final f in volumes[sku]!) {'filename': f}]);

  @override
  Future<Uint8List> getFile(String filename) async {
    fetches++;
    return Uint8List.fromList(utf8.encode(filename * 50));
  }
}

void main() {
  late Directory dir;
  late ContentStore store;
  late FakeApi api;

  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('storage_test');
    Hive.init(dir.path);
  });
  tearDownAll(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  setUp(() async {
    store = await ContentStore.open(null);
    await store.indexed;
    await store.clearAll();
    api = FakeApi({
      'VOL1': ['a1.xml', 'a2.xml', 'a3.xml', 'a4.xml'],
      'VOL2': ['b1.xml', 'b2.xml', 'shared.xml'],
      'VOL3': ['c1.xml', 'c2.xml', 'shared.xml'],
    });
  });

  group('presence index', () {
    test('a volume\'s contents alone put nothing on the device', () async {
      await store.contentsJson(api, 'VOL1');
      final p = store.presence('VOL1');
      expect(p.files, 4);
      expect(p.stored, 0);
      expect(p.any, isFalse);
      expect(store.storedSkus, isEmpty);
    });

    test('pages read count as kept from reading, with their bytes', () async {
      await store.contentsJson(api, 'VOL1');
      await store.file(api, 'a1.xml');
      await store.file(api, 'a2.xml');
      final p = store.presence('VOL1');
      expect(p.stored, 2);
      expect(p.downloaded, isFalse);
      expect(p.keptFraction, 0.5);
      expect(p.downloadedFraction, 0);
      expect(p.bytes, greaterThan(0));
      expect(store.storedSkus, ['VOL1']);
      final t = store.totals();
      expect(t.downloaded, 0);
      expect(t.kept, t.total);
    });

    test('a download counts as downloaded', () async {
      final r = await store.download(api, ['VOL2']);
      expect(r.ok, isTrue);
      final p = store.presence('VOL2');
      expect(p.downloaded, isTrue);
      expect(p.downloadedFraction, 1);
      expect(p.keptFraction, 0);
      expect(store.totals().kept, 0);
      expect(store.totals().downloaded, store.totals().total);
    });

    test('a volume read to the last page counts as downloaded', () async {
      await store.contentsJson(api, 'VOL1');
      for (final f in api.volumes['VOL1']!) {
        await store.file(api, f);
      }
      expect(store.isMarkedDownloaded('VOL1'), isTrue);
      expect(store.presence('VOL1').downloadedFraction, 1);
    });

    test('prefetched files count as kept from reading', () async {
      await store.contentsJson(api, 'VOL1', keep: true);
      await store.fetchFiles(api, ['a1.xml']);
      final p = store.presence('VOL1');
      expect(p.stored, 1);
      expect(p.downloaded, isFalse);
    });

    test('removing a volume keeps files another downloaded volume lists', () async {
      await store.download(api, ['VOL2', 'VOL3']);
      await store.delete('VOL3');
      expect(await store.has('c1.xml'), isFalse);
      expect(await store.has('shared.xml'), isTrue);
      expect(store.presence('VOL2').stored, 3);
      expect(store.presence('VOL3').any, isFalse);
    });

    test('the index is rebuilt from files stored before it existed', () async {
      await store.contentsJson(api, 'VOL1');
      await store.file(api, 'a1.xml');
      final bytes = store.presence('VOL1').bytes;
      // Drop the index, as a store written by an older version has none.
      await Hive.box<dynamic>('content_index').clear();
      final meta = Hive.box<dynamic>('content_meta');
      await meta.deleteAll(meta.keys.where((k) => '$k'.startsWith('toc:')).toList());
      final reopened = await ContentStore.open(null);
      await reopened.indexed;
      expect(reopened.presence('VOL1').stored, 1);
      expect(reopened.presence('VOL1').bytes, bytes);
    });
  });

  group('keep pages I read', () {
    test('off: pages open for the session but are not stored', () async {
      store.keepReading = false;
      await store.contentsJson(api, 'VOL1');
      await store.file(api, 'a1.xml');
      expect(await store.has('a1.xml'), isTrue);
      final before = api.fetches;
      await store.file(api, 'a1.xml');
      expect(api.fetches, before, reason: 'served from memory');
      expect(store.presence('VOL1').any, isFalse);
      expect(store.totals().total, 0);
      // A download is stored regardless.
      final r = await store.download(api, ['VOL2']);
      expect(r.ok, isTrue);
      expect(store.presence('VOL2').downloaded, isTrue);
    });

    test('off: a volume downloaded after reading it is all on the disk', () async {
      store.keepReading = false;
      await store.contentsJson(api, 'VOL1');
      await store.file(api, 'a1.xml');
      final r = await store.download(api, ['VOL1']);
      expect(r.ok, isTrue);
      // A fresh store sees only the disk, not this one's session memory.
      final reopened = await ContentStore.open(null);
      await reopened.indexed;
      expect(reopened.isMarkedDownloaded('VOL1'), isTrue);
      expect(reopened.presence('VOL1').stored, 4);
      expect(await reopened.read('a1.xml'), isNotNull);
      expect(await reopened.read('VOL1'), isNotNull);
    });
  });

  group('eviction', () {
    test('lets the oldest-read go first, down to the limit', () {
      final drop = ContentStore.evictionOrder(
        {'old.xml': (100, 1), 'mid.xml': (100, 2), 'new.xml': (100, 3)},
        const {},
        150,
      );
      expect(drop, ['old.xml', 'mid.xml']);
    });

    test('never evicts downloaded files, contents or search indexes', () {
      final drop = ContentStore.evictionOrder(
        {'dl.xml': (1000, 0), 'VOL1': (1000, 0), 'gen:search:VOL1': (1000, 0), 'read.xml': (10, 5)},
        {'dl.xml'},
        1,
      );
      expect(drop, ['read.xml']);
    });

    test('no limit evicts nothing', () {
      expect(ContentStore.evictionOrder({'a.xml': (1 << 40, 0)}, const {}, 0), isEmpty);
    });

    test('over the limit, a downloaded volume stays whole', () async {
      await store.download(api, ['VOL2']);
      await store.contentsJson(api, 'VOL1');
      await store.file(api, 'a1.xml');
      await store.file(api, 'a2.xml');
      store.readingLimit = 1;
      await store.evict();
      expect(store.presence('VOL2').stored, 3);
      expect(store.presence('VOL2').downloaded, isTrue);
      expect(store.presence('VOL1').any, isFalse);
      expect(await store.has('VOL1'), isTrue, reason: 'contents stay');
    });

    test('a volume shared with a download keeps the shared file', () async {
      await store.download(api, ['VOL2']);
      await store.contentsJson(api, 'VOL3');
      await store.file(api, 'c1.xml');
      store.readingLimit = 1;
      await store.evict();
      expect(await store.has('c1.xml'), isFalse);
      expect(await store.has('shared.xml'), isTrue);
    });
  });
}
