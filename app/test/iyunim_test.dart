import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openscroll/render/model.dart';
import 'package:openscroll/render/xml_renderer.dart';
import 'package:openscroll/state/settings.dart';
import 'package:openscroll/ui/reader/block_view.dart';
import 'package:openscroll/ui/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

// The Mishnah's and the Yerushalmi's shape, invented words: iyunim are a
// `subnotes` group of footnotes, cited from inside the ordinary notes, and
// now and then from the text itself or from another iyun.
const _page = '''<page type="mishnah"><talmud><section><statement id="m-st-1"><statement-para>
<phrase id="m-ph-1"><translation>Words<xref rid="m-fn-1" ref-type="footnote" content-type="regular">[1]</xref> and more<xref rid="m-sn-3" ref-type="footnote" content-type="subnotes">[C]</xref></translation></phrase>
</statement-para></statement></section></talmud>
<fn-group type="regular">
<footnote id="m-fn-1"><label>1.</label><p>First note<xref rid="m-sn-1" ref-type="footnote" content-type="subnotes">[A]</xref>, and again<xref rid="m-sn-1" ref-type="footnote" content-type="subnotes">[A]</xref>.</p></footnote>
<footnote id="m-fn-2"><label>2.</label><p>Second note.</p></footnote>
</fn-group>
<fn-group type="subnotes">
<footnote id="m-sn-1"><label>A.</label><p>Deeper, see<xref rid="m-sn-2" ref-type="footnote" content-type="subnotes">[B]</xref>.</p></footnote>
<footnote id="m-sn-2"><label>B.</label><p>Deeper still.</p></footnote>
<footnote id="m-sn-3"><label>C.</label><p>Cited from the text.</p></footnote>
</fn-group></page>''';

void main() {
  final doc = renderSection('m.xml', _page, const RenderOptions(mode: 'translation'));
  List<String> ids(List<NoteEntry> entries) => [for (final e in entries) '${e.note.id}${e.subnotes.isEmpty ? '' : ' > ${e.subnotes.map((n) => n.id).join(' ')}'}'];

  test('subnotes are known as such, with the notes that cite them', () {
    expect([for (final n in doc.notes) n.isSubnote], [false, false, true, true, true]);
    expect(doc.note('m-fn-1')!.subnotes, ['m-sn-1']);
    expect(doc.note('m-sn-1')!.subnotes, ['m-sn-2']);
    // The marker is a link to the iyun.
    final marker = doc.note('m-fn-1')!.paragraphs.expand((p) => p).firstWhere((r) => r.noteId != null);
    expect(marker.noteId, 'm-sn-1');
    expect(marker.text, '[A]');
  });

  test('each mode places them as the publisher does', () {
    expect(ids(arrangeNotes(doc.notes, SubnoteMode.inline, doc.note)), ['m-fn-1 > m-sn-1 m-sn-2', 'm-fn-2', 'm-sn-3']);
    expect(ids(arrangeNotes(doc.notes, SubnoteMode.collapsed, doc.note)), ['m-fn-1 > m-sn-1 m-sn-2', 'm-fn-2', 'm-sn-3']);
    // Hidden: gone, except the one the text itself cites.
    expect(ids(arrangeNotes(doc.notes, SubnoteMode.hidden, doc.note)), ['m-fn-1', 'm-fn-2', 'm-sn-3']);
    expect(ids(arrangeNotes(doc.notes, SubnoteMode.bottom, doc.note)), ['m-fn-1', 'm-fn-2', 'm-sn-1', 'm-sn-2', 'm-sn-3']);
  });

  test('iyunim citing each other in a ring are placed once', () {
    Note n(String id, List<String> subs, {bool sub = true}) => Note(id: id, label: id, paragraphs: const [], text: id, isSubnote: sub, subnotes: subs);
    final notes = [n('f', ['a'], sub: false), n('a', ['b']), n('b', ['a'])];
    final byId = {for (final x in notes) x.id: x};
    expect(ids(arrangeNotes(notes, SubnoteMode.inline, (id) => byId[id])), ['f > a b']);
  });

  testWidgets('folded iyunim open on a tap', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = Settings(await SharedPreferences.getInstance())..subnotes = SubnoteMode.collapsed;
    final entry = arrangeNotes(doc.notes, settings.subnotes, doc.note).first;
    String? followed;
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Paper.light(0), Brightness.light),
      home: Scaffold(
        body: NoteWithSubnotes(
          entry: entry,
          style: ReadingStyle(settings, Paper.light(0), hebrewView: false),
          actions: BlockActions(onPhrase: (_, _) {}, onReference: (_) {}, onNote: (id) => followed = id),
        ),
      ),
    ));
    expect(find.text('A'), findsOneWidget);
    expect(find.byIcon(Icons.arrow_right), findsNWidgets(2));
    await tester.tap(find.text('A'));
    await tester.pump();
    expect(find.byIcon(Icons.arrow_drop_down), findsOneWidget);
    expect(find.textContaining('Deeper, see', findRichText: true), findsOneWidget);
    // The note's marker follows to its iyun.
    final rich = tester.widgetList<RichText>(find.byType(RichText)).firstWhere((r) => r.text.toPlainText().contains('First note'));
    TextSpan? marker;
    rich.text.visitChildren((s) {
      if (s is TextSpan && s.text == '[A]') marker = s;
      return marker == null;
    });
    (marker!.recognizer! as TapGestureRecognizer).onTap!();
    expect(followed, 'm-sn-1');
  });
}
