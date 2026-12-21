// Selecting a phrase with a tooltip must not move the paragraph: the tooltip
// floats in a Stack over the text, and the text keeps the width (and so the
// alignment) it had before.
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openscroll/render/model.dart';
import 'package:openscroll/state/settings.dart';
import 'package:openscroll/ui/reader/block_view.dart';
import 'package:openscroll/ui/reader/selection_tooltip.dart';
import 'package:openscroll/ui/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  for (final (name, runs) in [
    ('a short line', [Run('אֶת שְׁמַע', phraseId: 'p1')]),
    ('a justified paragraph', [
      Run('מֵאֵימָתַי קוֹרִין אֶת שְׁמַע בְּעַרְבִית מִשָּׁעָה שֶׁהַכֹּהֲנִים נִכְנָסִים ', phraseId: 'p1'),
      Run('לֶאֱכֹל בִּתְרוּמָתָן עַד סוֹף הָאַשְׁמוּרָה הָרִאשׁוֹנָה דִּבְרֵי רַבִּי אֱלִיעֶזֶר', phraseId: 'p2'),
    ]),
  ]) {
    testWidgets('Hebrew text stays put when its phrase shows a tooltip: $name', (tester) async {
      SharedPreferences.setMockInitialValues({'justify': true});
      final settings = Settings(await SharedPreferences.getInstance());
      final block = Block(BlockKind.paragraph, dir: Dir.rtl)..runs.addAll(runs);
      final d = SectionDoc(file: 'x.xml', docType: 'translation', subType: '', blocks: [block], notes: const [], refs: const [], pairs: const {});
      final anchors = SelectionAnchors();
      Future<Rect> shown(String? selected) async {
        await tester.pumpWidget(MaterialApp(
          theme: buildTheme(Paper.light(0), Brightness.light),
          home: Scaffold(
            body: SelectionAnchorScope(
              anchors: anchors,
              child: ListView(padding: const EdgeInsets.only(top: 120), children: [
                BlockView(
                  block: block,
                  doc: d,
                  style: ReadingStyle(settings, Paper.light(0), hebrewView: true),
                  actions: BlockActions(onPhrase: (_, _) {}, onReference: (_) {}, onNote: (_) {}, onRecord: (_, _) {}),
                  selectedPhrase: selected,
                ),
              ]),
            ),
          ),
        ));
        await tester.pump();
        final para = tester.renderObject<RenderParagraph>(find.byType(RichText).first);
        return para.localToGlobal(Offset.zero) & para.size;
      }

      final before = await shown(null);
      anchors.setTooltip([Run('the reading of the Shema', phraseId: 't')]);
      final after = await shown('p1');
      expect(find.byType(TooltipFace), findsOneWidget, reason: 'the tooltip is up');
      expect(after, before);

      // the highlight is painted over the phrase's own words
      final para = tester.renderObject<RenderParagraph>(find.byType(RichText).first);
      final phrase = runs.first.text;
      final words = para.getBoxesForSelection(TextSelection(baseOffset: 0, extentOffset: phrase.length)).map((b) => b.toRect()).toList();
      final paint = find.byWidgetPredicate((w) => w is CustomPaint && '${w.painter.runtimeType}' == '_HighlightPainter');
      expect(paint, findsOneWidget);
      final box = tester.renderObject<RenderBox>(paint);
      final boxes = ((tester.widget<CustomPaint>(paint).painter! as dynamic).boxes as List<TextBox>).map((b) => b.toRect()).toList();
      Rect global(RenderBox o, Rect r) => o.localToGlobal(r.topLeft) & r.size;
      final lit = boxes.map((r) => global(box, r)).reduce((a, b) => a.expandToInclude(b));
      // (a space at a line break hangs past the edge: not painted, not counted)
      final want = words.map((r) => global(para, r.intersect(Offset.zero & para.size))).reduce((a, b) => a.expandToInclude(b));
      expect(lit.left, closeTo(want.left, 3), reason: 'lit $lit, words $want');
      expect(lit.right, closeTo(want.right, 3), reason: 'lit $lit, words $want');
    });
  }
}
