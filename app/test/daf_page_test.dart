import 'dart:io';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openscroll/core/bnh.dart';
import 'package:openscroll/core/catalog.dart';
import 'package:openscroll/core/daily_learning.dart';
import 'package:openscroll/core/storage.dart';
import 'package:openscroll/render/model.dart';
import 'package:openscroll/render/tzuras_hadaf.dart';
import 'package:openscroll/state/session.dart';
import 'package:openscroll/state/settings.dart';
import 'package:openscroll/ui/reader/amud_panel.dart';
import 'package:openscroll/ui/reader/daf_semantics.dart';
import 'package:openscroll/ui/reader/daf_toggles.dart';
import 'package:openscroll/ui/reader/mishnah_page.dart';
import 'package:openscroll/ui/theme.dart';
import 'package:provider/provider.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import 'package:shared_preferences/shared_preferences.dart';

// A hand-written miniature of a Vilna coordinate map (invented text and
// ids): three Gemara phrases, Rashi and Tosafos on their words, two margin
// apparatus, and a Rabbeinu Chananel no phrase links to.
const _fixture = '''
<page id="tal-bav-vil-test-002a">
  <talmud>
    <phrase id="p1" rid="e1" coordinates="[100,500,110,400];">
      <w id="w1" c="[100,500,110,450];">alef</w> <w id="w2" c="[100,450,110,400];">bet</w>
      <comment-sep rid="rashi-1" content-type="rashi"/>
      <comment-sep rid="tos-1" content-type="tosefos"/>
      <c-char rid="mh-1" content-type="MesoresHashas">a)</c-char>
    </phrase>
    <phrase id="p2" rid="e2" coordinates="[110,500,120,400];">
      <w id="w3" c="[110,500,120,400];">gimel</w>
      <comment-sep rid="rashi-2" content-type="rashi"/>
      <c-char rid="em-1" content-type="EinMishpat"/>
      <c-char rid="mh-1" content-type="MesoresHashas"/>
    </phrase>
    <phrase id="p3" rid="e3" coordinates="[120,500,130,400];"><w>dalet</w></phrase>
  </talmud>
  <commentaries>
    <comment-group content-type="rashi">
      <comment id="rashi-1" coordinates="[50,300,60,200];"><starting-words>alef.</starting-words></comment>
      <comment id="rashi-2" coordinates="[60,300,70,200];"><starting-words>gimel.</starting-words></comment>
    </comment-group>
    <comment-group content-type="tosefos">
      <comment id="tos-1" coordinates="[50,700,60,600];"><starting-words>alef bet.</starting-words></comment>
    </comment-group>
    <comment-group content-type="rach">
      <comment id="rach-1" coordinates="[200,300,210,200];"><starting-words>unlinked.</starting-words></comment>
    </comment-group>
  </commentaries>
  <annotations>
    <note-group content-type="MesoresHashas">
      <note id="mh-1" coordinates="[10,800,20,760];"><label>a)</label> Megillah 20b</note>
    </note-group>
    <note-group content-type="EinMishpat">
      <note id="em-1" coordinates="[30,800,40,760];"><label>b</label> Rambam 1:2</note>
    </note-group>
  </annotations>
</page>
''';

PhrasePair _pair(String he, String en) => PhrasePair([Run(he)], [Run(en)]);

final _pairs = {'e1': _pair('אלף בית', 'the first'), 'e2': _pair('גימל', 'the second')};

Widget _app(Widget child, {Settings? settings}) {
  final app = MaterialApp(
    theme: buildTheme(Paper.light(0), Brightness.light),
    home: Scaffold(body: child),
  );
  return settings == null ? app : ChangeNotifierProvider.value(value: settings, child: app);
}

Future<Settings> _settings([Map<String, Object> seed = const {}]) async {
  SharedPreferences.setMockInitialValues(seed);
  return Settings(await SharedPreferences.getInstance());
}

