import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:openscroll/core/api.dart';
import 'package:openscroll/core/storage.dart';
import 'package:openscroll/core/transport.dart';

class _Api extends ArtScrollApi {
  _Api() : super('0123456789abcdef0123456789abcdef', Transport());

  @override
  Future<String> getContents(String sku) async => jsonEncode([
        {'filename': 'a1.xml'},
        {'filename': 'a2.xml'},
      ]);

  @override
  Future<Uint8List> getFile(String filename) async => Uint8List.fromList(utf8.encode('<p>the text of $filename</p>'));
}

void main() {
  late Directory dir;
  final key = Uint8List.fromList(List.generate(32, (i) => i * 7));
  final otherKey = Uint8List.fromList(List.generate(32, (i) => 255 - i));

  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('storage_encryption_test');
    Hive.init(dir.path);
  });
  tearDownAll(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  Future<ContentStore> reopen({Uint8List? key}) async {
    await Hive.close();
    final store = await ContentStore.open(null, key: key);
    await store.sealed;
    return store;
  }

  Future<Uint8List> raw(String name) async => (await Hive.lazyBox<Uint8List>('content').get(name))!;
  bool sealed(Uint8List entry) => entry[8] == 0x00 && entry[9] == 0x01;
  int stamp(Uint8List entry) => ByteData.sublistView(entry).getUint32(0) * 0x100000000 + ByteData.sublistView(entry).getUint32(4);

  test('books stored before are encrypted in the background, keeping their dates; new ones are encrypted as written', () async {
    var store = await reopen();
    await store.clearAll();
    final api = _Api();
    await store.file(api, 'a1.xml', download: true);
    final before = await raw('a1.xml');
    expect(sealed(before), isFalse, reason: 'no key: stored as before');

    store = await reopen(key: key);
    final after = await raw('a1.xml');
    expect(sealed(after), isTrue);
    expect(stamp(after), stamp(before), reason: 'not made to look freshly fetched');
    expect(utf8.decode((await store.read('a1.xml'))!), '<p>the text of a1.xml</p>');

    await store.file(api, 'a2.xml', download: true);
    expect(sealed(await raw('a2.xml')), isTrue);
    expect(utf8.decode((await store.read('a2.xml'))!), '<p>the text of a2.xml</p>');
  });

  test('without its key, an encrypted book is as good as absent (and is fetched again)', () async {
    var store = await reopen(key: key);
    await store.clearAll();
    await store.file(_Api(), 'a1.xml', download: true);
    store = await reopen(key: otherKey);
    expect(await store.read('a1.xml'), isNull);
    // Asked for, it is fetched again and stored under this key.
    expect(utf8.decode(await store.file(_Api(), 'a1.xml', download: true)), '<p>the text of a1.xml</p>');
    expect(utf8.decode((await store.read('a1.xml'))!), '<p>the text of a1.xml</p>');
    await store.clearAll();
    await store.file(_Api(), 'a1.xml', download: true);
    store = await reopen(key: otherKey);
    store = await reopen(key: key);
    expect(await store.read('a1.xml'), isNull, reason: 'now under the other key');
    await store.clearAll();
    await store.file(_Api(), 'a1.xml', download: true);
    store = await reopen();
    expect(await store.read('a1.xml'), isNull);
    store = await reopen(key: key);
    expect(utf8.decode((await store.read('a1.xml'))!), '<p>the text of a1.xml</p>');
  });
}
