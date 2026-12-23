import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:openscroll/core/api.dart';
import 'package:openscroll/core/extras.dart';
import 'package:openscroll/core/previews.dart';
import 'package:openscroll/core/references.dart';
import 'package:openscroll/core/storage.dart';
import 'package:openscroll/core/transport.dart';
import 'package:xml/xml.dart';

// Tags shaped as the corpus has them (attributes trimmed to what matters).
const _sefaria =
    '<extref uri="https%3A%2F%2Fwww.sefaria.org%2Fapi%2Ftexts%2FRabbeinu_Bahya%2C_Bamidbar.25.11.1-2%3Fcontext%3D0%26commentary%3D0" link-type="sefaria" location="other">Rabbeinu Bachya</extref>';
const _tanach =
    '<extref uri="http://applinker.artscroll.com/tanachpage.aspx?volume-id=31&amp;chapter=29&amp;verse=25&amp;vformat=single" link-type="app" verified="yes" category="tanach" book="tanach" vol-id="31" vol-name="Proverbs" chapter-id="29" verse-id="25" idformat="single" location="other">Proverbs 29:25</extref>';
const _other =
    '<extref uri="http://applinker.artscroll.com/sefarimpage.aspx?XMLID=bhbe-012&amp;content-type=fn&amp;id=bhbe-012-fn-41&amp;verified=yes" link-type="app" content-type="fn" idformat="id" rid="bhbe-012-fn-41" category="sefarim" rxmlpage="bhbe-012" location="other" book="OTHER">note</extref>';
const _same =
    '<extref uri="http://applinker.artscroll.com/sefarimpage.aspx?XMLID=v-002&amp;id=v-002-eng-ph-1" link-type="app" rid="v-002-eng-ph-1" category="sefarim" rxmlpage="v-002" location="volume" book="VOL">see</extref>';
const _sep = '<extref ref-type="heb-sep" rid="bhbe-002-eng-ph-2"></extref>';
const _pdfOwn = '<extref uri="/v-999-appendix.pdf" link-type="app" category="apppdf" location="other">App.</extref>';
const _pdfOther = '<extref uri="/ksae-999-v3-appendixA.pdf" link-type="app" category="apppdf" location="other">App.</extref>';

String _section(String body) => '<section>$body</section>';

class FakeApi extends ArtScrollApi {
  FakeApi(this.volumes, this.files, {this.refuse = const {}, this.missing = const {}}) : super('0123456789abcdef0123456789abcdef', Transport());
  final Map<String, List<String>> volumes;
  final Map<String, String> files;
  final Set<String> refuse;
  final Set<String> missing;
  final List<String> asked = [];

  @override
  Future<String> getContents(String sku) async => jsonEncode([for (final f in volumes[sku]!) {'filename': f}]);

  @override
  Future<Uint8List> getFile(String filename) async {
    asked.add(filename);
    if (refuse.contains(filename)) throw ArtScrollApiError('Access denied');
    // What the API answers for a file it does not have.
    if (missing.contains(filename)) throw FormatException('$filename was not in the response');
    return Uint8List.fromList(utf8.encode(files[filename] ?? '$filename ' * 20));
  }
}

Uint8List _passage(String he, String en) => Uint8List.fromList(utf8.encode(jsonEncode({'he': he, 'text': en})));

