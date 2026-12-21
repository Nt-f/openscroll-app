import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openscroll/render/model.dart';
import 'package:openscroll/render/tzuras_hadaf.dart';
import 'package:openscroll/ui/reader/page_views.dart';
import 'package:openscroll/ui/reader/selection_tooltip.dart';
import 'package:openscroll/ui/theme.dart';

// A hand-written miniature of a Vilna coordinate map: the shape of the
// publisher's file (Gemara phrases carrying comment-sep / comment-sepx links,
// comment groups with per-line coordinates, margin notes reached by c-char
// markers), with invented text and ids.
const _fixture = '''
<page id="tal-bav-vil-test-002a" type="original">
  <talmud id="t">
    <section>
      <phrase id="p1" rid="eng-1" coordinates="[100,500,110,400];">
        <w id="w1">alef</w>
        <comment-sep rid="rashi-1" start-word="w1" end-word="w1" content-type="rashi" coordinates="[100,500,110,450];"/>
        <comment-sep rid="tos-1" start-word="w1" end-word="w1" content-type="tosefos" coordinates="[100,500,110,450];"/>
        <c-char id="mh-cc-1" rid="mh-1" content-type="MesoresHashas">a)</c-char>
        <c-char id="to-cc-1" rid="to-1" content-type="TorahOhr"/>
        <c-char id="mh-cc-1x" rid="mh-1" content-type="MesoresHashas"/>
      </phrase>
      <phrase id="p2" rid="eng-2" coordinates="[110,500,120,400];[120,500,130,420];">
        <w id="w2">bet</w>
        <comment-sep rid="rashi-2" content-type="rashi" coordinates="[110,500,120,460];"/>
        <comment-sepx rid="rashi-2" content-type="rashi" coordinates="[120,500,130,460];"/>
        <comment-sepx rid="tos-1" content-type="tosefos" coordinates="[120,480,130,440];"/>
        <c-char id="em-cc-1" rid="em-1" content-type="EinMishpat"/>
      </phrase>
      <phrase id="p3" rid="eng-3" coordinates="[130,500,140,400];">
        <comment-sep rid="missing" content-type="rashi" coordinates="[130,500,140,460];"/>
        <c-char id="em-cc-1b" rid="em-1" content-type="EinMishpat"/>
        <c-char id="gone-cc" rid="no-such-note" content-type="gilion"/>
        <c-char id="gl-cc-1" rid="gl-1" content-type="gilion"/>
      </phrase>
      <phrase id="p4" coordinates="[140,500,150,400];"/>
    </section>
  </talmud>
  <commentaries>
    <comment-group content-type="rashi">
      <comment id="rashi-1" coordinates="[50,300,60,200];[60,300,70,200];">
        <starting-words>alef.</starting-words> gloss
      </comment>
      <comment id="rashi-2" coordinates="[70,300,80,200];[80,250,80,250];"><starting-words>bet.</starting-words></comment>
      <comment id="rashi-unlinked" coordinates="[90,300,100,200];"/>
    </comment-group>
    <comment-group content-type="tosefos">
      <comment id="tos-1" coordinates="[50,700,60,600];"><starting-words>alef  bet.</starting-words></comment>
    </comment-group>
  </commentaries>
  <annotations>
    <note-group content-type="MesoresHashas">
      <note id="mh-1" coordinates="[10,800,20,760];" rid="mh-cc-1" content-type="MesoresHashas"><label><w id="mh-1-w1">a</w>)</label> <extref uri="x"><w id="mh-1-w2">Megillah</w> <w id="mh-1-w3">20b</w></extref>, </note>
    </note-group>
    <note-group content-type="TorahOhr">
      <note id="to-1" coordinates="[20,800,30,760];[30,800,40,760];"><label>1.</label> <w>a</w>   <w>verse</w> <w>(Psalms)</w></note>
    </note-group>
    <note-group content-type="EinMishpat">
      <note id="em-1" coordinates="[40,800,50,760];" content-type="EinMishpat">
        <alt-label><w>ten</w></alt-label>
        <label><w>bet</w></label>
        <w>Rambam</w> <w>1:2</w>
      </note>
    </note-group>
    <note-group content-type="gilion">
      <note id="gl-1"><starting-words><w>gemara</w> <w>words.</w></starting-words> <w>see</w> <w>elsewhere</w></note>
    </note-group>
    <note-group content-type="StandardVilnaLocation">
      <note id="svl-1"><label>33a</label></note>
    </note-group>
  </annotations>
</page>
''';

