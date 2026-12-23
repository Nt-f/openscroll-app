import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openscroll/core/api.dart';
import 'package:openscroll/core/catalog.dart';
import 'package:openscroll/core/daily_learning.dart';
import 'package:openscroll/core/free_texts.dart';
import 'package:openscroll/core/passage.dart';
import 'package:openscroll/core/readalong/daf_words.dart';
import 'package:openscroll/core/toc.dart';
import 'package:openscroll/core/transport.dart';
import 'package:openscroll/render/model.dart';
import 'package:openscroll/render/tzuras_hadaf.dart';
import 'package:openscroll/render/xml_renderer.dart';

const _wdHe = 'William Davidson Edition - Vocalized Aramaic', _wdEn = 'William Davidson Edition - English';
final _json = File('assets/data/free_books.json').readAsStringSync();

http.Response _answer(Object body) => http.Response.bytes(utf8.encode(jsonEncode(body)), 200);

Object _v3({String licence = 'CC-BY-NC'}) => {
      'versions': [
        {'versionTitle': _wdHe, 'license': licence, 'text': ['<big><strong>מַתְנִי׳</strong></big> שִׁבְעַת יָמִים', '<strong>גְּמָ׳</strong> תְּנַן הָתָם']},
        {'versionTitle': _wdEn, 'license': licence, 'text': ['<strong>MISHNA:</strong> <b>Seven days</b> prior to <i>Yom Kippur</i> &amp; so on<sup class="footnote-marker">1</sup><i class="footnote">a note</i>', '<strong>GEMARA:</strong> <b>We learned there</b>']},
      ],
    };