void main() {
  test('the printed pages come with the Vilna edition always, with an elucidated one when that is how it is read', () {
    const files = ['tal-bav-vil-yoma-002a.xml', 'tal-bav-heb-yoma-002b.xml', 'tal-bav-heb-yoma-ch01-intro.xml', 'mis-eng-01-01-01.xml'];
    expect(dafPagesOf(files, beside: false), ['tal-bav-vil-yoma-002a.pdf']);
    expect(dafPagesOf(files, beside: true), ['tal-bav-vil-yoma-002a.pdf', 'tal-bav-vil-yoma-002b.pdf', 'tal-bav-vil-yoma-002b.xml']);
  });

  group('extraction', () {
    test('images by the name the reader asks for, deduplicated', () {
      final xml = _section('<fig id="a"><img src="app_images/Bome-024-n7.png" width="77%"></fig>'
          "<img src='Bome-024-n15a.png'/><IMG SRC=\"app_images/Bome-024-n7.png\">");
      expect(imagesIn(xml), ['Bome-024-n7.png', 'Bome-024-n15a.png']);
    });

    test('citations read as parseReference reads the element', () {
      for (final tag in [_sefaria, _tanach, _other, _pdfOwn]) {
        final scanned = citationsIn(_section(tag)).single;
        final parsed = parseReference(XmlDocument.parse(tag).rootElement)!;
        expect(scanned.kind, parsed.kind);
        expect(scanned.file, parsed.file);
        expect(scanned.ids, parsed.ids);
        expect(scanned.sefariaRef, parsed.sefariaRef);
        expect(scanned.sku, parsed.sku);
      }
      expect(citationsIn(_section(_sep)), isEmpty);
      expect(citationsIn(_section(_sefaria)).single.sefariaRef, 'Rabbeinu_Bahya,_Bamidbar.25.11.1-2');
      expect(citationsIn(_section(_tanach)).single.file, 'tan-31-29.xml');
    });
  });

  group('planning', () {
    ExtrasPlan plan(Map<String, String> sections,
            {Map<String, bool> access = const {}, Set<String> stored = const {}, int cap = maxCitations, bool sefaria = true}) =>
        planExtras(
          sku: 'VOL',
          sections: [for (final e in sections.entries) SectionLinks(e.key, e.value)],
          volumeFiles: {'v-001.xml', 'v-002.xml'},
          stored: stored.contains,
          sefariaStored: (_) => false,
          access: access,
          sefaria: sefaria,
          cap: cap,
        );

    test('own diagrams and PDFs; other volumes one page each; Sefaria', () {
      final p = plan({
        'v-001.xml': _section('<img src="a/x.png">$_sefaria$_tanach$_other$_same$_sep$_pdfOwn$_pdfOther'),
        'v-002.xml': _section('<img src="x.png"><img src="y.png">$_sefaria$_other'),
      });
      expect(p.own, unorderedEquals(['x.png', 'y.png', 'v-999-appendix.pdf']));
      expect(p.cited.map((c) => '${c.sku}/${c.name}'), unorderedEquals(['TANACH/tan-31-29.xml', 'OTHER/bhbe-012.xml']));
      expect(p.sefaria, ['Rabbeinu_Bahya,_Bamidbar.25.11.1-2']);
      // The other book's appendix is not fetched.
      expect(p.skipped, 1);
    });

    test('a volume the account was refused is skipped; stored pages are not planned', () {
      final p = plan({'v-001.xml': _section('$_tanach$_other')}, access: {'OTHER': false}, stored: {'tan-31-29.xml'});
      expect(p.cited, isEmpty);
      expect(p.skipped, 1);
    });

    test('the cap counts distinct citations to fetch, after filtering', () {
      String cite(int i) =>
          '<extref uri="x?XMLID=o-$i" link-type="app" category="sefarim" rxmlpage="o-$i" book="OTHER">n</extref>';
      final body = [for (var i = 0; i < 10; i++) '$_same${cite(i)}${cite(i)}'].join();
      final p = plan({'v-001.xml': _section('$body<img src="z.png">')}, cap: 4, sefaria: false);
      expect(p.cited.map((c) => c.name), ['o-0.xml', 'o-1.xml', 'o-2.xml', 'o-3.xml']);
      expect(p.beyondCap, 6);
      // Diagrams are never capped.
      expect(p.own, ['z.png']);

      // Once those are stored they keep their places: planning again (a
      // refresh, tomorrow's prefetch) does not reach on to the next four.
      final again = plan({'v-001.xml': _section(body)}, cap: 4, sefaria: false, stored: {'o-0.xml', 'o-1.xml', 'o-2.xml', 'o-3.xml'});
      expect(again.cited, isEmpty);
      expect(again.beyondCap, 6);
    });

    test('diagrams come before PDFs', () {
      final p = plan({'v-001.xml': _section('$_pdfOwn<img src="d.png">')});
      expect(p.own, ['d.png', 'v-999-appendix.pdf']);
    });
  });

  group('with the store', () {
    late Directory dir;
    late ContentStore store;

    setUpAll(() async {
      dir = await Directory.systemTemp.createTemp('extras_test');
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
    });

    FakeApi api({Set<String> refuse = const {}, Set<String> missing = const {}}) => FakeApi(
          {
            'VOL': ['v-001.xml', 'v-002.xml'],
            'OTHER': ['bhbe-012.xml', 'bhbe-013.xml'],
            'THIRD': ['t-1.xml'],
          },
          {
            'v-001.xml': _section('<img src="app_images/d1.png">$_other$_tanach$_sefaria'),
            'v-002.xml': _section('<img src="d2.png">'
                '<extref uri="x?XMLID=t-1" link-type="app" category="sefarim" rxmlpage="t-1" book="THIRD">n</extref>'
                '<extref uri="x?XMLID=bhbe-013" link-type="app" category="sefarim" rxmlpage="bhbe-013" book="OTHER">n</extref>'),
            // Its last missing page arrives as a citation; it must not
            // complete the volume.
            'bhbe-013.xml': 'x' * 50,
          },
          refuse: refuse,
          missing: missing,
        );

    Future<ExtrasProgress> extras(FakeApi a, {Map<String, bool> access = const {}, List<String>? refusedNoted, SefariaFetch? sefaria}) async {
      final runner = ExtrasRunner(
        store: store,
        api: a,
        access: access,
        fetchSefaria: sefaria,
        isRefusal: (e) => '$e'.contains('Access'),
        noteRefused: refusedNoted?.add,
      );
      return runner.run('VOL', await runner.plan('VOL', store.volumeFiles('VOL')!));
    }

    test('diagrams join the volume; cited pages do not change its presence', () async {
      final a = api();
      await store.contentsJson(a, 'OTHER');
      await store.file(a, 'bhbe-012.xml');
      final r = await store.download(a, ['VOL']);
      expect(r.ok, isTrue);
      final before = store.presence('VOL');
      expect(before.fraction, 1);

      final fetched = <String>[];
      final progress = await extras(a, sefaria: (ref) async {
        fetched.add(ref);
        return _passage('א', 'b');
      });
      expect(progress.failed, 0);

      final after = store.presence('VOL');
      expect(after.downloaded, isTrue);
      expect(after.fraction, 1);
      // Two diagrams more, stored, and their bytes.
      expect(after.files, before.files + 2);
      expect(after.bytes, greaterThan(before.bytes));
      expect(store.extrasOf('VOL'), {'d1.png', 'd2.png'});

      // The other volume keeps what was cited from it — as kept from
      // reading, and never marked downloaded although it is now whole.
      expect(store.isStored('bhbe-013.xml'), isTrue);
      expect(store.isMarkedDownloaded('OTHER'), isFalse);
      expect(store.presence('OTHER').keptFraction, 1);
      expect(store.isStored('tan-31-29.xml'), isTrue);
      expect(fetched, ['Rabbeinu_Bahya,_Bamidbar.25.11.1-2']);
      expect(store.hasSefaria('Rabbeinu_Bahya,_Bamidbar.25.11.1-2'), isTrue);

      // Sefaria and cited pages count as kept; the diagrams as downloaded.
      final t = store.totals();
      expect(t.kept, greaterThan(0));

      // Nor after a restart, when every volume is checked for completeness.
      await Hive.close();
      store = await ContentStore.open(null);
      await store.indexed;
      expect(store.isMarkedDownloaded('OTHER'), isFalse);
      expect(store.extrasOf('VOL'), {'d1.png', 'd2.png'});

      // Deleting the volume takes its diagrams, not the pages it cited.
      await store.delete('VOL');
      expect(store.isStored('d1.png'), isFalse);
      expect(store.isStored('bhbe-013.xml'), isTrue);
    });

    test('a refused volume is recorded once and the rest of it skipped', () async {
      final a = api(refuse: {'bhbe-012.xml'});
      await store.download(a, ['VOL']);
      final noted = <String>[];
      await extras(a, refusedNoted: noted);
      expect(noted, ['OTHER']);
      expect(a.asked, isNot(contains('bhbe-013.xml')));
      // Other volumes still come.
      expect(store.isStored('t-1.xml'), isTrue);
    });

    test('a file the server lacks does not stop the rest', () async {
      final a = api(missing: {'d1.png'});
      await store.download(a, ['VOL']);
      final p = await extras(a);
      expect(p.failed, 1);
      expect(store.offline, isFalse);
      expect(store.isStored('d2.png'), isTrue);
      expect(store.isStored('t-1.xml'), isTrue);
      // Claimed, but not counted until it is here.
      expect(store.presence('VOL').fraction, 1);
    });

    test('a volume known refused is never asked for', () async {
      final a = api();
      await store.download(a, ['VOL']);
      a.asked.clear();
      await extras(a, access: {'OTHER': false, 'THIRD': false, 'TANACH': false});
      expect(a.asked, unorderedEquals(['d1.png', 'd2.png']));
    });

    test('Sefaria failures stop the pass after a few in a row', () async {
      final a = api();
      final many = [for (var i = 0; i < 8; i++) '<extref uri="https%3A%2F%2Fwww.sefaria.org%2Fapi%2Ftexts%2FX.$i" link-type="sefaria">s</extref>'].join();
      a.files['v-002.xml'] = _section(many);
      await store.download(a, ['VOL']);
      var calls = 0;
      final p = await extras(a, access: {'OTHER': false, 'THIRD': false, 'TANACH': false}, sefaria: (_) async {
        calls++;
        throw const SocketException('unreachable');
      });
      expect(calls, 3);
      expect(p.done, p.total);
    });

    test('a passage Sefaria does not have is not a failure to reach it', () async {
      final a = api();
      final many = [for (var i = 0; i < 8; i++) '<extref uri="https%3A%2F%2Fwww.sefaria.org%2Fapi%2Ftexts%2FX.$i" link-type="sefaria">s</extref>'].join();
      a.files['v-002.xml'] = _section(many);
      await store.download(a, ['VOL']);
      var calls = 0;
      await extras(a, access: {'OTHER': false, 'THIRD': false, 'TANACH': false}, sefaria: (ref) async {
        calls++;
        return ref.endsWith('7') ? _passage('a', 'b') : null;
      });
      // Eight here and one in v-001, all asked: none was a failure to reach.
      expect(calls, 9);
      expect(store.hasSefaria('X.7'), isTrue);
      expect(store.hasSefaria('X.0'), isFalse);
    });

    test('a Sefaria preview reads the stored copy first', () async {
      await store.keepSefaria('Berakhot.2a', _passage('שמע', 'Hear'));
      var live = 0;
      final text = await sefariaPreview(store, 'Berakhot.2a', fetch: (_) async {
        live++;
        return _passage('x', 'y');
      });
      expect(text, 'שמע\n\nHear');
      expect(live, 0);

      final fetched = await sefariaPreview(store, 'Shabbat.2a', fetch: (_) async {
        live++;
        return _passage('', 'Live');
      });
      expect(fetched, 'Live');
      expect(live, 1);
      // Kept, so it opens offline next time.
      expect(store.hasSefaria('Shabbat.2a'), isTrue);
    });

    test('Sefaria keys fit Hive for any ref', () async {
      final long = 'בראשית_${'א' * 300}';
      final key = ContentStore.sefariaKey(long);
      expect(utf8.encode(key).length, lessThanOrEqualTo(255));
      expect(ContentStore.isVolumeKey(ContentStore.sefariaKey('Genesis 1')), isFalse);
      await store.keepSefaria(long, _passage('a', 'b'));
      expect(store.hasSefaria(long), isTrue);
      expect(formatSefaria((await store.sefaria(long))!), 'a\n\nb');
    });

    test('a stored passage is evictable under the reading limit', () {
      final drop = ContentStore.evictionOrder(
        {'sefaria:A': (100, 1), 'dl.xml': (100, 0)},
        {'dl.xml'},
        50,
      );
      expect(drop, ['sefaria:A']);
    });
  });
}