void main() {
  group('tzuras hadaf layout', () {
    final layout = parseDafLayout(_fixture);

    test('reads phrases with an elucidation rid and coordinates', () {
      expect(layout.phrases.map((p) => p.id), ['p1', 'p2', 'p3']); // p4 has no rid
      expect(layout.phrases[1].rects.length, 2);
      expect(layout.phrases[0].rects.single.top, 100);
      expect(layout.phrases[0].rects.single.left, 400);
    });

    test('links each phrase to its comments, sep and sepx alike, once each', () {
      expect(layout.phrases[0].comments, ['rashi-1', 'tos-1']);
      expect(layout.phrases[1].comments, ['rashi-2', 'tos-1']);
      // A link to a comment the page does not have is dropped, not kept dangling.
      expect(layout.phrases[2].comments, isEmpty);
    });

    test('reads comments with their kind, lines and dibur hamaschil', () {
      final rashi = layout.comments['rashi-1']!;
      expect(rashi.kind, 'rashi');
      expect(rashi.rects.length, 2);
      expect(rashi.startingWords, 'alef.');
      expect(layout.comments['tos-1']!.kind, 'tosefos');
      expect(layout.comments['tos-1']!.startingWords, 'alef bet.');
      // A zero-size box (a line break) is not a line.
      expect(layout.comments['rashi-2']!.rects.length, 1);
    });

    test('knows which phrases cite each comment', () {
      expect(layout.citedBy['tos-1'], ['p1', 'p2']);
      expect(layout.citedBy['rashi-2'], ['p2']);
      expect(layout.citedBy.containsKey('rashi-unlinked'), isFalse);
    });

    test('links each phrase to the margin notes its markers name, once each', () {
      // Two markers for the same Mesoras HaShas collapse; page order is kept.
      expect(layout.phrases[0].notes, ['mh-1', 'to-1']);
      // One Ein Mishpat entry covering two spans of Gemara is shown on both.
      expect(layout.phrases[1].notes, ['em-1']);
      // A marker naming a note the file lacks is dropped, the rest kept.
      expect(layout.phrases[2].notes, ['em-1', 'gl-1']);
      expect(layout.notes.containsKey('no-such-note'), isFalse);
    });

    test('reads notes with their kind, their sign lifted out of the body', () {
      final mh = layout.notes['mh-1']!;
      expect(mh.kind, 'MesoresHashas');
      expect(mh.label, 'a)');
      // The separating comma the margin prints after a reference is dropped.
      expect(mh.text, 'Megillah 20b');
      expect(mh.rects.length, 1);
      expect(layout.notes['to-1']!.text, 'a verse (Psalms)');
      expect(layout.notes['to-1']!.rects.length, 2);
    });

    test('lifts both of Ein Mishpat\'s signs and shows its label', () {
      final em = layout.notes['em-1']!;
      expect(em.label, 'bet');
      expect(em.text, 'Rambam 1:2');
    });

    test('keeps a note with no sign, and one that is only a sign', () {
      // Gilyon HaShas opens on its catchwords instead of a sign; they stay.
      expect(layout.notes['gl-1']!.label, isEmpty);
      expect(layout.notes['gl-1']!.text, 'gemara words. see elsewhere');
      expect(layout.notes['gl-1']!.rects, isEmpty);
      expect(layout.notes['svl-1']!.label, '33a');
      expect(layout.notes['svl-1']!.text, isEmpty);
    });

    test('names each apparatus as the page does', () {
      expect(apparatusName('MesoresHashas'), 'מסורת הש״ס');
      expect(apparatusName('EinMishpat'), 'עין משפט נר מצוה');
      expect(apparatusName('TorahOhr'), 'תורה אור השלם');
      expect(apparatusName('gilion'), 'גליון הש״ס');
      // An unknown kind is shown as spelled, not dropped.
      expect(apparatusName('SomethingNew'), 'SomethingNew');
    });

    test('a page without annotations has no notes', () {
      final bare = parseDafLayout('<page><talmud><phrase id="p" rid="r" coordinates="[1,9,9,1];"><c-char rid="x"/></phrase></talmud></page>');
      expect(bare.notes, isEmpty);
      expect(bare.phrases.single.notes, isEmpty);
    });

    test('an unreadable file is an empty page, not an error', () {
      expect(parseDafLayout('<page><unclosed>').phrases, isEmpty);
    });

    test('companions follow the daf name', () {
      // The publisher's tractate names carry underscores.
      final c = tzurasHadafCompanions('tal-bav-eng-bava_kamma-020b.xml')!;
      expect(c.pdf, 'tal-bav-vil-bava_kamma-020b.pdf');
      expect(c.xml, 'tal-bav-vil-bava_kamma-020b.xml');
      final d = tzurasHadafCompanions('tal-bav-heb-berachos-002a.xml')!;
      expect(d.translation, 'tal-bav-eng-berachos-002a.xml');
      expect(tzurasHadafCompanions('tal-bav-eng-berachos-intro.xml'), isNull);
      final y = tzurasHadafCompanions('tal-yer-heb-maaser_sheni-003a.xml')!;
      expect(y.pdf, 'tal-yer-vil-maaser_sheni-003a.pdf');
      expect(y.translation, 'tal-yer-eng-maaser_sheni-003a.xml');
    });
  });

  group('tooltip margin notes', () {
    Widget face(List<PageNote> notes) => MaterialApp(
      theme: buildTheme(Paper.light(0), Brightness.light),
      home: Scaffold(body: Center(child: TooltipFace(runs: [Run('the words')], hebrew: false, notes: notes))),
    );
    PageNote note(String id, String kind, String text) => PageNote(id, kind, 'א)', text, const []);

    testWidgets('a couple of notes show open, named by their apparatus', (tester) async {
      await tester.pumpWidget(face([note('a', 'MesoresHashas', 'מגילה כ:')]));
      expect(find.text('the words'), findsOneWidget);
      expect(find.text('Margin notes · 1'), findsOneWidget);
      expect(find.text('מסורת הש״ס'), findsOneWidget);
      expect(find.textContaining('מגילה כ:', findRichText: true), findsOneWidget);
    });

    testWidgets('many notes start folded under their header and open on a tap', (tester) async {
      await tester.pumpWidget(face([
        note('a', 'MesoresHashas', 'מגילה כ:'),
        note('b', 'EinMishpat', 'מיי׳ פ״א'),
        note('c', 'TorahOhr', 'פסוק'),
      ]));
      expect(find.text('Margin notes · 3'), findsOneWidget);
      expect(find.text('תורה אור השלם'), findsNothing);
      await tester.tap(find.text('Margin notes · 3'));
      await tester.pump();
      expect(find.text('תורה אור השלם'), findsOneWidget);
    });

    testWidgets('only the notes take taps; the rest of the face lets them through to the page', (tester) async {
      var page = 0;
      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(Paper.light(0), Brightness.light),
        home: Scaffold(
          body: Stack(children: [
            Positioned.fill(child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => page++)),
            Center(child: TooltipFace(runs: [Run('the words')], hebrew: false, notes: [note('a', 'TorahOhr', 'פסוק')])),
          ]),
        ),
      ));
      await tester.tap(find.text('the words'));
      expect(page, 1);
      await tester.tap(find.text('Margin notes · 1'));
      await tester.pump();
      expect(page, 1);
      expect(find.text('תורה אור השלם'), findsNothing);
    });

    testWidgets('reader mode opens them however many there are', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(Paper.light(0), Brightness.light),
        home: Scaffold(body: Center(child: TooltipFace(runs: const [], hebrew: false, notesOpen: true, notes: [for (final k in ['a', 'b', 'c']) note(k, 'gilion', k)]))),
      ));
      expect(find.text('גליון הש״ס'), findsNWidgets(3));
    });
  });

  testWidgets('the daf tooltip goes when tapped, anywhere on it; its notes are open and do not fold', (tester) async {
    var dismissed = 0;
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Paper.light(0), Brightness.light),
      home: Scaffold(
        body: Center(
          child: TooltipFace(
            runs: [Run('he said')],
            hebrew: false,
            notes: [for (final k in ['a', 'b', 'c']) PageNote(k, 'gilion', 'א)', k, const [])],
            onDismiss: () => dismissed++,
          ),
        ),
      ),
    ));
    expect(find.text('גליון הש״ס'), findsNWidgets(3), reason: 'three notes, open without asking');
    expect(find.byIcon(Icons.expand_less), findsNothing);
    expect(find.byIcon(Icons.expand_more), findsNothing);
    await tester.tap(find.text('he said', findRichText: true));
    await tester.tap(find.text('גליון הש״ס').first);
    expect(dismissed, 2);
  });

  group('daf tooltip placement', () {
    const page = Size(390, 550);
    const tall = Size(300, 320);

    test('over the phrase when there is room', () {
      final at = DafTooltipLayout(const Rect.fromLTRB(100, 400, 200, 410)).getPositionForChild(page, tall);
      expect(at.dy, 400 - 8 - 320);
    });

    test('under a phrase near the top, so it stays on the page and in reach', () {
      final at = DafTooltipLayout(const Rect.fromLTRB(100, 60, 200, 70)).getPositionForChild(page, tall);
      expect(at.dy, 70 + 8);
      expect(at.dx, greaterThanOrEqualTo(0));
      expect(at.dx + tall.width, lessThanOrEqualTo(page.width));
    });

    test('words panned up to the top: the tooltip goes under them rather than off the screen', () {
      final pin = TooltipPin();
      final first = DafTooltipLayout(const Rect.fromLTRB(100, 400, 200, 410), pin: pin).getPositionForChild(page, tall);
      expect(first.dy, 400 - 8 - 320);
      final up = DafTooltipLayout(const Rect.fromLTRB(100, 120, 200, 130), pin: pin).getPositionForChild(page, tall);
      expect(up.dy, 130 + 8);
      // And it stays there: back down a little, there is room under them still.
      final back = DafTooltipLayout(const Rect.fromLTRB(100, 180, 200, 190), pin: pin).getPositionForChild(page, tall);
      expect(back.dy, 190 + 8);
    });

    test('words panned towards a side: the tooltip is moved in from the edge', () {
      final pin = TooltipPin();
      DafTooltipLayout(const Rect.fromLTRB(150, 400, 250, 410), pin: pin).getPositionForChild(page, tall);
      final left = DafTooltipLayout(const Rect.fromLTRB(10, 400, 110, 410), pin: pin).getPositionForChild(page, tall);
      expect(left.dx, DafTooltipLayout.margin);
    });

    for (final (side, step) in [('left', -1.0), ('right', 1.0)]) {
      test('words moved off the $side a pixel at a time: the tooltip never jumps, and is gone once they are', () {
        final pin = TooltipPin();
        Offset at(double x) => DafTooltipLayout(Rect.fromLTRB(x, 400, x + 100, 410), pin: pin).getPositionForChild(page, tall);
        var x = 145.0;
        var last = at(x);
        for (var i = 0; i < 400; i++) {
          x += step;
          final now = at(x);
          expect((now.dx - last.dx).abs(), lessThanOrEqualTo(4), reason: 'at $x');
          expect(now.dy, last.dy);
          last = now;
        }
        // The words are off the page: so is the tooltip.
        expect(step < 0 ? last.dx + tall.width <= 0 : last.dx >= page.width, isTrue);
      });
    }

    test('in a scrolled list it keeps to the part of the page on screen', () {
      // The page's top 200 is scrolled up under the bar.
      final at = DafTooltipLayout(const Rect.fromLTRB(100, 400, 200, 410), visible: () => const Rect.fromLTRB(0, 200, 390, 900)).getPositionForChild(const Size(390, 1000), tall);
      expect(at.dy, 410 + 8);
    });

    test('placed once, then carried with the words once they leave the screen', () {
      final pin = TooltipPin();
      final first = DafTooltipLayout(const Rect.fromLTRB(100, 400, 200, 410), pin: pin).getPositionForChild(page, tall);
      // The words move off the top: the tooltip goes up with them.
      final moved = DafTooltipLayout(const Rect.fromLTRB(100, -150, 200, -140), pin: pin).getPositionForChild(page, tall);
      expect(moved - first, const Offset(0, -550), reason: 'exactly as far as the words moved');
      // A new placement (another phrase) is decided afresh.
      final fresh = DafTooltipLayout(const Rect.fromLTRB(100, 40, 200, 50), pin: TooltipPin()).getPositionForChild(page, tall);
      expect(fresh.dy, 50 + 8);
    });

    test('kept in the Gemara column, and no wider than it', () {
      const column = Rect.fromLTRB(100, 0, 340, 550);
      final layout = DafTooltipLayout(const Rect.fromLTRB(300, 400, 330, 410), region: column);
      expect(layout.getConstraintsForChild(BoxConstraints.loose(page)).maxWidth, 240);
      const box = Size(200, 80);
      final at = layout.getPositionForChild(page, box);
      expect(at.dx, greaterThanOrEqualTo(100));
      expect(at.dx + box.width, lessThanOrEqualTo(340));
    });
  });
}
