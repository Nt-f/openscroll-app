import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openscroll/render/model.dart';
import 'package:openscroll/render/outline.dart';
import 'package:openscroll/render/xml_renderer.dart';
import 'package:openscroll/state/settings.dart';
import 'package:openscroll/ui/reader/block_view.dart';
import 'package:openscroll/ui/reader/statements.dart';
import 'package:openscroll/ui/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

// The publisher's shapes, invented words.
const _amud = '''<page type="translation"><talmud><section>
<statement id="t-st-1" continued="yes"><statement-para>
<phrase id="t-ph-1"><original>סיפא</original><translation><bold>THE END</bold> of the matter carried over</translation></phrase>
</statement-para></statement>
<statement id="t-st-2" type="question"><introduction><p>The Gemara asks:</p></introduction><statement-para>
<phrase id="t-ph-2"><original>מאי</original><translation><bold>WHAT</bold> is the reason<xref rid="t-fn-1">1</xref></translation></phrase>
</statement-para></statement>
<statement id="t-st-3" type="answer"><statement-para>
<phrase id="t-ph-3"><original>דכתיב</original><translation><bold>FOR IT IS WRITTEN</bold> in the verse</translation></phrase>
</statement-para><statement-para>
<phrase id="t-ph-4"><original>ועוד</original><translation><bold>AND MORE</bold> besides</translation></phrase>
</statement-para></statement>
<statement id="t-st-4" type="statement" new-sugya="yes"><statement-para>
<phrase id="t-ph-5"><original>תנו רבנן</original><translation><bold>THE RABBIS TAUGHT</bold> one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen</translation></phrase>
</statement-para></statement>
<statement id="t-st-5" type="answer"><statement-para>
<phrase id="t-ph-6"><original>אלא</original><translation><bold>RATHER</bold> otherwise</translation></phrase>
</statement-para></statement>
</section></talmud>
<fn-group type="regular"><footnote id="t-fn-1"><label>1.</label><p>A note.</p></footnote></fn-group></page>''';

SectionDoc _render(String mode) => renderSection('t-002a.xml', _amud, RenderOptions(mode: mode));

