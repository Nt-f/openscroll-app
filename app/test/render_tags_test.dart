import 'package:flutter_test/flutter_test.dart';
import 'package:openscroll/render/model.dart';
import 'package:openscroll/render/xml_renderer.dart';

// Every fixture here is hand-written: the publisher's shapes, invented words.

SectionDoc _render(String xml, {String mode = 'translation'}) => renderSection('t-001.xml', xml, RenderOptions(mode: mode));

String _text(SectionDoc doc) => doc.blocks.map((b) => b.plainText).join('\n');

void main() {
  test('the smart siddur off: smart-only variants hidden, conditions dropped', () {
    const xml = '''<page type="siddur"><originaltext><orig-section><orig-statement>
<orig-statement-para>
<variable><rules enabled="smart"/>Chosen for today</variable>
<variable><rules enabled="smart-no"/>Every variant</variable>
<orig-sentence><rules enabled="minyan"/>With a minyan</orig-sentence>
</orig-statement-para></orig-statement></orig-section></originaltext></page>''';
    final text = _text(_render(xml, mode: 'hebrew'));
    expect(text, isNot(contains('Chosen for today')));
    expect(text, contains('Every variant'));
    expect(text, contains('With a minyan'));
  });

  test("a congregation's response reads as a rubric, its arrow dropped", () {
    const xml = '''<page type="siddur"><originaltext><orig-section><orig-statement><orig-statement-para>
<orig-phrase id="p1"><original>ברוך</original></orig-phrase><cong-response>(<instructions-inline>— Cong.</instructions-inline>אמן.)<interlinear>Amen.</interlinear><interlinear-arrow>»</interlinear-arrow></cong-response>
</orig-statement-para></orig-statement></orig-section></originaltext></page>''';
    final doc = _render(xml, mode: 'hebrew');
    final text = _text(doc);
    expect(text, contains('Cong.'));
    expect(text, isNot(contains('»')));
    final cong = doc.blocks.expand((b) => b.runs).firstWhere((r) => r.text.contains('Cong.'));
    expect(cong.style & RunStyle.muted, isNot(0));
  });

  test('an interlinear cell keeps a verse number apart from its word', () {
    const xml = '''<page type="siddur" substylesheet="interlinear"><originaltext><orig-section><orig-statement><orig-statement-para>
<orig-phrase id="p1"><verse-nbr>א</verse-nbr>שלום<interlinear>peace</interlinear></orig-phrase>
</orig-statement-para></orig-statement></orig-section></originaltext></page>''';
    final cell = _render(xml, mode: 'hebrew').blocks.expand((b) => b.runs).firstWhere((r) => r.cell != null).cell!;
    expect(cell.hebrew, 'א שלום');
    expect(cell.gloss, 'peace');
  });

  test("a siddur's verse sources are notes its markers open", () {
    const xml = '''<page type="siddur"><translation><section><statement><statement-para>
<phrase id="p1"><translation>Praise<xref rid="t-src-1" ref-type="sources">1</xref></translation></phrase>
</statement-para></statement></section></translation>
<sources-group><source id="t-src-1"><label>(1)</label><p>Some Book 1:2.</p></source></sources-group></page>''';
    final doc = _render(xml);
    expect(doc.notes.single.id, 't-src-1');
    expect(doc.notes.single.text, contains('Some Book 1:2.'));
    expect(_text(doc), isNot(contains('Some Book')));
    expect(doc.blocks.expand((b) => b.runs).any((r) => r.noteId == 't-src-1'), isTrue);
  });

  test('a Chumash verse: chapter number, margin heading over it, verse number', () {
    const xml = '''<page type="chumash"><translation><section><statement><statement-para>
<sentence id="s1"><chapter-nbr>1</chapter-nbr><side-heading>The Start</side-heading><verse-nbr>1</verse-nbr><phrase id="ph1"><translation>In the first.</translation></phrase></sentence>
<sentence id="s2"><verse-nbr>2</verse-nbr><phrase id="ph2"><translation>Then the second.</translation></phrase></sentence>
</statement-para></statement></section></translation></page>''';
    final doc = _render(xml);
    final kinds = doc.blocks.map((b) => b.kind).toList();
    expect(kinds.first, BlockKind.sideHeading);
    expect(doc.blocks.first.plainText, 'The Start');
    final verse = doc.blocks[1];
    expect(verse.plainText, startsWith('\u20681\u2069'));
    expect(verse.plainText, contains('In the first.'));
    expect(verse.plainText, contains('\u20682\u2069 Then'));
    expect(verse.runs.first.style & RunStyle.lead, isNot(0));
    expect(verse.ids, contains('s1'));
  });

  test('dialogue opens a new paragraph of the same kind', () {
    const xml = '''<page type="3part"><talmud><section><statement><statement-para>
<phrase id="a"><translation>He asked.<dialogue/>She answered.</translation></phrase>
</statement-para></statement></section></talmud></page>''';
    final paragraphs = _render(xml).blocks.where((b) => b.kind == BlockKind.paragraph).map((b) => b.plainText).toList();
    expect(paragraphs, ['He asked.', 'She answered.']);
  });

  test('superscript digits are set as superscripts', () {
    const xml = '''<page type="3part"><talmud><section><statement><statement-para>
<phrase id="a"><translation>x<superscript>2</superscript> and y<superscript>,</superscript></translation></phrase>
</statement-para></statement></section></talmud></page>''';
    expect(_text(_render(xml)), contains('x²'));
  });

  test('an epigraph: the verse, then its translation outside the Hebrew view', () {
    const xml = '''<page type="3part"><talmud><section><epigraph><original-verse>פסוק</original-verse> <translation-verse>A verse</translation-verse></epigraph>
<statement><statement-para><phrase id="a"><translation>Body.</translation></phrase></statement-para></statement></section></talmud></page>''';
    final en = _render(xml).blocks.where((b) => b.kind == BlockKind.epigraph).toList();
    expect(en.map((b) => b.dir), [Dir.rtl, Dir.ltr]);
    expect(en.last.plainText, 'A verse');
    final he = _render(xml, mode: 'hebrew').blocks.where((b) => b.kind == BlockKind.epigraph).toList();
    expect(he.single.plainText, 'פסוק');
  });

  test("Insights after the text keep their title and their ids", () {
    const xml = '''<page type="3part"><talmud><section><statement><statement-para><phrase id="a"><translation>Body.</translation></phrase></statement-para></statement></section></talmud>
<fn-group/>
<insight-group><insight id="t-is-A"><p><flower>♠</flower><label>Insight A</label><bold>: A Title</bold></p><p indent="yes">First paragraph.</p></insight></insight-group></page>''';
    final doc = _render(xml);
    final insight = doc.blocks.where((b) => b.kind == BlockKind.insight).toList();
    expect(insight.length, 2);
    expect(insight.first.plainText, 'Insight A: A Title');
    expect(doc.idIndex['t-is-A'], doc.blocks.indexOf(insight.first));
    expect(_render(xml, mode: 'hebrew').blocks.any((b) => b.kind == BlockKind.insight), isFalse);
  });

  test('a CALS table is one block of rows and cells', () {
    const xml = '''<page type="3part"><talmud><section><statement>
<table frame="all"><tgroup cols="2"><colspec colname="c1"/><colspec colname="c2"/>
<thead><row><entry>Kind</entry><entry>Measure</entry></row></thead>
<tbody><row><entry>Flour</entry><entry><italic>three</italic> parts</entry></row><row><entry/><entry/></row></tbody></tgroup></table>
</statement></section></talmud></page>''';
    final table = _render(xml).blocks.singleWhere((b) => b.kind == BlockKind.table);
    expect(table.headerRows, 1);
    expect(table.rows.length, 2);
    expect(table.rows[1].map((c) => c.map((r) => r.text).join()), ['Flour', 'three parts']);
  });

  test('a table and a list inside a footnote are read row by row', () {
    const xml = '''<page type="3part"><talmud><section><statement><statement-para><phrase id="a"><translation>Body<xref rid="fn-1">1</xref></translation></phrase></statement-para></statement></section></talmud>
<fn-group><footnote id="fn-1"><label>1.</label><p>Before.</p>
<table><tgroup cols="2"><tbody><row><entry>A</entry><entry>B</entry></row></tbody></tgroup></table>
<list><list-item>First item.</list-item><list-item>Second item.</list-item></list><p><starting-words>Opening words</starting-words> then.</p></footnote></fn-group></page>''';
    final note = _render(xml).notes.single;
    final paragraphs = note.paragraphs.map((p) => p.map((r) => r.text).join()).toList();
    expect(paragraphs, ['Before.', 'A | B', 'First item.', 'Second item.', 'Opening words then.']);
    expect(note.paragraphs.last.first.style & RunStyle.bold, isNot(0));
  });

  test('an index: headword, locators, subentries, note', () {
    const xml = '''<page type="3part"><index><h1-title>Index</h1-title>
<entry id="e1"><term>Alpha</term> <locators><locator>12</locator><locator>14</locator></locators>
<subentries><subentry><term>beta </term> <locators><locator>3</locator></locators></subentry></subentries>
<note>A note on it.</note></entry></index></page>''';
    final doc = _render(xml);
    final entry = doc.blocks.firstWhere((b) => b.kind == BlockKind.indexEntry);
    expect(entry.plainText, 'Alpha 12, 14');
    expect(entry.runs.first.style & RunStyle.bold, isNot(0));
    expect(doc.blocks.firstWhere((b) => b.kind == BlockKind.indexSub).plainText, 'beta 3');
    expect(doc.blocks.firstWhere((b) => b.kind == BlockKind.aside).plainText, 'A note on it.');
  });

  test('commentary separators and 3D models are dropped everywhere', () {
    const xml = '''<page type="3part"><talmud><section><statement><statement-para>
<phrase id="a"><translation>One<rashi-sep>x</rashi-sep> two<img3d src="m.obj"/></translation></phrase>
</statement-para></statement></section></talmud></page>''';
    final doc = _render(xml);
    expect(_text(doc), 'One two');
    expect(doc.pairs['a']!.translation.map((r) => r.text).join(), 'One two');
  });

  test("the Hebrew view of a siddur: no stray English markers, the laws read left to right", () {
    const xml = '''<page type="siddur"><originaltext><orig-section><orig-statement><orig-statement-para>
<orig-phrase id="p1"><original>ברוך</original></orig-phrase></orig-statement-para></orig-statement></orig-section></originaltext>
<translation><section><statement><statement-para><phrase id="p2"><translation>Blessed<xref rid="fn-9">9</xref></translation></phrase></statement-para></statement></section></translation>
<law-group><law id="l1"><p>A law in English.</p></law></law-group></page>''';
    final blocks = _render(xml, mode: 'hebrew').blocks;
    expect(blocks.expand((b) => b.runs).any((r) => r.noteId == 'fn-9'), isFalse);
    final law = blocks.firstWhere((b) => b.plainText == 'A law in English.');
    expect(law.dir, Dir.auto);
  });

  test('in the interlinear siddur a response is a cell, its rubric beside it', () {
    const xml = '''<page type="siddur" substylesheet="interlinear"><originaltext><orig-section><orig-statement><orig-statement-para>
<cong-response>(<instructions-inline>— Cong.</instructions-inline>אמן.)<interlinear>Amen.</interlinear><interlinear-arrow>»</interlinear-arrow></cong-response>
</orig-statement-para></orig-statement></orig-section></originaltext></page>''';
    final runs = _render(xml, mode: 'hebrew').blocks.expand((b) => b.runs).toList();
    final cell = runs.firstWhere((r) => r.cell != null).cell!;
    expect(cell.hebrew, '(אמן.)');
    expect(cell.gloss, 'Amen.');
    expect(cell.arrow, '«');
    expect(runs.firstWhere((r) => r.text.contains('Cong.')).style & RunStyle.muted, isNot(0));
  });

  test('a restyled syllable stays in its word; a rubric keeps its spaces', () {
    const xml = '''<page type="siddur"><translation><section><statement><statement-para>
<phrase id="a"><translation><bold-italic>A</bold-italic><small-caps-bold-italic>ni</small-caps-bold-italic> said<instructions-inline>read aloud</instructions-inline>then</translation></phrase>
</statement-para></statement></section></translation></page>''';
    expect(_text(_render(xml)), 'Ani said \u2068read\u00a0aloud\u2069 then');
  });

  test("a table's spanning first row is its caption", () {
    const xml = '''<page type="siddur"><translation><section><statement>
<table frame="all"><tgroup cols="2"><tbody><row><entry namest="c1" nameend="c2">IF IT FALLS ON A DAY</entry></row>
<row><entry>S</entry><entry>M</entry></row><row><entry>1</entry><entry>2</entry></row></tbody></tgroup></table>
</statement></section></translation></page>''';
    final blocks = _render(xml).blocks;
    expect(blocks.map((b) => b.kind), [BlockKind.count, BlockKind.table]);
    expect(blocks.first.plainText, 'IF IT FALLS ON A DAY');
    expect(blocks.last.rows.length, 2);
  });

  test("the Yerushalmi's variant notes follow the text, a paragraph per break", () {
    const xml = '''<page type="3part"><talmud><section><statement id="x-st-1"><statement-para><phrase id="a"><translation>Body<xref rid="t-sn-1">A</xref></translation></phrase></statement-para></statement></section></talmud>
<fn-group><footnote id="t-sn-1"><p>See the note.</p></footnote></fn-group>
<notes>A first note. A second note.</notes><notes></notes></page>''';
    final notes = _render(xml).blocks.where((b) => b.kind == BlockKind.insight).map((b) => b.plainText).toList();
    expect(notes, ['A first note.', 'A second note.']);
  });

  test('both views: a schedule panel stays a panel inside its passage', () {
    const xml = '''<page type="3part"><talmud><section><statement id="x-st-1"><statement-para>
<phrase id="ph1"><original>היום</original><translation>Today.</translation></phrase></statement-para>
<schedule-calendar>Regular year: 1 Tishrei</schedule-calendar>
</statement></section></talmud></page>''';
    final doc = renderSection('t-001.xml', xml, const RenderOptions(mode: 'both'));
    final pair = doc.blocks.singleWhere((b) => b.kind == BlockKind.parallel);
    expect(pair.english.map((b) => b.kind), contains(BlockKind.boxed));
    expect(pair.hebrew.map((b) => b.plainText).join(), contains('היום'));
  });

  test('every tag of the report has a decision', () {
    for (final t in ['sentence', 'elucidation', 'comment-sep', 'baal_haturim-sep', 'rules', 'entry', 'cell']) {
      expect(isHandledTag(t), isTrue, reason: t);
    }
    expect(isHandledTag('no-such-tag'), isFalse);
  });
}
