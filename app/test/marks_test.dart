import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openscroll/state/settings.dart';
import 'package:openscroll/ui/reader/block_view.dart';
import 'package:openscroll/ui/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:openscroll/core/bnh.dart';
import 'package:openscroll/render/model.dart';
import 'package:openscroll/render/tzuras_hadaf.dart';
import 'package:openscroll/ui/reader/marks.dart';

// Invented ids and text in the shapes the renderer and the server use.
SectionDoc doc() {
  final a = Block(BlockKind.paragraph)
    ..ids.add('x-p-1')
    ..runs.addAll([Run('one ', phraseId: 'x-ph-1'), Run('two ', phraseId: 'x-ph-2'), Run('three', phraseId: 'x-ph-3')]);
  final b = Block(BlockKind.paragraph)
    ..ids.add('x-p-2')
    ..runs.add(Run('four', phraseId: 'x-ph-4'));
  return SectionDoc(file: 'x.xml', docType: 'translation', subType: '', blocks: [a, b], notes: const [], refs: const [], pairs: const {});
}

BnhRecord rec(String type, String entity, {String entityType = 'single', String format = 'phrase'}) => BnhRecord({
      'bookmark_id': '$type-$entity',
      'record_type': type,
      'is_active': '1',
      'entity_id': entity,
      'entity_type': entityType,
      'entity_format': format,
      'filename': 'x.xml',
    });

void main() {
  paints();

  test('highlights colour their phrases; a range covers the phrases between', () {
    final m = SectionMarks.build([rec('H', 'x-ph-1:x-ph-3', entityType: 'multiple')], doc(), (_) => 0xffb3c4f0);
    expect(m.phraseColor.keys, ['x-ph-1', 'x-ph-2', 'x-ph-3']);
    expect(m.phraseColor['x-ph-2'], const Color(0xffb3c4f0));
  });

  test('a note or bookmark is a badge after the last phrase it covers', () {
    final m = SectionMarks.build([rec('N', 'x-ph-2'), rec('B', 'x-ph-3:x-ph-4', entityType: 'multiple')], doc(), (_) => null);
    expect(m.phraseBadges['x-ph-2']!.single.kind, BnhKind.note);
    expect(m.phraseBadges['x-ph-4']!.single.kind, BnhKind.bookmark);
  });

  test('a paragraph id marks the whole paragraph; unknown ids, ribbons and Vilna words are left out', () {
    final d = doc();
    final m = SectionMarks.build([
      rec('H', 'x-p-2'),
      rec('B', 'x-p-1'),
      rec('H', 'nowhere'),
      rec('R', ''),
      rec('H', 'tal-bav-vil-x-talmud-w1', format: 'words'),
    ], d, (_) => 0xfff9f7a9);
    expect(m.blockColor(d.blocks[1]), const Color(0xfff9f7a9));
    expect(m.blockColor(d.blocks[0]), isNull);
    expect(m.blockBadges(d.blocks[0]).single.kind, BnhKind.bookmark);
    expect(m.phraseColor, isEmpty);
  });

  test('the Vilna page keeps its Gemara words, with their boxes, in reading order', () {
    final layout = parseDafLayout('''
<page><talmud>
  <phrase id="ph-1" rid="eng-1" coordinates="[10,90,20,10];">
    <w c="[10,90,20,60];" id="t-talmud-w1">לפיכך</w> <w c="[10,55,20,30];" id="t-talmud-w2">נקראו</w>
  </phrase>
  <phrase id="ph-2" rid="eng-2" coordinates="[20,90,30,10];"><w c="[20,90,30,60];" id="t-talmud-w3">על</w><w id="no-box">x</w></phrase>
</talmud></page>''');
    expect(layout.words.keys, ['t-talmud-w1', 't-talmud-w2', 't-talmud-w3']);
    expect(layout.words['t-talmud-w2']!.text, 'נקראו');
    expect(layout.words['t-talmud-w2']!.rects.single.left, 30);
    expect(layout.phrases.first.words, ['t-talmud-w1', 't-talmud-w2']);
    expect(layout.phraseOfWord('t-talmud-w3')!.id, 'ph-2');
    expect(expandAnchor(['t-talmud-w1', 't-talmud-w3'], layout.words.keys.toList()), ['t-talmud-w1', 't-talmud-w2', 't-talmud-w3']);
  });
}

// The painting itself: a highlight, a note badge and the selection on one
// paragraph, in both directions, laid out and drawn without error.
void paints() {
  for (final (label, dir, texts) in [
    ('right to left, with vowel points', Dir.rtl, ['בְּרֵאשִׁית ', 'בָּרָא ', 'אֱלֹהִים']),
    ('left to right', Dir.ltr, ['In the ', 'beginning ', 'God created']),
  ]) {
    testWidgets('marks paint $label', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final settings = Settings(await SharedPreferences.getInstance());
      final block = Block(BlockKind.paragraph, dir: dir)
        ..runs.addAll([
          for (var i = 0; i < texts.length; i++) Run(texts[i], phraseId: 'x-ph-${i + 1}'),
        ]);
      final d = SectionDoc(file: 'x.xml', docType: 'translation', subType: '', blocks: [block], notes: const [], refs: const [], pairs: const {});
      final marks = SectionMarks.build([rec('H', 'x-ph-1:x-ph-2', entityType: 'multiple'), rec('N', 'x-ph-2')], d, (_) => 0xffb3c4f0);
      BnhRecord? opened;
      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(Paper.light(0), Brightness.light),
        home: Scaffold(
          body: BlockView(
            block: block,
            doc: d,
            style: ReadingStyle(settings, Paper.light(0), hebrewView: dir == Dir.rtl),
            actions: BlockActions(onPhrase: (_, _) {}, onReference: (_) {}, onNote: (_) {}, onRecord: (r, _) => opened = r),
            selectedPhrase: 'x-ph-3',
            marks: marks,
          ),
        ),
      ));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byWidgetPredicate((w) => w is CustomPaint && '${w.painter.runtimeType}' == '_MarksPainter'), findsOneWidget);
      expect(find.byWidgetPredicate((w) => w is CustomPaint && '${w.painter.runtimeType}' == '_HighlightPainter'), findsOneWidget);
      // The badge is a glyph in the paragraph, with the note's tap on it.
      final rich = tester.widget<RichText>(find.byType(RichText).first);
      final spans = <TextSpan>[];
      rich.text.visitChildren((s) {
        if (s is TextSpan) spans.add(s);
        return true;
      });
      final badge = spans.firstWhere((s) => s.text?.contains(String.fromCharCode(Icons.sticky_note_2.codePoint)) ?? false);
      (badge.recognizer! as TapGestureRecognizer).onTap!();
      expect(opened?.kind, BnhKind.note);
    });
  }
}