void main() {
  final layout = parseDafLayout(_fixture);

  group('what is on the page', () {
    test('a phrase keeps its printed words, without the margin markers', () {
      expect(layout.phrases.map((p) => p.text), ['alef bet', 'gimel', 'dalet']);
    });

    test('lists the linked commentaries and the cited apparatus, in the file\'s order', () {
      // Rabbeinu Chananel is printed but no phrase links to it: nothing to switch.
      expect(layout.commentKinds, ['rashi', 'tosefos']);
      expect(layout.noteKinds, ['MesoresHashas', 'EinMishpat']);
    });

    test('names commentaries as the page heads them', () {
      expect(commentaryName('rashi'), 'רש״י');
      expect(commentaryName('PneiMoshe'), 'פני משה');
      // Shekalim's commentary and Nazir's margin note share a spelling.
      expect(commentaryName('Rivvan'), 'ריבב״ן');
      expect(apparatusName('Rivvan'), 'ריב״ן');
      // An apparatus name serves a kind only the margin has named.
      expect(commentaryName('gilion'), 'גליון הש״ס');
      expect(commentaryName('Unknown'), 'Unknown');
    });

    test('a commentary switched off is not lit; the rest still are', () {
      final p1 = layout.phrases.first;
      expect(layout.commentsOn(p1, DafFilter.all), ['rashi-1', 'tos-1']);
      expect(layout.commentsOn(p1, const DafFilter(hiddenComments: {'rashi'})), ['tos-1']);
      expect(layout.commentsOn(p1, const DafFilter(lightComments: false)), isEmpty);
    });

    test('an apparatus switched off is left out of the popover', () {
      final p2 = layout.phrases[1];
      expect(layout.notesOn(p2, DafFilter.all).map((n) => n.id), ['em-1', 'mh-1']);
      expect(layout.notesOn(p2, const DafFilter(hiddenNotes: {'EinMishpat'})).map((n) => n.id), ['mh-1']);
      expect(layout.notesOn(p2, const DafFilter(showNotes: false)), isEmpty);
      // The commentaries' switches do not touch the margin's.
      expect(layout.notesOn(p2, const DafFilter(lightComments: false)).length, 2);
    });

    test('the catalogue Settings lists covers both Talmuds', () {
      expect(dafCatalogue['bav']!.comments, contains('rashi'));
      expect(dafCatalogue['yer']!.comments, contains('PneiMoshe'));
      for (final kinds in dafCatalogue.values) {
        for (final k in kinds.comments) {
          expect(commentaryName(k), isNot(k), reason: k);
        }
        for (final k in kinds.notes) {
          expect(apparatusName(k), isNot(k), reason: k);
        }
      }
    });
  });

  group('page toggles persist per Talmud', () {
    test('a choice is kept for its Talmud only, and survives a relaunch', () async {
      final settings = await _settings();
      expect(dafShelf('tal-bav-eng-berachos-002a.xml'), 'bav');
      expect(dafShelf('tal-yer-vil-peah-003a.xml'), 'yer');
      expect(dafShelf('mis-eng-01-01-01.xml'), isNull);

      settings.setDafKind('bav', 'rashi', annotation: false, on: false);
      settings.setDafKind('bav', 'gaon', annotation: true, on: false);
      settings.update((s) => s.dafMarginNotes = false);

      final bavli = settings.dafFilter('tal-bav-heb-berachos-002a.xml');
      expect(bavli.comment('rashi'), isFalse);
      expect(bavli.comment('tosefos'), isTrue);
      expect(bavli.note('MesoresHashas'), isFalse); // the master switch
      // The Yerushalmi's gaon is its own choice.
      expect(settings.dafFilter('tal-yer-vil-peah-003a.xml').hiddenNotes, isEmpty);

      final prefs = await SharedPreferences.getInstance();
      final again = Settings(prefs);
      expect(again.dafHiddenCommentaries, {'bav': {'rashi'}});
      expect(again.dafHiddenNotes, {'bav': {'gaon'}});
      expect(again.dafMarginNotes, isFalse);
      expect(again.dafLightCommentaries, isTrue);

      // Switched back on, nothing is left behind for the shelf.
      again.setDafKind('bav', 'rashi', annotation: false, on: true);
      expect(again.dafHiddenCommentaries, isEmpty);
    });

    test('a garbled saved value costs only itself', () async {
      final settings = await _settings({'openscroll.settings.v2': '{"dafHiddenCommentaries": {"bav": "rashi", "yer": ["PneiMoshe"]}, "wholeAmud": true}'});
      expect(settings.dafHiddenCommentaries, {'yer': {'PneiMoshe'}});
      expect(settings.wholeAmud, isTrue);
    });

    testWidgets('the sheet lists the daf\'s kinds by their printed names and switches them', (tester) async {
      late Settings settings;
      await tester.runAsync(() async => settings = await _settings());
      await tester.pumpWidget(_app(
        SingleChildScrollView(child: DafPageToggles(shelf: 'bav', comments: layout.commentKinds, notes: layout.noteKinds)),
        settings: settings,
      ));
      expect(find.text('רש״י'), findsOneWidget);
      expect(find.text('מסורת הש״ס'), findsOneWidget);
      expect(find.textContaining('printed page itself is not changed'), findsOneWidget);
      await tester.tap(find.text('רש״י'));
      await tester.pump();
      expect(settings.dafHiddenCommentaries['bav'], {'rashi'});
      // Off at the master switch, each commentary's own switch is disabled.
      await tester.tap(find.text('Light up commentaries on tap'));
      await tester.pump();
      expect(settings.dafLightCommentaries, isFalse);
      await tester.tap(find.text('תוספות'));
      await tester.pump();
      expect(settings.dafHiddenCommentaries['bav'], {'rashi'});
    });
  });

  group('whole amud', () {
    final entries = amudEntries(layout, _pairs);

    test('one entry per Gemara phrase, in reading order, with its English', () {
      expect(entries.map((e) => e.phraseId), ['p1', 'p2', 'p3']);
      expect(entries.first.hebrew, 'אלף בית');
      expect(entries.first.english.single.text, 'the first');
      // No English for this one: the printed words stand in.
      expect(entries[2].hebrew, 'dalet');
      expect(entries[2].english, isEmpty);
    });

    test('the entry being read is the first more than a sliver of which is in view', () {
      ItemPosition at(int i, double lead, double trail) => ItemPosition(index: i, itemLeadingEdge: lead, itemTrailingEdge: trail);
      expect(AmudFollow.leadingIndex([at(3, 0.1, 0.4), at(2, -0.3, 0.1)]), 3);
      expect(AmudFollow.leadingIndex([at(2, -0.3, 0.5), at(3, 0.5, 0.9)]), 2);
      expect(AmudFollow.leadingIndex([at(5, 1.1, 1.4)]), isNull);
    });

    test('scrolling the panel lights the phrase and asks the page to show it', () {
      final follow = AmudFollow();
      follow.panelScrolled('f', entries, [ItemPosition(index: 1, itemLeadingEdge: 0, itemTrailingEdge: 0.3)]);
      expect((follow.file, follow.phrase, follow.revealSerial), ('f', 'p2', 1));
      // The same entry again is not a new request.
      follow.panelScrolled('f', entries, [ItemPosition(index: 1, itemLeadingEdge: -0.05, itemTrailingEdge: 0.25)]);
      expect(follow.revealSerial, 1);
    });

    test('a page tap scrolls the panel, and its passage does not move the page', () {
      final follow = AmudFollow();
      follow.pageTapped('f', 'p3');
      expect((follow.phrase, follow.scrollTarget, follow.scrollSerial, follow.guided), ('p3', 'p3', 1, true));
      // Passing p1 on the way to p3 is not the reader scrolling.
      follow.panelScrolled('f', entries, [ItemPosition(index: 0, itemLeadingEdge: 0, itemTrailingEdge: 0.3)]);
      expect((follow.phrase, follow.revealSerial), ('p3', 0));
      follow.guidedDone();
      follow.panelScrolled('f', entries, [ItemPosition(index: 0, itemLeadingEdge: 0, itemTrailingEdge: 0.3)]);
      expect(follow.phrase, 'p1');
    });

    test('moving to another amud clears what was lit', () {
      final follow = AmudFollow()..pageTapped('a', 'p1');
      follow.show('b');
      expect((follow.file, follow.phrase, follow.guided), ('b', null, false));
    });

    testWidgets('the panel scrolls to a tapped phrase, and lights the one scrolled to', (tester) async {
      // Enough entries that the last is well out of view.
      final many = [for (var i = 0; i < 60; i++) AmudEntry('q$i', 'עברית $i', [Run('English $i')])];
      final follow = AmudFollow();
      await tester.pumpWidget(_app(SizedBox(height: 400, child: AmudPanel(file: 'f', label: 'Test 2a', entries: many, follow: follow, onClose: () {}))));
      expect(find.text('Elucidation · Test 2a'), findsOneWidget);
      expect(find.text('English 50'), findsNothing);

      follow.pageTapped('f', 'q50');
      await tester.pumpAndSettle();
      expect(find.text('English 50'), findsOneWidget);
      expect(follow.guided, isFalse);
      expect(follow.revealSerial, 0);

      // Now the reader scrolls the panel: what comes to the top is lit.
      await tester.drag(find.text('English 50'), const Offset(0, 250));
      await tester.pumpAndSettle();
      expect(follow.phrase, isNot('q50'));
      expect(follow.revealSerial, greaterThan(0));

      // Tapping an entry lights it and asks the page to show it.
      final before = follow.revealSerial;
      await tester.tap(find.text('English 48'));
      expect((follow.phrase, follow.revealSerial), ('q48', before + 1));
    });

    testWidgets('a tap on the next amud\'s page opens the panel there at the tapped phrase', (tester) async {
      final a = [for (var i = 0; i < 60; i++) AmudEntry('a$i', 'א $i', [Run('A $i')])];
      final b = [for (var i = 0; i < 60; i++) AmudEntry('b$i', 'ב $i', [Run('B $i')])];
      final follow = AmudFollow();
      Widget panel(String file) => _app(SizedBox(
        height: 400,
        child: AmudPanel(file: file, label: file, entries: file == 'a' ? a : b, follow: follow, onClose: () {}),
      ));
      await tester.pumpWidget(panel('a'));
      // Two amudim on screen: the lower one's phrase is tapped while the
      // panel still shows the upper.
      follow.pageTapped('b', 'b50');
      await tester.pump();
      await tester.pumpWidget(panel('b'));
      await tester.pumpAndSettle();
      expect(find.text('B 50'), findsOneWidget);
      expect(follow.guided, isFalse);
      // And the panel still follows the reader's own scrolling there.
      await tester.drag(find.text('B 50'), const Offset(0, 250));
      await tester.pumpAndSettle();
      expect(follow.phrase, isNot('b50'));
      expect(follow.file, 'b');
    });

    testWidgets('a panel closed mid-scroll leaves the page listening', (tester) async {
      final many = [for (var i = 0; i < 60; i++) AmudEntry('q$i', '', [Run('E $i')])];
      final follow = AmudFollow();
      await tester.pumpWidget(_app(SizedBox(height: 400, child: AmudPanel(file: 'f', label: '', entries: many, follow: follow, onClose: () {}))));
      follow.pageTapped('f', 'q50');
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpWidget(_app(const SizedBox()));
      await tester.pumpAndSettle();
      expect(follow.guided, isFalse);
    });

    testWidgets('a panel with no English says so', (tester) async {
      await tester.pumpWidget(_app(SizedBox(height: 300, child: AmudPanel(file: 'f', label: 'x', entries: amudEntries(layout, const {}), follow: AmudFollow(), onClose: () {}))));
      expect(find.textContaining('not in your library'), findsOneWidget);
    });
  });

  group('screen readers', () {
    Widget page(DafFilter filter, {List<(BnhRecord, List<PageWord>)> marks = const [], void Function(PagePhrase)? onPhrase}) => _app(
      Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 842,
          height: 1191,
          child: DafSemantics(
            layout: layout,
            pairs: _pairs,
            filter: filter,
            sx: 1,
            sy: 1,
            selected: const {'p2'},
            marks: marks,
            onPhrase: onPhrase ?? (_) {},
            onComment: (_, _) {},
          ),
        ),
      ),
    );

    testWidgets('the Gemara is read first, phrase by phrase, then each commentary, then the margin', (tester) async {
      tester.view.physicalSize = const Size(900, 1300);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final handle = tester.ensureSemantics();
      final highlight = BnhRecord({'record_type': 'H', 'entity_format': 'words'});
      await tester.pumpWidget(page(DafFilter.all, marks: [(highlight, [layout.words['w3']!])]));

      expect(
        tester.semantics.simulatedAccessibilityTraversal(),
        containsAllInOrder([
          isSemantics(label: 'Gemara'),
          isSemantics(label: 'alef bet\nthe first', isButton: true),
          isSemantics(label: 'gimel\nthe second', isButton: true, isSelected: true),
          // No English loaded for it: its Hebrew alone.
          isSemantics(label: 'dalet', isButton: true),
          isSemantics(label: 'Commentaries'),
          isSemantics(label: 'רש״י'),
          isSemantics(label: 'alef.'),
          isSemantics(label: 'gimel.'),
          isSemantics(label: 'תוספות'),
          isSemantics(label: 'alef bet.'),
          // Printed and read, though nothing links to it.
          isSemantics(label: 'רבינו חננאל'),
          isSemantics(label: 'Margin notes'),
          isSemantics(label: 'מסורת הש״ס'),
          isSemantics(label: 'a) Megillah 20b'),
          isSemantics(label: 'עין משפט נר מצוה'),
          isSemantics(label: 'Your marks'),
          isSemantics(label: 'Highlight: gimel'),
        ]),
      );
      handle.dispose();
    });

    testWidgets('a phrase node opens its popover', (tester) async {
      final handle = tester.ensureSemantics();
      PagePhrase? opened;
      await tester.pumpWidget(page(DafFilter.all, onPhrase: (p) => opened = p));
      tester.semantics.tap(find.semantics.byLabel('gimel\nthe second'));
      expect(opened?.id, 'p2');
      handle.dispose();
    });

    testWidgets('what is switched off is not read either', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(page(const DafFilter(hiddenComments: {'rashi'}, showNotes: false)));
      expect(find.semantics.byLabel('רש״י'), findsNothing);
      expect(find.semantics.byLabel('alef.'), findsNothing);
      expect(find.semantics.byLabel('תוספות'), findsOne);
      expect(find.semantics.byLabel('Margin notes'), findsNothing);
      handle.dispose();
    });

    testWidgets('a new daf is announced; the same one is not', (tester) async {
      final said = <Object?>[];
      tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(SystemChannels.accessibility, (message) async {
        said.add((message as Map)['data']['message']);
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(SystemChannels.accessibility, null));
      Widget at(String file, String label) => _app(PageAnnouncer(page: file, label: label, child: const SizedBox()));
      await tester.pumpWidget(at('a.xml', 'Berachos 2a'));
      await tester.pumpWidget(at('a.xml', 'Berachos 2a'));
      expect(said, isEmpty);
      await tester.pumpWidget(at('b.xml', 'Berachos 2b'));
      expect(said, ['Berachos 2b']);
    });
  });

  group('the Mishnah page for screen readers', () {
    late Directory dir;
    setUpAll(() async {
      dir = await Directory.systemTemp.createTemp('daf_page_test');
      Hive.init(dir.path);
    });
    tearDownAll(() => dir.delete(recursive: true));

    testWidgets('its phrases in order with their English, then its commentary as a named region', (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late _Files session;
      late Settings settings;
      await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        settings = Settings(prefs);
        session = _Files(
          {'mis-org-09-02-03.xml': _mishnah, 'mis-eng-09-02-03.xml': _mishnahEnglish},
          prefs: prefs,
          settings: settings,
          store: await ContentStore.open(null),
          catalog: Catalog(const []),
          learning: await LearningTable.load(),
        );
      });
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(MultiProvider(
        providers: [ChangeNotifierProvider.value(value: settings), ChangeNotifierProvider<Session>.value(value: session)],
        child: _app(SingleChildScrollView(child: MishnahPageView(file: 'mis-eng-09-02-03.xml', onPhrase: (_, _) {}))),
      ));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();

      expect(
        tester.semantics.simulatedAccessibilityTraversal(),
        containsAllInOrder([
          isSemantics(label: 'אלף בית גימל,\nWhen the first', isButton: true),
          isSemantics(label: 'דלת הא,', isButton: true),
          isSemantics(label: 'ברטנורא'),
        ]),
      );
      handle.dispose();
    });
  });
}