void main() {
  group('the model carries statement types', () {
    for (final mode in ['translation', 'hebrew', 'interlinear']) {
      test('in $mode', () {
        final doc = _render(mode);
        final typed = doc.blocks.where((b) => b.statementType != null).toList();
        // The continued statement is untyped, so it is left unmarked.
        expect(doc.blocks.firstWhere((b) => b.plainText.contains(mode == 'hebrew' ? 'סיפא' : 'END')).statementType, isNull);
        expect([for (final b in typed.where((b) => b.statementHead)) b.statementType],
            [StatementType.question, StatementType.answer, StatementType.statement, StatementType.answer]);
        // A statement's later blocks carry its type but not its head.
        final answer = typed.where((b) => b.unitId == 't-st-3').toList();
        expect(answer.length, greaterThanOrEqualTo(1));
        expect(answer.where((b) => b.statementHead).length, 1);
        expect(answer.every((b) => b.statementType == StatementType.answer), isTrue);
      });
    }

    test('side by side: each pair carries its statement', () {
      final doc = _render('both');
      final pairs = doc.blocks.where((b) => b.kind == BlockKind.parallel).toList();
      expect(pairs.firstWhere((b) => b.unitId == 't-st-2').statementType, StatementType.question);
      expect(pairs.firstWhere((b) => b.unitId == 't-st-2').statementHead, isTrue);
      expect(pairs.firstWhere((b) => b.unitId == 't-st-1').statementType, isNull);
    });

    test('statements are captured with their English, even in the Hebrew view', () {
      final doc = _render('hebrew');
      expect(doc.statements.map((s) => s.id), ['t-st-1', 't-st-2', 't-st-3', 't-st-4', 't-st-5']);
      expect(doc.statements[0].type, isNull);
      expect(doc.statements[0].continued, isTrue);
      // The editor's introduction and the footnote marker are not quoted.
      expect(doc.statements[1].preview, 'WHAT is the reason');
      expect(doc.statements[3].newSugya, isTrue);
      expect(doc.statements[3].preview, endsWith('…'));
      expect(doc.statements[3].preview.split(' ').length, 14);
      // Every statement can be landed on.
      for (final st in doc.statements) {
        expect(doc.idIndex.containsKey(st.id), isTrue, reason: st.id);
      }
      expect(doc.statementTypeOfPhrase['t-ph-3'], StatementType.answer);
      expect(doc.statementTypeOfPhrase.containsKey('t-ph-1'), isFalse);
    });

    test('a book without typed statements has none to outline', () {
      const siddur = '''<page type="siddur"><translation><section><statement id="s-st-1"><statement-para>
<phrase id="p1"><translation>Praise</translation></phrase></statement-para></statement></section></translation></page>''';
      final doc = renderSection('s.xml', siddur, const RenderOptions(mode: 'translation'));
      expect(doc.statements, isEmpty);
      expect(doc.blocks.every((b) => b.statementType == null), isTrue);
    });
  });

  test('the outline pairs only an answer that directly follows a question, and breaks at a new sugya', () {
    final outline = buildOutline(_render('translation').statements);
    expect([for (final e in outline) e.depth], [0, 0, 1, 0, 0]);
    expect([for (final e in outline) e.sugyaStart], [false, false, false, true, false]);
  });

  group('colours keep the text readable', () {
    // Every stop of the warmth slider, and night.
    final papers = {for (var i = 0; i <= 20; i++) 'warmth ${i * 5}%': Paper.light(i / 20), 'night': Paper.night};
    final colours = [...Settings.defaultStatementColors.values, Settings.defaultStatementSameColor, 0xFF000000, 0xFFFFFFFF, 0xFFFF0000, 0xFF1D1A16];
    for (final MapEntry(key: name, value: paper) in papers.entries) {
      test('on $name paper', () {
        for (final c in colours) {
          final ink = StatementInk.of(Color(c), paper);
          final hex = c.toRadixString(16);
          expect(Paper.contrast(paper.fg, ink.band), greaterThanOrEqualTo(Paper.minContrast), reason: 'body on $hex');
          if (Paper.contrast(paper.muted, paper.bg) >= Paper.minContrast) {
            expect(Paper.contrast(paper.muted, ink.band), greaterThanOrEqualTo(Paper.minContrast), reason: 'muted on $hex');
          }
          expect(Paper.contrast(ink.chipInk, ink.chip), greaterThanOrEqualTo(Paper.minContrast), reason: 'label on $hex');
          // Citations and markers, in the ink the band draws them in.
          expect(Paper.contrast(ink.accent, ink.band), greaterThanOrEqualTo(Paper.minContrast), reason: 'accent on $hex');
          expect(Paper.contrast(ink.muted, ink.band), greaterThanOrEqualTo(Paper.minContrast), reason: 'muted ink on $hex');
          final tint = overlayTint(Color(c), paper);
          expect(Paper.contrast(Color.alphaBlend(tint, paper.fg), Color.alphaBlend(tint, paper.bg)), greaterThanOrEqualTo(Paper.minContrast), reason: 'Vilna ink under $hex');
        }
        // The defaults do show.
        expect(StatementInk.of(Color(Settings.defaultStatementColors['question']!), paper).band, isNot(paper.bg));
      });
    }
  });

  group('settings', () {
    test('statement colours and the iyunim choice persist', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settings = Settings(prefs);
      expect(settings.statementBreakdown, isFalse);
      expect(settings.subnotes, SubnoteMode.inline);
      expect(settings.statementColor(StatementType.question), Settings.defaultStatementColors['question']);
      settings.update((s) {
        s.statementBreakdown = true;
        s.statementColors = {...s.statementColors, 'proof': 0xFF123456};
        s.statementSameColor = 0xFF654321;
        s.subnotes = SubnoteMode.bottom;
      });
      final again = Settings(prefs);
      expect(again.statementBreakdown, isTrue);
      expect(again.statementColor(StatementType.proof), 0xFF123456);
      expect(again.statementColor(StatementType.answer), Settings.defaultStatementColors['answer']);
      expect(again.subnotes, SubnoteMode.bottom);
      again.update((s) => s.statementSingleColor = true);
      expect(Settings(prefs).statementColor(StatementType.proof), 0xFF654321);
    });

    test('a bad stored colour costs only that colour, and comes back opaque', () async {
      SharedPreferences.setMockInitialValues({
        'openscroll.settings.v2': '{"statementColors":{"question":"red","answer":305419896},"subnotes":"sideways"}',
      });
      final settings = Settings(await SharedPreferences.getInstance());
      expect(settings.statementColor(StatementType.question), Settings.defaultStatementColors['question']);
      expect(settings.statementColor(StatementType.answer), 0xFF345678);
      expect(settings.subnotes, SubnoteMode.inline);
    });
  });

  group('the band', () {
    Future<Settings> settingsWith({required bool on}) async {
      SharedPreferences.setMockInitialValues({});
      return Settings(await SharedPreferences.getInstance())..statementBreakdown = on;
    }

    Future<void> pumpBlock(WidgetTester tester, Settings settings, Block block, SectionDoc doc, {bool bare = false}) => tester.pumpWidget(MaterialApp(
          theme: buildTheme(Paper.light(0), Brightness.light),
          home: Scaffold(
            body: BlockView(
              block: block,
              doc: doc,
              style: ReadingStyle(settings, Paper.light(0), hebrewView: false),
              actions: BlockActions(onPhrase: (_, _) {}, onReference: (_) {}, onNote: (_) {}),
              bare: bare,
            ),
          ),
        ));

    testWidgets('marks a statement with its type when breakdown is on', (tester) async {
      final doc = _render('translation');
      final head = doc.blocks.firstWhere((b) => b.statementHead && b.statementType == StatementType.question);
      final settings = await settingsWith(on: true);
      await pumpBlock(tester, settings, head, doc);
      expect(find.byType(StatementBand), findsOneWidget);
      expect(find.text('Question'), findsOneWidget);
      final band = tester.widget<Container>(find.descendant(of: find.byType(StatementBand), matching: find.byType(Container)).first);
      expect((band.decoration! as BoxDecoration).color, StatementInk.of(Color(settings.statementColor(StatementType.question)), Paper.light(0)).band);

      // The statement's later blocks: the band, without the name again.
      final later = doc.blocks.firstWhere((b) => !b.statementHead && b.statementType == StatementType.question);
      await pumpBlock(tester, settings, later, doc);
      expect(find.byType(StatementBand), findsOneWidget);
      expect(find.text('Question'), findsNothing);
    });

    testWidgets('leaves the text alone when breakdown is off, or inside a pair', (tester) async {
      final doc = _render('translation');
      final head = doc.blocks.firstWhere((b) => b.statementHead);
      await pumpBlock(tester, await settingsWith(on: false), head, doc);
      expect(find.byType(StatementBand), findsNothing);
      await pumpBlock(tester, await settingsWith(on: true), head, doc, bare: true);
      expect(find.byType(StatementBand), findsNothing);
    });

    testWidgets('side by side: one band around the pair', (tester) async {
      final doc = _render('both');
      final pair = doc.blocks.firstWhere((b) => b.kind == BlockKind.parallel && b.unitId == 't-st-2');
      await pumpBlock(tester, await settingsWith(on: true), pair, doc);
      expect(find.byType(StatementBand), findsOneWidget);
      expect(find.text('Question'), findsOneWidget);
    });
  });

  testWidgets('the outline lists statements and opens the one tapped', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = Settings(await SharedPreferences.getInstance());
    String? opened;
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Paper.light(0), Brightness.light),
      home: Scaffold(
        body: OutlineList(entries: buildOutline(_render('translation').statements), settings: settings, current: 't-st-3', onOpen: (id) => opened = id),
      ),
    ));
    expect(find.text('Sugya outline'), findsOneWidget);
    expect(find.text('Continued'), findsOneWidget);
    expect(find.text('Question'), findsOneWidget);
    expect(find.text('Answer'), findsNWidgets(2));
    expect(find.text('New sugya'.toUpperCase()), findsOneWidget);
    // The paired answer is set in, under its question.
    expect(find.byIcon(Icons.subdirectory_arrow_right), findsOneWidget);
    await tester.tap(find.text('FOR IT IS WRITTEN in the verse AND MORE besides'));
    expect(opened, 't-st-3');
  });
}