void main() {
  group('the list of books', () {
    final free = FreeTexts.parse(_json);

    test('every book is on a shelf the app has, may be shown, and has a sku and files of its own', () {
      expect(free.books.length, greaterThan(200));
      expect({for (final b in free.books) b.sku}.length, free.books.length);
      final files = <String>{};
      for (final b in free.books) {
        expect(categoryById(b.shelf), isNotNull, reason: b.title);
        for (final v in [b.hebrew, ?b.english]) {
          expect(const {'Public Domain', 'CC0', 'CC BY', 'CC BY-SA', 'CC BY-NC'}, contains(v.licence), reason: b.title);
        }
        for (final i in b.sections) {
          expect(files.add(b.fileOf(i)), isTrue, reason: b.fileOf(i));
          expect(isFreeFile(b.fileOf(i)), isTrue);
        }
      }
    });

    test('Daf Yomi finds its daf in it, and only when nothing of ArtScroll\'s opens', () async {
      final licensed = CatalogBook(id: 'e', slug: 'yoma', category: 'talmud-bavli', cat1: '', lang: 'english', title: 'Yoma', description: '', volumes: [CatalogVolume(sku: 'TYO1', label: '', seq: 1, range: '', span: null, subtitle: '')]);
      final vilna = CatalogBook(id: 'v', slug: 'yoma', category: 'talmud-bavli', cat1: '', lang: 'vilna', title: 'Yoma', description: '', volumes: [CatalogVolume(sku: 'VYO1', label: '', seq: 1, range: '', span: null, subtitle: '')]);
      final catalog = Catalog([licensed, vilna, for (final b in free.books) b.onShelf]);
      Future<ResolvedReading> find({required bool owns}) => resolveReading(
            catalog,
            categoryById('talmud-bavli')!,
            DailyReading(calendar: 'dafyomi', label: 'Daf Yomi', reference: 'Yoma 5', book: 'Yoma', position: 5),
            editions: editionOrder(catalog.languagesIn('talmud-bavli'), null, catalog.ownedLangs('talmud-bavli', const {})),
            contents: (sku) async {
              if (!isFreeSku(sku) && !(owns && sku == 'TYO1')) throw ArtScrollApiError('No access');
              if (!isFreeSku(sku)) return [TocEntry(const {'filename': 'tal-bav-eng-yoma-005a.xml', 'toc_name2': 'pg5a', 'page_type': 'translation'})];
              return [for (final r in free.book(sku)!.contents) TocEntry(r)];
            },
          );
      expect([for (final e in (await find(owns: false)).entries) e.filename], ['tal-bav-sef-yoma-005a.xml', 'tal-bav-sef-yoma-005b.xml']);
      expect((await find(owns: true)).entries.single.filename, 'tal-bav-eng-yoma-005a.xml');
      catalog.showFree = false;
      expect(catalog.languagesIn('talmud-bavli'), isNot(contains(freeLang)));
      expect(catalog.books, hasLength(2));
    });
  });

  group('a page', () {
    test('is asked for by its edition, and written as the publisher\'s pages are', () async {
      late Uri asked;
      final free = FreeTexts.parse(_json, client: MockClient((r) async {
        asked = r.url;
        return _answer(_v3());
      }));
      final xml = utf8.decode(await free.page('tal-bav-sef-yoma-002a.xml'));
      expect(asked.toString(), startsWith('https://www.sefaria.org/api/v3/texts/Yoma_2a?'));
      expect(asked.queryParametersAll['version'], ['hebrew|$_wdHe', 'english|$_wdEn']);
      final both = renderSection('tal-bav-sef-yoma-002a.xml', xml, const RenderOptions(mode: 'interlinear'));
      expect(both.phraseOrder, ['tal-bav-sef-yoma-002a-ph-1', 'tal-bav-sef-yoma-002a-ph-2']);
      final pair = both.pairs['tal-bav-sef-yoma-002a-ph-1']!;
      expect(pair.original.map((r) => r.text).join(), 'שִׁבְעַת יָמִים');
      expect(pair.translation.map((r) => r.text).join(), 'Seven days prior to Yom Kippur & so on', reason: 'its note left out');
      expect(pair.translation.first.style & RunStyle.bold, isNot(0));
      expect([for (final b in both.blocks) if (b.kind == BlockKind.sectionTitle) b.segment], ['mishnah', 'gemara']);
      for (final mode in ['hebrew', 'translation', 'both', 'interlinear']) {
        final doc = renderSection('tal-bav-sef-yoma-002a.xml', xml, RenderOptions(mode: mode));
        final text = doc.blocks.map((b) => [b, ...b.hebrew, ...b.english].map((x) => x.plainText).join(' ')).join(' ');
        expect(text, contains('CC BY-NC'), reason: '$mode: the edition and its licence are on every page');
        expect(text.contains('Seven days'), mode != 'hebrew', reason: mode);
        expect(text.contains('שִׁבְעַת'), mode != 'translation', reason: mode);
      }
    });

    test('is not shown under a licence that does not let it be', () async {
      final free = FreeTexts.parse(_json, client: MockClient((r) async => _answer(_v3(licence: 'Copyright: someone'))), web: true);
      await expectLater(free.page('tal-bav-sef-yoma-002a.xml'), throwsFormatException);
    });

    test('comes from the export when the API will not answer, the whole book in one request a side', () async {
      final asked = <String>[];
      final free = FreeTexts.parse(_json, client: MockClient((r) async {
        asked.add(r.url.host);
        if (r.url.host == 'www.sefaria.org') return http.Response('key required', 401);
        final english = r.url.path.contains('/English/');
        return _answer({'license': 'CC-BY-NC', 'text': [[], [], [english ? 'one' : 'אחד'], [english ? 'two' : 'שנים']]});
      }), web: false);
      expect(utf8.decode(await free.page('tal-bav-sef-yoma-002a.xml')), allOf(contains('אחד'), contains('one')));
      expect(utf8.decode(await free.page('tal-bav-sef-yoma-002b.xml')), contains('two'));
      expect(asked, ['www.sefaria.org', 'storage.googleapis.com', 'storage.googleapis.com']);
    });

    test('is never asked of ArtScroll', () async {
      ArtScrollApi.free = FreeTexts.parse(_json, client: MockClient((r) async => _answer(_v3())));
      addTearDown(() => ArtScrollApi.free = null);
      final api = ArtScrollApi('0123456789abcdef0123456789abcdef', Transport(client: MockClient((r) async => fail('asked ArtScroll for ${r.url}'))));
      final sku = ArtScrollApi.free!.books.firstWhere((b) => b.title == 'Yoma' && b.talmud).sku;
      expect((jsonDecode(await api.getContents(sku)) as List).first, containsPair('filename', 'tal-bav-sef-yoma-002a.xml'));
      expect(await api.getFile('tal-bav-sef-yoma-002a.xml'), isNotEmpty);
      expect(await api.getExtraFiles(sku), isEmpty);
      expect(await api.canOpen(sku), isTrue);
    });
  });

  test('a quotation from it credits it, not ArtScroll', () {
    expect(passageCitation(location: 'Yoma 2a', book: 'Yoma', shelf: 'Talmud Bavli', free: 'Koren – Steinsaltz, William Davidson Edition'), 'Yoma 2a — Koren – Steinsaltz, William Davidson Edition, Sefaria');
  });

  test('on the printed page, phrases go with the line their words are in', () {
    PagePhrase phrase(String id, List<String> words) => PagePhrase(id, 'none', [PageRect(0, 10, 10, 0)], ['c-$id'], const [], [for (var i = 0; i < words.length; i++) '$id-$i'], words.join(' '));
    final printed = {'a': ['מאימתי', 'קורין'], 'b': ['את', 'שמע'], 'c': ['ק"ש', 'בערבין'], 'd': ['וחכ"א', 'עד', 'חצות']};
    final layout = DafLayout([for (final e in printed.entries) phrase(e.key, e.value)], const {}, {'c-b': ['b'], 'c-d': ['d']}, const {},
        {for (final e in printed.entries) for (final (i, w) in e.value.indexed) '${e.key}-$i': PageWord('${e.key}-$i', w, const [])});
    PhrasePair line(String he, String en) => PhrasePair([Run(he)], [Run(en)]);
    final grouped = dafByLines(layout, {'l1': line('מֵאֵימָתַי קוֹרִין אֶת שְׁמַע', 'From when'), 'l2': line('קְרִיאַת שְׁמַע בָּעֲרָבִין', 'the Shema'), 'l3': line('וַחֲכָמִים אוֹמְרִים עַד חֲצוֹת', 'until midnight')});
    expect([for (final p in grouped.phrases) (p.id, p.rid, p.words.length)], [('a', 'l1', 4), ('c', 'l2', 2), ('d', 'l3', 3)]);
    expect(grouped.phrases.first.comments, ['c-a', 'c-b']);
    expect(grouped.citedBy, {'c-b': ['a'], 'c-d': ['d']});
  });
}