// The traditional Mishnah's shape (as mishnah_page_test's), with an English
// for its first phrase.
const _mishnah = '''<?xml version="1.0" encoding="UTF-8"?>
<page id="mis-org-09-02-03" orig-tractate="מסכת" orig-chapter-nbr="ב" orig-statement-nbr="ג" orig-chapter-name="שם">
<originaltext><orig-section><orig-statement>
<orig-statement-para><statement-label>[ג]</statement-label> <orig-phrase id="o-ph-1" rid="e-ph-1"><comment-sep rid="o-rav-1" content-type="rav"></comment-sep><starting-words>אלף</starting-words> בית גימל,</orig-phrase> <orig-phrase id="o-ph-2" rid="e-ph-2">דלת הא,</orig-phrase></orig-statement-para>
</orig-statement></orig-section></originaltext>
<commentaries><comment-group content-type="rav">
<comment id="o-rav-1"><starting-words>אלף בית.</starting-words> פירוש ראשון.</comment>
</comment-group></commentaries></page>''';

const _mishnahEnglish = '''<?xml version="1.0" encoding="UTF-8"?>
<page type="3part"><talmud><section><statement><statement-para>
<phrase id="e-ph-1"><original>אלף בית גימל,</original><translation>When the first</translation></phrase>
</statement-para></statement></section></talmud></page>''';

/// A session whose files are the test's, nothing fetched.
class _Files extends Session {
  _Files(this.files, {required super.prefs, required super.settings, required super.store, required super.catalog, required super.learning});
  final Map<String, String> files;

  @override
  Future<Uint8List> file(String name) async {
    final text = files[name];
    if (text == null) throw StateError('no $name');
    return Uint8List.fromList(utf8.encode(text));
  }
}
