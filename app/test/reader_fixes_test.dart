// The reader's intros, the Hebrew of an interlinear line, and the citation
// card's paragraphs. The publisher's shapes, invented words.
import 'dart:convert';

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openscroll/core/previews.dart';
import 'package:openscroll/render/model.dart';
import 'package:openscroll/render/xml_renderer.dart';
import 'package:openscroll/state/settings.dart';
import 'package:openscroll/ui/reader/block_view.dart';
import 'package:openscroll/ui/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _amud = '''<page type="translation"><talmud><section>
<statement id="t-st-1" type="question"><introduction><p indent="no">The Gemara opens a long matter.</p> <p>And it goes on in a second paragraph:</p></introduction><statement-para>
<phrase id="t-ph-1"><original>[אמר] רבי (פלוני)</original> <ts>— </ts><translation><bold>SAID</bold> the Rabbi</translation></phrase>
<phrase id="t-ph-2"><original>ההוא [מינא]<xref rid="t-fn-25" ref-type="footnote"><hebrew>[52]</hebrew></xref> דהוה</original> <ts>— </ts><translation><bold>THAT ONE</bold> who was there</translation></phrase>
</statement-para></statement>
<statement id="t-st-2" type="answer"><introduction><p>The Gemara answers:</p></introduction><statement-para>
<phrase id="t-ph-3"><original><extref uri="http://applinker.artscroll.com/talmudpage.aspx?XMLID=t-001a&amp;content-type=ph&amp;id=t-001a-ph-9" rid="t-001a-ph-9" rxmlpage="t-001a" category="talmud" book="X">„כדכתיב“</extref></original> <ts>— </ts><translation><bold>AS IT IS WRITTEN</bold></translation></phrase>
</statement-para></statement>
</section></talmud>
<fn-group type="regular"><footnote id="t-fn-25"><label>25.</label><p>A note.</p></footnote></fn-group></page>''';

// A Hebrew edition's intro, which is Hebrew.
const _hebrewEdition = '''<page type="translation" language="Hebrew"><talmud><section><statement id="h-st-1">
<introduction><p>הגמרא מבארת את הדבר:</p></introduction><statement-para>
<phrase id="h-ph-1"><original>מאי</original><translation>מה</translation></phrase>
</statement-para></statement></section></talmud></page>''';

SectionDoc _render(String mode, [String xml = _amud]) => renderSection('t-002a.xml', xml, RenderOptions(mode: mode));

bool _intro(Block b) => b.kind == BlockKind.introduction || b.kind == BlockKind.sectionIntro;

Block _blockOf(SectionDoc doc, String phrase) => doc.blocks.firstWhere((b) => b.runs.any((r) => r.phraseId == phrase));

void main() {
  group('intros', () {
    test('a second paragraph of an intro is drawn as part of it', () {
      final intros = _render('translation').blocks.where(_intro).toList();
      expect([for (final b in intros) b.plainText], ['The Gemara opens a long matter.', 'And it goes on in a second paragraph:', 'The Gemara answers:']);
      expect([for (final b in intros) b.joined], [false, true, false]);
    });

    test("a Hebrew edition's intro reads right to left", () {
      final intro = _render('translation', _hebrewEdition).blocks.firstWhere(_intro);
      expect(intro.dir, Dir.rtl);
      expect(_render('translation').blocks.firstWhere(_intro).dir, Dir.ltr);
    });

    test("a Hebrew edition's text reads right to left in every view, its Hebrew not isolated", () {
      for (final mode in ['translation', 'interlinear', 'hebrew']) {
        final block = _blockOf(_render(mode, _hebrewEdition), 'h-ph-1');
        expect(block.dir, Dir.rtl, reason: mode);
        expect(block.plainText, isNot(contains('\u2067')), reason: mode);
      }
    });

    test('hidden intros take their paragraphs with them', () {
      final doc = renderSection('t-002a.xml', _amud, const RenderOptions(mode: 'interlinear', showIntros: false));
      expect(doc.blocks.where(_intro), isEmpty);
    });
  });

  group('the Hebrew of an interlinear line', () {
    test('is kept in its own order and isolated right to left', () {
      final block = _blockOf(_render('interlinear'), 't-ph-1');
      final text = block.plainText;
      // Brackets where the publisher put them: the opening one first.
      expect(text, contains('\u2067[אמר] רבי (פלוני)\u2069'));
      // The isolates are runs of their own, outside the Hebrew's words.
      final hebrew = block.runs.where((r) => r.style & RunStyle.original != 0).map((r) => r.text).join();
      expect(hebrew.contains('\u2067') || hebrew.contains('\u2069'), isFalse);
    });

    test('and the Hebrew view keeps the order too, without isolates', () {
      final text = _blockOf(_render('hebrew'), 't-ph-3').plainText;
      expect(text, contains('„כדכתיב“'));
      expect(text, isNot(contains('\u2067')));
    });

    test('a footnote marked in the Hebrew is a marker, numbered as the note', () {
      final block = _blockOf(_render('interlinear'), 't-ph-2');
      final marker = block.runs.singleWhere((r) => r.noteId == 't-fn-25');
      expect(marker.text, '²⁵');
      expect(marker.phraseId, 't-ph-2');
      // The Hebrew around it survives whole.
      expect(block.plainText, contains('ההוא [מינא]²⁵ דהוה'));
    });

    test('a citation around words of the Hebrew leaves them plain', () {
      for (final mode in ['interlinear', 'hebrew']) {
        final runs = _blockOf(_render(mode), 't-ph-3').runs.where((r) => r.text.contains('כדכתיב'));
        expect(runs, isNotEmpty, reason: mode);
        expect(runs.every((r) => r.style & RunStyle.link == 0 && r.refIndex == null), isTrue, reason: mode);
      }
    });

    test('in the translation alone it follows the translation', () {
      final block = _blockOf(_render('translation'), 't-ph-2');
      expect(block.runs.where((r) => r.noteId == 't-fn-25'), hasLength(1));
    });

    testWidgets('the opening bracket is drawn at the right of the Hebrew', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final settings = Settings(await SharedPreferences.getInstance());
      final doc = _render('interlinear');
      final block = _blockOf(doc, 't-ph-1');
      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(Paper.light(0), Brightness.light),
        home: Scaffold(
          body: BlockView(
            block: block,
            doc: doc,
            style: ReadingStyle(settings, Paper.light(0), hebrewView: false),
            actions: BlockActions(onPhrase: (_, _) {}, onReference: (_) {}, onNote: (_) {}, onRecord: (_, _) {}),
          ),
        ),
      ));
      final para = tester.renderObject<RenderParagraph>(find.byType(RichText).first);
      final shown = para.text.toPlainText();
      Rect box(int at) => para.getBoxesForSelection(TextSelection(baseOffset: at, extentOffset: at + 1)).first.toRect();
      final open = shown.indexOf('[');
      final close = shown.indexOf(']');
      // Right to left: "[" before "אמר" in the text, to its right on the line,
      // and "]" after it, to its left.
      expect(box(open).left, greaterThan(box(open + 1).left));
      expect(box(close).right, lessThanOrEqualTo(box(close - 1).left + 0.5));
      // The Hebrew still sits before its English on the line.
      expect(box(shown.indexOf('SAID')).left, greaterThan(box(open).right));
    });
  });

  group('the citation card', () {
    test('picks the cited phrases, spaced, each paragraph in its own direction', () {
      final english = artscrollParas('t-002a.xml', _amud, ['t-ph-1', 't-ph-3'], hebrew: false);
      expect(english.map((p) => p.rtl), everyElement(isFalse));
      expect(english.map((p) => p.text).join('|'), 'SAID the Rabbi|AS IT IS WRITTEN');
      expect(english.first.runs.first.style & RunStyle.bold, RunStyle.bold);

      final hebrew = artscrollParas('t-002a.xml', _amud, ['t-ph-1', 't-ph-3'], hebrew: true);
      expect(hebrew.map((p) => p.rtl), everyElement(isTrue));
      expect(hebrew.map((p) => p.text).join('|'), '[אמר] רבי (פלוני)|„כדכתיב“');
    });

    test('a Sefaria passage: Hebrew then English, with its emphasis, without its notes', () {
      final body = utf8.encode(jsonEncode({
        'he': ['<b>שמע</b> ישראל&nbsp;ה׳<sup class="footnote-marker">1</sup><i class="footnote">a note</i>'],
        'text': ['<b>Hear</b>, O <i>Israel</i>&#8212;the Lord'],
      }));
      final paras = sefariaParas(body);
      expect([for (final p in paras) p.rtl], [true, false]);
      expect([for (final p in paras) p.text], ['שמע ישראל ה׳', 'Hear, O Israel—the Lord']);
      expect([for (final r in paras.last.runs) (r.text, r.style)], [('Hear', RunStyle.bold), (', O ', 0), ('Israel', RunStyle.italic), ('—the Lord', 0)]);
    });
  });
}
