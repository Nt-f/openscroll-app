import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openscroll/core/api.dart';
import 'package:openscroll/core/bnh.dart';
import 'package:openscroll/core/transport.dart';
import 'package:openscroll/state/library.dart';
import 'package:openscroll/state/sync.dart';
import 'package:pointycastle/export.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Synthetic rows in the server's shape. No real account's data: ids, users
// and devices here are made up.
const device = '00000000000000000000000000000001';

Map<String, dynamic> row({
  String id = '0F0E0D0C-0000-4000-8000-000000000001',
  String rowId = '100',
  String type = 'H',
  String active = '1',
  String modified = '2026-11-19 09:00:00',
  String user = '7',
  String entity = 'tal-bav-eng-sanhedrin-019b-ph-58',
  String title = '',
  String text = '',
}) =>
    {
      'id': rowId,
      'entity_offset_end': '0',
      'entity_offset_start': '0',
      'is_active': active,
      'page_id': '4598',
      'category_id': '',
      'highlightcolor_id': type == 'H' ? 'C0L0R-1' : '',
      'icon': '',
      'tag_ids': '',
      'date_modified': modified,
      'date_added': '2026-11-19 14:00:00',
      'bookmark_id': id,
      'device_id': 'someone-else',
      'user_id': user,
      'entity_format': 'phrase',
      'entity_id': entity,
      'entity_type': 'single',
      'filename': 'tal-bav-eng-sanhedrin-019b.xml',
      'record_type': type,
      'section': 'T',
      'sku': 'TSA1EI',
      'text': text,
      'title': title,
      'toc_name1': 'CHAPTER TWO',
      'toc_name2': 'pg19b',
      'tractate_volume': 'I',
      'type': 'T',
      'volume_title': 'Sanhedrin I',
      'volume_tractate_name': 'Sanhedrin',
      'sort_index': '',
      'category': null,
      'highlightcolor': 'Yellow',
      'highlightcolor_color': 'f9f7a9',
    };

class FakeApi implements BnhApi {
  List<Map<String, dynamic>> rows = [];
  List<Map<String, dynamic>> colors = [
    {'highlight_color_id': 'C0L0R-1', 'color': 'f9f7a9', 'title': 'Yellow', 'is_default': '1', 'sort_order': '1', 'is_active': '1'},
    {'highlight_color_id': 'C0L0R-2', 'color': 'f9f7a9', 'title': 'Yellow', 'is_default': '1', 'sort_order': '1', 'is_active': '1'},
    {'highlight_color_id': 'C0L0R-3', 'color': 'b3c4f0', 'title': 'Blue', 'is_default': '1', 'sort_order': '5', 'is_active': '1'},
  ];
  final sets = <(Map<String, String>, bool)>[];
  final sinces = <String>[];
  bool down = false;
  String? refuse;
  int _row = 1000;

  /// Runs while a set is in flight, to edit the record under it.
  void Function()? duringSet;

  @override
  Future<List<Map<String, dynamic>>> getBookmarks({String since = '0000-00-00'}) async {
    if (down) throw http.ClientException('offline');
    sinces.add(since);
    return [for (final r in rows) if ((r['date_modified'] as String).compareTo(since) >= 0) r];
  }

  @override
  Future<List<Map<String, dynamic>>> getHighlightColors() async {
    if (down) throw http.ClientException('offline');
    return colors;
  }

  @override
  Future<List<Map<String, dynamic>>> getCategories() async => const [];

  @override
  Future<List<Map<String, dynamic>>> getTags() async {
    if (garbled) throw const FormatException('Unexpected API response');
    return const [];
  }

  /// Answers this client cannot read.
  bool garbled = false;

  @override
  Future<BnhReply> setBookmark(Map<String, String> wire, {required bool exists}) async {
    if (down) throw http.ClientException('offline');
    if (refuse != null) throw ArtScrollApiError(refuse!);
    sets.add((wire, exists));
    duringSet?.call();
    // As the server does: exists=1 updates every row of the id in place,
    // anything else appends.
    // Stamped in the past so a test's own edits are always the later ones.
    final stamp = '2020-01-01 10:${(sets.length).toString().padLeft(2, '0')}:00';
    if (exists) {
      for (final r in rows.where((r) => r['bookmark_id'] == wire['bookmark_id'])) {
        r.addAll(wire);
        r['date_modified'] = stamp;
      }
    } else {
      rows.add({...wire, 'id': '${_row++}', 'date_modified': stamp, 'user_id': '7'});
    }
    return BnhReply(dateModified: '2026-11-19 15:00:00', rowId: '$_row');
  }
}

