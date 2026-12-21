import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openscroll/core/catalog.dart';
import 'package:openscroll/core/daily_learning.dart';
import 'package:openscroll/core/references.dart';
import 'package:openscroll/core/search_engine.dart';
import 'package:openscroll/core/toc.dart';
import 'package:openscroll/render/model.dart';
import 'package:openscroll/render/xml_renderer.dart';

// Sample ArtScroll XML. It is the publisher's text, so it is not in this
// repository: point OPENSCROLL_SAMPLES at a folder holding these files (as
// fetched with your own account) and the tests that read them run.
const _samples = {
  'ksae-000.xml': 'sample1.xml',
  'ksae-001.xml': 'sample2.xml',
  'pesachim-099b.xml': '342f3c64b8a54d52aafa4fdceea75113.xml',
};

final _sampleDir = Platform.environment['OPENSCROLL_SAMPLES'] ?? '../static/data';
final _noSamples = _samples.values.any((f) => !File('$_sampleDir/$f').existsSync())
    ? 'needs sample XML in OPENSCROLL_SAMPLES'
    : null;

String fixture(String name) => File('$_sampleDir/${_samples[name]}').readAsStringSync();

void main() {
  group('renderer', () {
    late final ksa = fixture('ksae-001.xml');
    late final daf = fixture('pesachim-099b.xml');

    test('interlinear keeps both languages and every phrase', () {
      final doc = renderSection('ksae-001.xml', ksa, const RenderOptions(mode: 'interlinear'));
      expect(doc.docType, '3part');
      expect(doc.phraseOrder.length, 195);
      final first = doc.blocks.firstWhere((b) => b.kind == BlockKind.paragraph);
      expect(first.plainText, contains(RegExp('[א-ת]')));
      expect(first.plainText, contains('I have set Hashem before me constantly'));
      expect(first.unitId, 'ksae-001-eng-st-1');
    });

    test('hebrew view drops English headings and translation but keeps markers', () {
      final doc = renderSection('ksae-001.xml', ksa, const RenderOptions(mode: 'hebrew'));
      expect(doc.blocks.any((b) => b.kind == BlockKind.h2Title), isFalse);
      final first = doc.blocks.firstWhere((b) => b.kind == BlockKind.paragraph);
      expect(first.plainText, isNot(contains('constantly')));
      expect(first.runs.any((r) => r.noteId != null), isTrue, reason: 'markers are hoisted out of the translation');
      expect(first.dir, Dir.rtl);
    });

    test('side by side pairs each statement', () {
      final doc = renderSection('ksae-001.xml', ksa, const RenderOptions(mode: 'both'));
      final pairs = doc.blocks.where((b) => b.kind == BlockKind.parallel).toList();
      expect(pairs, isNotEmpty);
      expect(pairs.first.hebrew.first.plainText, contains(RegExp('[א-ת]')));
      expect(pairs.first.hebrew.first.plainText, isNot(contains('constantly')));
      expect(pairs.first.english.first.plainText, contains('constantly'));
      expect(doc.idIndex.containsKey('ksae-001-eng-ph-1'), isTrue);
    });

    test('no space is left before closing punctuation, and no stray backreferences', () {
      final doc = renderSection('ksae-001.xml', ksa, const RenderOptions(mode: 'interlinear'));
      final text = doc.blocks.map((b) => b.plainText).join(' ');
      expect(text, isNot(contains(r'\$1')));
      expect(text, contains('(Yirmiyah 23:24)'));
      expect(text, contains('who walk before God.²'));
      final kelalim = renderSection('ksae-000.xml', fixture('ksae-000.xml'), const RenderOptions(mode: 'translation'));
      expect(kelalim.blocks.map((b) => b.plainText).join(' '), contains('Tur and Shulchan Aruch'));
    });

    test('citations become references; off, their brackets go too', () {
      final on = renderSection('ksae-001.xml', ksa, const RenderOptions(mode: 'translation'));
      expect(on.refs.where((r) => r.kind == ReferenceKind.scripture), isNotEmpty);
      final off = renderSection('ksae-001.xml', ksa, const RenderOptions(mode: 'translation', sourceLinks: false));
      final text = off.blocks.map((b) => b.plainText).join(' ');
      expect(text, isNot(contains('()')));
      expect(text, isNot(contains('Tehillim 16:8')));
    });

    test('a daf has its Mishnah/Gemara headings and footnotes', () {
      final doc = renderSection('pesachim-099b.xml', daf, const RenderOptions(mode: 'translation'));
      expect(doc.isTalmud, isTrue);
      expect(doc.blocks.where((b) => b.kind == BlockKind.sectionTitle).map((b) => b.plainText), containsAll(['Mishnah', 'Gemara']));
      expect(doc.notes.length, 18);
      expect(doc.notes.first.paragraphs, isNotEmpty);
      expect(doc.pairs, isNotEmpty);
    });

    test('scripture citations resolve to a file and both language ids', () {
      final doc = renderSection('ksae-001.xml', ksa, const RenderOptions(mode: 'translation'));
      final tehillim = doc.refs.firstWhere((r) => r.kind == ReferenceKind.scripture && r.volumeId == '29');
      expect(tehillim.sku, 'TANACH');
      expect(tehillim.file, 'tan-29-16.xml');
      expect(tehillim.ids, ['tan-29-16-eng-s-8', 'tan-29-16-heb-s-8']);
      expect(tehillim.followable, isTrue);
    });
  }, skip: _noSamples);

  group('search', () {
    test('transliterations fold together', () {
      expect(skeleton('shabbos'), skeleton('shabbat'));
      expect(skeleton('berachah'), skeleton('bracha'));
      expect(skeleton('chanukah'), skeleton('hanukkah'));
    });

    test('passages are found by concept and spelling', skip: _noSamples, () {
      final passages = passagesFromXml(fixture('ksae-001.xml'), 'ksae-001.xml', 'Siman 1');
      expect(passages, isNotEmpty);
      final scorer = Scorer(passages);
      final hits = scorer.search(expandQuery('righteous'), sku: 'KSA1EI', book: 'Kitzur');
      expect(hits, isNotEmpty);
      final snip = snippet(hits.first.passage.en, expandQuery('righteous'));
      expect(snip.any((p) => p.hit), isTrue);
    });
  });

  group('contents', () {
    test('hebrew numerals', () {
      expect(hebrewNumeral(15), 'טו');
      expect(hebrewNumeral(16), 'טז');
      expect(hebrewNumeral(99), 'צט');
      expect(hebrewNumeral(420), 'תכ');
    });

    test('a daf cell prints the way the Talmud does', () {
      final cell = toCell(TocEntry({'toc_name2': 'pg12b', 'filename': 'x.xml'}));
      expect(cell.index, '12b');
      expect(cell.hebrew, 'יב:');
    });

    test('halachah titles lose their premise, not their predicate', () {
      expect(shortenTitle('The Laws Of The Morning Netilas Yadayim', 'halachah'), 'Morning Netilas Yadayim');
      expect(shortenTitle('The Prohibition For A Mourner To Marry', 'halachah'), 'The Prohibition For A Mourner To Marry');
    });

    test('singleton chapters collapse into one dense run', () {
      final toc = [
        for (var i = 1; i <= 3; i++) TocEntry({'toc_name1': 'Siman $i', 'toc_name2': '', 'filename': 's$i.xml'}),
        TocEntry({'toc_name1': 'Big', 'toc_name2': 'Introduction', 'filename': 'b0.xml'}),
        TocEntry({'toc_name1': 'Big', 'toc_name2': 'Part 1', 'filename': 'b1.xml'}),
      ];
      final sections = groupToc(toc);
      expect(sections.first, isA<TocDense>());
      expect((sections.first as TocDense).entries.length, 3);
      final group = sections.last as TocGroup;
      expect(group.intro?.filename, 'b0.xml');
      expect(group.entries.single.filename, 'b1.xml');
    });
  });

  group('daily learning', () {
    // Expected values from the web app's services/oraysa.ts.
    test('Oraysa matches the original schedule', () {
      expect(oraysaReading(DateTime(2026, 11, 19))!.reference, 'Kesubos 9a');
      expect(oraysaReading(DateTime(2026, 11, 20))!.reference, 'Review: Kesubos 7a–7b');
      expect(oraysaReading(DateTime(2026, 11, 21))!.reference, 'Review: Kesubos 8a–9a');
      expect(oraysaReading(DateTime(2026, 11, 22))!.reference, 'Kesubos 9b');
      expect(oraysaReading(DateTime(2025, 3, 7))!.reference, 'Review: Taanis 18b–19a');
      expect(oraysaReading(DateTime(2030, 1, 1))!.reference, 'Kiddushin 12b');
    });

    test('hebcal spellings match catalog titles', () {
      CatalogBook book(String title) => CatalogBook(id: title, slug: title, category: 'talmud-bavli', cat1: '', lang: 'english', title: title, description: '', volumes: const []);
      final books = [book('Shabbos'), book('Kesubos'), book('Berachos')];
      expect(pickBook(books, 'Shabbat')?.title, 'Shabbos');
      expect(pickBook(books, 'Ketubot')?.title, 'Kesubos');
      expect(pickBook(books, 'Berakhot')?.title, 'Berachos');
    });

    test('a daf reading finds its amud in the contents', () {
      final toc = [
        for (final p in ['pg2a', 'pg2b', 'pg3a', 'pg3b']) TocEntry({'toc_name2': p, 'filename': '$p.xml', 'page_type': 'xml'}),
      ];
      final reading = DailyReading(calendar: 'dafyomi', label: 'Daf Yomi', reference: 'X 3', book: 'X', position: 3);
      expect(findEntries(toc, reading).map((e) => e.filename), ['pg3a.xml', 'pg3b.xml']);
    });
  });
}
