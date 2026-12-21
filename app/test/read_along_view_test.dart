// Read-along in the block view: the lit word is painted, and a tap on a word
// reports that word's place in the block's own text, past a note badge (a
// glyph in the span that is not in the block's text).
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openscroll/core/bnh.dart';
import 'package:openscroll/core/readalong/words.dart';
import 'package:openscroll/render/model.dart';
import 'package:openscroll/state/settings.dart';
import 'package:openscroll/ui/reader/block_view.dart';
import 'package:openscroll/ui/reader/marks.dart';
import 'package:openscroll/ui/reader/read_along_marks.dart';
import 'package:openscroll/ui/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  tearDown(() {
    readAlongActive.value = false;
    readAlongMark.value = null;
    readAlongTap = null;
  });

  testWidgets('read-along: the lit word paints and a tap finds its word past a badge', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = Settings(await SharedPreferences.getInstance());
    final block = Block(BlockKind.paragraph, dir: Dir.rtl)
      ..runs.addAll([
        Run('מֵאֵימָתַי קוֹרִין ', phraseId: 'x-ph-1'),
        Run('אֶת שְׁמַע ', phraseId: 'x-ph-2'),
        Run('בְּעַרְבִית', phraseId: 'x-ph-3'),
      ]);
    final d = SectionDoc(file: 'x.xml', docType: 'translation', subType: '', blocks: [block], notes: const [], refs: const [], pairs: const {});
    // a note on the first phrase: its badge glyph sits in the span after it
    final marks = SectionMarks.build([
      BnhRecord({
        'bookmark_id': 'N-1', 'record_type': 'N', 'is_active': '1', 'entity_id': 'x-ph-1', //
        'entity_type': 'single', 'entity_format': 'phrase', 'xml_id': 'x.xml', 'note_text': 'n',
      }),
    ], d, (_) => 0xffb3c4f0);
    final words = readWords(readAlongText(block));
    expect([for (final w in words) w.text], ['מֵאֵימָתַי', 'קוֹרִין', 'אֶת', 'שְׁמַע', 'בְּעַרְבִית']);

    var phraseTaps = 0;
    final taps = <int>[];
    readAlongTap = (b, offset) {
      expect(identical(b, block), isTrue);
      taps.add(offset);
    };
    readAlongActive.value = true;
    readAlongMark.value = ReadAlongMark(block, words[3].start, words[3].end);
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Paper.light(0), Brightness.light),
      home: Scaffold(
        body: BlockView(
          block: block,
          doc: d,
          style: ReadingStyle(settings, Paper.light(0), hebrewView: true),
          actions: BlockActions(onPhrase: (_, _) => phraseTaps++, onReference: (_) {}, onNote: (_) {}, onRecord: (_, _) {}),
          marks: marks,
        ),
      ),
    ));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byWidgetPredicate((w) => w is CustomPaint && '${w.painter.runtimeType}' == '_MarksPainter'), findsOneWidget);

    // tap the middle of each word, found in the laid-out paragraph's own text
    final para = tester.renderObject<RenderParagraph>(find.byType(RichText).first);
    final shown = para.text.toPlainText();
    expect(shown.length, greaterThan(readAlongText(block).length), reason: 'the badge is in the span');
    for (final (i, w) in words.indexed) {
      final at = shown.indexOf(w.text);
      final boxes = para.getBoxesForSelection(TextSelection(baseOffset: at, extentOffset: at + w.text.length));
      final r = boxes.first.toRect();
      await tester.tapAt(para.localToGlobal(r.center));
      await tester.pump();
      expect(taps.last, inInclusiveRange(w.start, w.end), reason: 'word $i ${w.text}');
    }
    expect(phraseTaps, 0, reason: 'phrase taps are off while reading along');

    // off again: the mark goes, phrases are tappable again
    readAlongActive.value = false;
    readAlongMark.value = null;
    await tester.pump();
    // a note is a badge, not a band: with the word unlit nothing is painted
    expect(find.byWidgetPredicate((w) => w is CustomPaint && '${w.painter.runtimeType}' == '_MarksPainter'), findsNothing);
  });
}