Future<SyncStore> freshStore([Map<String, Object> prefs = const {}]) async {
  SharedPreferences.setMockInitialValues(prefs);
  return SyncStore(await SharedPreferences.getInstance(), deviceId: () => device);
}

Future<Map<String, String>?> resolver(String sku, String file) async => {'page_id': '4598', 'toc_name2': 'pg19b'};

void main() {
  group('record shape', () {
    test('a server row reads into the wire fields and nothing else', () {
      final r = BnhRecord.fromServer(row(title: 'x'));
      expect(r.toWire().keys.toList(), bnhWireKeys);
      expect(r.toWire().length, 26);
      for (final k in ['id', 'user_id', 'date_modified', 'sort_index', 'category', 'highlightcolor', 'highlightcolor_color']) {
        expect(r.toWire().containsKey(k), isFalse, reason: k);
      }
      expect(r.serverModified, '2026-11-19 09:00:00');
      expect(r.serverRowId, 100);
      expect(r.color, 'f9f7a9');
      expect(r.serverKnown, isTrue);
      expect(r.kind, BnhKind.highlight);
    });

    test('the bookmark JSON is exactly the official field set, all strings', () {
      final r = BnhRecord({'bookmark_id': 'A', 'record_type': 'B', 'is_active': '1', 'page_id': '9'});
      final json = jsonDecode(jsonEncode(r.toWire())) as Map<String, dynamic>;
      expect(json.keys.toSet(), {
        'bookmark_id', 'device_id', 'entity_format', 'entity_type', 'filename', 'record_type', 'section', 'sku', 'text', //
        'title', 'toc_name1', 'toc_name2', 'tractate_volume', 'type', 'volume_title', 'volume_tractate_name', 'entity_id',
        'is_active', 'page_id', 'entity_offset_start', 'entity_offset_end', 'date_added', 'highlightcolor_id', 'icon',
        'category_id', 'tag_ids',
      });
      expect(json.values.every((v) => v is String), isTrue);
    });

    test('null and the word "null" are empty', () {
      final r = BnhRecord.fromServer({...row(), 'tag_ids': 'null', 'icon': null});
      expect(r.fields['tag_ids'], '');
      expect(r.fields['icon'], '');
      expect(r.tagIds, isEmpty);
    });

    test('a local round trip keeps the bookkeeping', () {
      final r = BnhRecord.fromServer(row())
        ..dirty = true
        ..revision = 3
        ..editedAt = 42;
      final back = BnhRecord.fromLocal(jsonDecode(jsonEncode(r.toLocal())) as Map<String, dynamic>);
      expect(back.toWire(), r.toWire());
      expect(back.dirty, isTrue);
      expect(back.revision, 3);
      expect(back.editedAt, 42);
      expect(back.serverKnown, isTrue);
    });

    test('ranges and new ids', () {
      final r = BnhRecord({'entity_id': 'w1:w3', 'entity_type': 'range'});
      expect(r.anchorIds, ['w1', 'w3']);
      expect(expandAnchor(r.anchorIds, ['w0', 'w1', 'w2', 'w3', 'w4']), ['w1', 'w2', 'w3']);
      expect(expandAnchor(['x'], const []), ['x']);
      final id = newBnhId(Random(1));
      expect(RegExp(r'^[0-9A-F]{8}-[0-9A-F]{4}-4[0-9A-F]{3}-[89AB][0-9A-F]{3}-[0-9A-F]{12}$').hasMatch(id), isTrue);
    });
  });

  group('reduce', () {
    test('one record per id: latest stamp, then highest row id; blank ids skipped', () {
      final out = reduceRows([
        row(rowId: '1', modified: '2026-11-19 08:00:00', title: 'old'),
        row(rowId: '3', modified: '2026-11-19 09:00:00', title: 'tie-high'),
        row(rowId: '2', modified: '2026-11-19 09:00:00', title: 'tie-low'),
        row(id: '', rowId: '9'),
        row(id: 'cb766ac8-lower-case', rowId: '4'),
      ]);
      expect(out.length, 2);
      expect(out['0F0E0D0C-0000-4000-8000-000000000001']!.title, 'tie-high');
      // Kept as sent: both cases occur on the server.
      expect(out.containsKey('cb766ac8-lower-case'), isTrue);
    });
  });

  group('time', () {
    test('server stamps follow New York daylight saving', () {
      expect(easternToUtc('2026-11-19 09:35:20'), DateTime.utc(2026, 11, 19, 14, 35, 20));
      expect(easternToUtc('2026-09-02 09:18:08'), DateTime.utc(2026, 9, 2, 13, 18, 8));
      // Either side of the March change (8 March 2026, 2:00).
      expect(easternToUtc('2026-03-08 01:30:00'), DateTime.utc(2026, 3, 8, 6, 30));
      expect(easternToUtc('2026-03-08 03:30:00'), DateTime.utc(2026, 3, 8, 7, 30));
      expect(easternToUtc('0000-00-00'), isNull);
      expect(utcToEastern(DateTime.utc(2026, 11, 19, 14, 35, 20)), '2026-11-19 09:35:20');
      expect(utcToEastern(DateTime.utc(2026, 9, 2, 13, 18, 8)), '2026-09-02 09:18:08');
    });

    test('the pull cursor backs off a day', () {
      expect(pullCursor('2026-11-19 09:35:20'), '2026-11-18 09:35:20');
      expect(pullCursor('2026-03-01 00:00:00'), '2026-02-28 00:00:00');
      expect(pullCursor(''), '0000-00-00');
    });
  });

  group('merge', () {
    BnhRecord local({bool dirty = true, int editedAt = 0, String seen = ''}) => BnhRecord.fromServer(row(title: 'mine'))
      ..dirty = dirty
      ..editedAt = editedAt
      ..serverModified = seen;

    test('the server wins over a clean copy', () {
      final (r, o) = mergeRecord(local(dirty: false), BnhRecord.fromServer(row(title: 'theirs')));
      expect(o, MergeOutcome.took);
      expect(r.title, 'theirs');
    });

    test('a dirty edit later than the server row wins', () {
      final at = DateTime.utc(2026, 11, 19, 15).millisecondsSinceEpoch; // 10:00 Eastern
      final (r, o) = mergeRecord(local(editedAt: at), BnhRecord.fromServer(row(title: 'theirs', modified: '2026-11-19 09:00:00')));
      expect(o, MergeOutcome.keptLocal);
      expect(r.title, 'mine');
      expect(r.serverKnown, isTrue);
      expect(r.dirty, isTrue);
      expect(r.serverModified, '2026-11-19 09:00:00');
    });

    test('a dirty edit older than the server row loses', () {
      final at = DateTime.utc(2026, 11, 19, 13).millisecondsSinceEpoch; // 08:00 Eastern
      final (r, o) = mergeRecord(local(editedAt: at, seen: '2026-11-19 07:00:00'), BnhRecord.fromServer(row(title: 'theirs')));
      expect(o, MergeOutcome.took);
      expect(r.title, 'theirs');
      expect(r.dirty, isFalse);
    });

    test('a server row nobody touched since this device saw it leaves the edit be, whatever the clocks', () {
      final (r, o) = mergeRecord(local(editedAt: 0, seen: '2026-11-19 09:00:00'), BnhRecord.fromServer(row(title: 'theirs')));
      expect(o, MergeOutcome.keptLocal);
      expect(r.title, 'mine');
    });
  });

  group('sync', () {
    test('pulls everything the first time, then from the cursor less a day', () async {
      final store = await freshStore();
      final api = FakeApi()..rows = [row()];
      await store.sync(api);
      expect(api.sinces, ['0000-00-00']);
      expect(store.visible.length, 1);
      expect(store.cursor, '2026-11-19 09:00:00');
      await store.sync(api);
      expect(api.sinces.last, '2026-11-18 09:00:00');
      await store.sync(api, full: true);
      expect(api.sinces.last, '0000-00-00');
    });

    test('a new record goes up with exists=0, an edit and a delete with exists=1', () async {
      final store = await freshStore();
      final api = FakeApi();
      final r = store.create(BnhKind.note, {'filename': 'f.xml', 'sku': 'S', 'page_id': '1', 'text': 'first'});
      await store.sync(api);
      expect(api.sets.single.$2, isFalse);
      expect(api.sets.single.$1['bookmark_id'], r.id);
      expect(api.sets.single.$1['record_type'], 'N');
      expect(api.sets.single.$1['device_id'], device);
      expect(store.byId(r.id)!.dirty, isFalse);
      expect(store.byId(r.id)!.serverKnown, isTrue);

      store.update(store.byId(r.id)!, {'text': 'second'});
      await store.sync(api);
      expect(api.sets.last.$2, isTrue);
      expect(api.sets.last.$1['text'], 'second');

      store.delete(store.byId(r.id)!);
      await store.sync(api);
      expect(api.sets.last.$2, isTrue);
      expect(api.sets.last.$1['is_active'], '0');
      // Updated in place: still one row on the server.
      expect(api.rows.where((x) => x['bookmark_id'] == r.id).length, 1);
      expect(store.visible, isEmpty);
    });

    test('a record the server already has is never sent as new', () async {
      final store = await freshStore();
      final api = FakeApi()..rows = [row(active: '0')];
      await store.sync(api);
      final r = store.byId(row()['bookmark_id'] as String)!;
      store.update(r, {'is_active': '1'});
      await store.sync(api);
      expect(api.sets.single.$2, isTrue);
    });

    test('a create whose answer was lost goes again as an update', () async {
      final store = await freshStore();
      final api = FakeApi();
      final r = store.create(BnhKind.bookmark, {'filename': 'f.xml', 'sku': 'S', 'page_id': '1'});
      // The server takes it, then the connection drops before the answer.
      api.rows.add({...r.toWire(), 'id': '5', 'date_modified': '2020-01-01 09:00:00', 'user_id': '7'});
      store.update(store.byId(r.id)!, {'title': 'renamed'});
      await store.sync(api);
      expect(api.sets.single.$2, isTrue, reason: 'pulled first, so the row is known');
      expect(api.rows.where((x) => x['bookmark_id'] == r.id).length, 1);
    });

    test('made and deleted before ever going up: nothing is sent', () async {
      final store = await freshStore();
      final api = FakeApi();
      final r = store.create(BnhKind.highlight, {'filename': 'f.xml', 'page_id': '1'});
      store.delete(r);
      await store.sync(api);
      expect(api.sets, isEmpty);
      expect(store.byId(r.id), isNull);
    });

    test('an edit made while its upload is in flight stays queued', () async {
      final store = await freshStore();
      final api = FakeApi();
      final r = store.create(BnhKind.note, {'filename': 'f.xml', 'page_id': '1', 'text': 'a'});
      api.duringSet = () {
        api.duringSet = null;
        store.update(store.byId(r.id)!, {'text': 'b'});
      };
      await store.sync(api);
      expect(store.byId(r.id)!.dirty, isTrue);
      expect(store.byId(r.id)!.serverKnown, isTrue);
      await store.sync(api);
      expect(api.sets.last.$1['text'], 'b');
      expect(api.sets.last.$2, isTrue);
      expect(store.byId(r.id)!.dirty, isFalse);
    });

    test('offline: the queue survives a restart and goes up later', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = SyncStore(prefs, deviceId: () => device);
      final api = FakeApi()..down = true;
      final r = store.create(BnhKind.bookmark, {'filename': 'f.xml', 'page_id': '1', 'title': 'kept'});
      await store.sync(api);
      expect(store.offline, isTrue);
      expect(store.pending, 1);

      final reopened = SyncStore(prefs, deviceId: () => device);
      expect(reopened.byId(r.id)!.dirty, isTrue);
      api.down = false;
      await reopened.sync(api);
      expect(api.sets.single.$1['title'], 'kept');
      expect(api.sets.single.$2, isFalse);
      expect(reopened.pending, 0);
      expect(reopened.offline, isFalse);
    });

    test("this device's own upload coming back does not undo a quick second edit", () async {
      final store = await freshStore();
      final api = FakeApi();
      final r = store.create(BnhKind.highlight, {'filename': 'f.xml', 'page_id': '1', 'highlightcolor_id': 'C0L0R-1'});
      await store.sync(api);
      // Recoloured straight after, on a clock well behind the server's.
      store.update(store.byId(r.id)!, {'highlightcolor_id': 'C0L0R-3'});
      store.byId(r.id)!.editedAt = 0;
      await store.sync(api);
      expect(api.sets.last.$1['highlightcolor_id'], 'C0L0R-3');
      expect(store.byId(r.id)!.colorId, 'C0L0R-3');
      expect(store.byId(r.id)!.dirty, isFalse);
    });

    test('an unreadable answer is an error, not offline', () async {
      final store = await freshStore();
      final api = FakeApi()..garbled = true;
      await store.sync(api);
      expect(store.offline, isFalse);
      expect(store.lastError, contains('Unexpected API response'));
    });

    test('a refusal keeps the record queued and the rest still go', () async {
      final store = await freshStore();
      final api = FakeApi()..refuse = 'ERROR_SOMETHING';
      store.create(BnhKind.bookmark, {'filename': 'f.xml', 'page_id': '1'});
      await store.sync(api);
      expect(store.lastError, 'ERROR_SOMETHING');
      expect(store.pending, 1);
    });

    test('a record without its page waits for the contents', () async {
      final store = await freshStore();
      final api = FakeApi();
      final r = store.create(BnhKind.bookmark, {'filename': 'f.xml', 'sku': 'S'});
      await store.sync(api);
      expect(api.sets, isEmpty);
      await store.sync(api, resolve: resolver);
      expect(api.sets.single.$1['page_id'], '4598');
      expect(api.sets.single.$1['toc_name2'], 'pg19b');
      expect(store.byId(r.id)!.dirty, isFalse);
    });

    test('overlapping syncs run one after the other, never together', () async {
      final store = await freshStore();
      final api = FakeApi();
      store.create(BnhKind.bookmark, {'filename': 'f.xml', 'page_id': '1'});
      await Future.wait([store.sync(api), store.sync(api), store.sync(api)]);
      expect(api.sets.length, 1);
      expect(api.sinces.length, 2, reason: 'the first run, then one more for the calls that came in during it');
    });

    test('local palette ids move to the account colour of the same hex', () async {
      final store = await freshStore();
      final api = FakeApi();
      store.create(BnhKind.highlight, {'filename': 'f.xml', 'page_id': '1', 'highlightcolor_id': 'local-blue'});
      await store.sync(api);
      expect(api.sets.single.$1['highlightcolor_id'], 'C0L0R-3');
      expect(store.palette.map((c) => c.hex), ['f9f7a9', 'b3c4f0'], reason: 'one per hex');
    });

    test('colours resolve by exact id, then by the hex stored with the record', () async {
      final store = await freshStore();
      final api = FakeApi();
      api.rows = [row()];
      await store.sync(api);
      final r = store.visible.single;
      expect(store.colorOf(r), 0xfff9f7a9);
      final orphan = BnhRecord.fromServer({...row(), 'highlightcolor_id': 'gone', 'highlightcolor_color': 'ebb8f0'});
      expect(store.colorOf(orphan), 0xffebb8f0);
    });

    test('ribbons: one record per page, brought back rather than duplicated', () async {
      final store = await freshStore();
      store.toggleRibbon('p.xml', {'sku': 'S', 'page_id': '1'});
      final first = store.ribbonRecord('p.xml')!;
      expect(store.hasRibbon('p.xml'), isTrue);
      store.toggleRibbon('p.xml', const {});
      expect(store.hasRibbon('p.xml'), isFalse);
      store.toggleRibbon('p.xml', const {});
      expect(store.ribbonRecord('p.xml')!.id, first.id);
      expect(store.all.where((r) => r.kind == BnhKind.ribbon).length, 1);
    });

    test("another account's rows replace what the last one left", () async {
      final store = await freshStore();
      final api = FakeApi()..rows = [row(user: '7')];
      final local = store.create(BnhKind.bookmark, {'filename': 'f.xml'});
      await store.sync(api);
      expect(store.account, '7');
      api.rows = [row(id: 'OTHER', user: '8', modified: '2026-11-20 09:00:00')];
      await store.sync(api);
      expect(store.account, '8');
      expect(store.byId('OTHER'), isNotNull);
      expect(store.byId(row()['bookmark_id'] as String), isNull);
      expect(store.byId(local.id), isNotNull, reason: 'never uploaded: still this device\'s');
    });
  });

  group('migration', () {
    test('old bookmarks become B records once, queued for upload', () async {
      final store = await freshStore();
      final legacy = [
        Bookmark(
          id: 'b-1',
          place: const Place(sku: 'TSA1EI', file: 'tal-bav-eng-sanhedrin-019b.xml', anchor: 'tal-bav-eng-sanhedrin-019b-p-3'),
          label: 'Sanhedrin 19b',
          book: 'Sanhedrin',
          section: '',
          createdAt: DateTime(2026, 1, 2, 3, 4, 5).millisecondsSinceEpoch,
          note: 'remember',
        ),
      ];
      store.migrateLegacy(legacy);
      store.migrateLegacy(legacy);
      final r = store.visible.single;
      expect(r.kind, BnhKind.bookmark);
      expect(r.entityId, 'tal-bav-eng-sanhedrin-019b-p-3');
      expect(r.title, 'Sanhedrin 19b');
      expect(r.text, 'remember');
      expect(r.type, 'T');
      expect(r.dateAdded, '2026-01-02 03:04:05');
      expect(r.dirty, isTrue);
      expect(r.serverKnown, isFalse);
    });
  });

  group('wire', () {
    test('set_bookmark sends bookmark= and exists=, and takes UNMODIFIED as done', () async {
      final bodies = <String>[];
      final stored = jsonEncode({'error': '', 'data': encrypt(device, jsonEncode({'date_modified': '2026-11-19 15:00:00', 'id': '77'}))});
      var answer = stored;
      final api = ArtScrollApi(device, Transport(client: MockClient((req) async {
        bodies.add(req.body);
        return http.Response(answer, 200);
      })));
      final wire = BnhRecord({'bookmark_id': 'A', 'record_type': 'B', 'is_active': '1'}).toWire();
      final reply = await api.setBookmark(wire, exists: true);
      expect(reply.dateModified, '2026-11-19 15:00:00');
      expect(reply.rowId, '77');
      final form = Uri.splitQueryString(bodies.single);
      expect(form['_method'], 'set_bookmark');
      expect(form['exists'], '1');
      expect(jsonDecode(form['bookmark']!), wire);
      await api.setBookmark(wire, exists: false);
      expect(Uri.splitQueryString(bodies.last)['exists'], '0');

      answer = '{"error":"ERROR_UNMODIFIED_SYNC_OBJECT"}';
      expect((await api.setBookmark(wire, exists: true)).unmodified, isTrue);
      answer = '{"error":"ERROR_OTHER"}';
      expect(api.setBookmark(wire, exists: true), throwsA(isA<ArtScrollApiError>()));
      // No error and no record: not taken as stored, so it stays queued.
      answer = '{"error":"","data":""}';
      expect(api.setBookmark(wire, exists: true), throwsA(isA<ArtScrollApiError>()));
    });

    test('a read with no payload is no rows, not a failure', () async {
      final api = ArtScrollApi(device, Transport(client: MockClient((req) async => http.Response('{"error":"","data":""}', 200))));
      expect(await api.getBookmarks(since: '2026-11-18 09:00:00'), isEmpty);
      expect(await api.getTags(), isEmpty);
    });

    test('get_bookmark asks with the date_modified cursor and reads the rows', () async {
      String? since;
      final api = ArtScrollApi(device, Transport(client: MockClient((req) async {
        final form = Uri.splitQueryString(req.body);
        since = form['date_modified'];
        final data = encrypt(device, jsonEncode({'total': 1, 'bookmarks': [row()]}));
        return http.Response(jsonEncode({'error': '', 'data': data}), 200);
      })));
      final rows = await api.getBookmarks(since: '2026-11-18 09:00:00');
      expect(since, '2026-11-18 09:00:00');
      expect(rows.single['bookmark_id'], row()['bookmark_id']);
    });
  });
}

/// The server's side of [ArtScrollApi.decryptPayload].
String encrypt(String deviceId, String plain) {
  final key = Uint8List(32)..setRange(0, min(32, deviceId.length), utf8.encode(deviceId));
  final cipher = PaddedBlockCipherImpl(PKCS7Padding(), CBCBlockCipher(AESEngine()))
    ..init(true, PaddedBlockCipherParameters<ParametersWithIV<KeyParameter>, Null>(ParametersWithIV(KeyParameter(key), Uint8List(16)), null));
  return base64.encode(cipher.process(Uint8List.fromList(utf8.encode(plain))));
}
