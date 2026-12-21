import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openscroll/render/model.dart';
import 'package:openscroll/render/xml_renderer.dart';
import 'package:openscroll/state/settings.dart';
import 'package:openscroll/ui/reader/block_view.dart';
import 'package:openscroll/ui/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

// The publisher's shape (sec-type as it writes it, capitalised), invented words.
const _amud = '''<page type="translation"><talmud>
<section sec-type="Mishna" id="t-sec-1"><title>Mishnah</title><statement id="t-st-1" type="statement"><statement-para>
<phrase id="t-ph-1"><original>מאימתי</original><translation><bold>FROM WHEN</bold> may one recite</translation></phrase>
</statement-para></statement></section>
<section sec-type="Gemara" id="t-sec-2"><title>Gemara</title><statement id="t-st-2" type="question"><statement-para>
<phrase id="t-ph-2"><original>תנא</original><translation><bold>THE TANNA</bold> taught</translation></phrase>
</statement-para></statement></section>
<section sec-type="other" id="t-sec-3"><title>Some heading</title></section>
</talmud></page>''';

void main() {
  for (final mode in ['translation', 'hebrew', 'interlinear']) {
    test('Mishnah and Gemara openings are marked as segments in $mode', () {
      final doc = renderSection('t-002a.xml', _amud, RenderOptions(mode: mode));
      final titles = doc.blocks.where((b) => b.kind == BlockKind.sectionTitle).toList();
      expect(titles.map((b) => b.segment), ['mishnah', 'gemara', null]);
    });
  }

  testWidgets('a segment opening is drawn grand, an ordinary heading is not', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = Settings(await SharedPreferences.getInstance());
    final doc = renderSection('t-002a.xml', _amud, const RenderOptions(mode: 'interlinear'));
    final titles = doc.blocks.where((b) => b.kind == BlockKind.sectionTitle).toList();
    Future<void> pump(Block block) => tester.pumpWidget(MaterialApp(
          theme: buildTheme(Paper.light(0), Brightness.light),
          home: Scaffold(
            body: BlockView(
              block: block,
              doc: doc,
              style: ReadingStyle(settings, Paper.light(0), hebrewView: false),
              actions: BlockActions(onPhrase: (_, _) {}, onReference: (_) {}, onNote: (_) {}),
            ),
          ),
        ));
    await pump(titles[1]);
    expect(find.text('גְּמָרָא'), findsOneWidget);
    expect(find.text('GEMARA'), findsOneWidget);
    expect(find.bySemanticsLabel('Gemara'), findsOneWidget);
    await pump(titles[2]);
    expect(find.text('GEMARA'), findsNothing);
  });
}
