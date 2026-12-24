// The reader on traditional pages, whole: made-up amudim with real (blank)
// PDFs, in the reader's own list.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openscroll/app.dart' show localizationsDelegates, supportedLocales;
import 'package:openscroll/core/catalog.dart';
import 'package:openscroll/core/daily_learning.dart';
import 'package:openscroll/core/pdf_pages.dart';
import 'package:openscroll/core/readalong/tracker.dart' show ReadStatus;
import 'package:openscroll/core/readalong/words.dart';
import 'package:openscroll/core/storage.dart';
import 'package:openscroll/state/learn.dart';
import 'package:openscroll/state/learning_log.dart';
import 'package:openscroll/state/library.dart';
import 'package:openscroll/state/ownership.dart';
import 'package:openscroll/state/read_along.dart';
import 'package:openscroll/state/reader.dart';
import 'package:openscroll/state/session.dart';
import 'package:openscroll/state/settings.dart';
import 'package:openscroll/state/sync.dart';
import 'package:openscroll/state/together.dart';
import 'package:openscroll/eink/kindle_update.dart';
import 'package:openscroll/ui/reader/page_views.dart';
import 'package:openscroll/ui/reader/read_along_bar.dart';
import 'package:openscroll/ui/reader/read_along_marks.dart';
import 'package:openscroll/ui/reader/reader_page.dart';
import 'package:openscroll/ui/reader/selection_tooltip.dart';
import 'package:openscroll/ui/theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _amudim = ['002a', '002b', '003a', '003b', '004a', '004b'];
String _eng(String a) => 'tal-bav-eng-test-$a.xml';

/// Twelve phrases down the page, two printed words each: the second an
/// abbreviation the elucidation writes out.
String _map(String a) {
  final phrases = StringBuffer();
  for (var i = 0; i < 12; i++) {
    final top = 150 + i * 80, bottom = top + 20;
    phrases.write('<phrase id="tal-bav-vil-test-$a-ph-$i" rid="tal-bav-eng-test-$a-ph-$i" coordinates="[$top,520,$bottom,320];">'
        '<w id="$a-w${i * 2}" c="[$top,520,$bottom,430];">תפלה</w> <w id="$a-w${i * 2 + 1}" c="[$top,420,$bottom,320];">ק"ש</w></phrase>');
  }
  return '<page><talmud>$phrases</talmud></page>';
}

String _text(String a) => '<page type="translation"><section>${[
      for (var i = 0; i < 12; i++)
        '<statement id="s-$a-$i"><statement-para id="p-$a-$i"><phrase id="tal-bav-eng-test-$a-ph-$i"><original>תְּפִלָּה קְרִיאַת שְׁמַע</original><translation>phrase $i of $a</translation></phrase></statement-para></statement>',
    ].join()}</section></page>';

Uint8List _pdf() => (PdfPages()..add(GreyPage(width: 84, height: 119, pixels: Uint8List(84 * 119)..fillRange(0, 84 * 119, 255), pointsWide: 841.68, pointsHigh: 1190.88))).build();

class _Files extends Session {
  _Files({required super.prefs, required super.settings, required super.store, required super.catalog, required super.learning});
  final asked = <String>[];

  @override
  Future<String> contents(String sku) async => jsonEncode([for (final a in _amudim) {'filename': _eng(a), 'toc_name1': a}]);

  @override
  Future<Uint8List> file(String name) async {
    asked.add(name);
    final a = RegExp(r'-(\d+[ab])\.').firstMatch(name)![1]!;
    if (name.endsWith('.pdf')) return _pdf();
    return Uint8List.fromList(utf8.encode(name.contains('-vil-') ? _map(a) : _text(a)));
  }
}

/// Hears nothing: what it was given to listen for, and where it is, are the
/// test's.
class _Engine extends ReadAlong {
  List<String> texts = [];
  List<List<Slot>> slots = [];

  @override
  Future<void> start(List<List<Slot>> words, {int from = 0, List<String>? texts}) async {
    slots = [...words];
    this.texts = [...?texts];
    word = from;
    status = ReadStatus.on;
    phase = ReadAlongPhase.listening;
    notifyListeners();
  }

  @override
  void append(List<List<Slot>> more, {List<String>? texts}) {
    slots.addAll(more);
    this.texts.addAll(texts ?? const []);
  }

  @override
  void resync(int index) {
    word = index;
    notifyListeners();
  }

  void hear(int to) => resync(to);

  @override
  Future<void> stop() async => phase = ReadAlongPhase.idle;
}

void main() {
  late Directory dir;
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    dir = await Directory.systemTemp.createTemp('daf_reader_test');
    Hive.init(dir.path);
    // Where pdfium keeps its cache.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
  });
  tearDownAll(() => dir.delete(recursive: true));

  late Settings settings;
  late _Files session;

  DafSteps stepsOf(WidgetTester tester) => tester.widgetList<DafPageView>(find.byType(DafPageView, skipOffstage: false)).first.steps!;

  /// Lets real work (isolates, pdfium) and frames both go on.
  Future<void> settle(WidgetTester tester, [int rounds = 12]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  /// Lets both go on until [done], however busy the machine is.
  Future<void> until(WidgetTester tester, bool Function() done, String what) async {
    for (var i = 0; i < 160; i++) {
      if (done()) return;
      await settle(tester, 1);
    }
    fail('never: $what');
  }

  Future<ReaderController> open(WidgetTester tester, {ViewMode mode = ViewMode.tzurasHadaf, String at = '003a', Size size = const Size(420, 900)}) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late List<ChangeNotifier> state;
    late SharedPreferences prefs;
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      settings = Settings(prefs)..dafZoomHintSeen = true;
      final catalog = Catalog([
        CatalogBook(id: 'test', slug: 'test', category: 'talmud-bavli', cat1: '', lang: 'english', title: 'Test', description: '', volumes: [CatalogVolume(sku: 'T1', label: '', seq: null, range: '', span: null, subtitle: '')]),
      ]);
      settings.setViewMode(categoryById('talmud-bavli'), mode);
      session = _Files(prefs: prefs, settings: settings, store: await ContentStore.open(null), catalog: catalog, learning: await LearningTable.load());
      state = [LibraryState(prefs), SyncStore(prefs, deviceId: () => 'x'), LearnStore(settings: settings, bands: const {}), LearningLog(prefs)];
    });
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider<Session>.value(value: session),
        ChangeNotifierProvider.value(value: state[0] as LibraryState),
        ChangeNotifierProvider.value(value: state[1] as SyncStore),
        ChangeNotifierProvider.value(value: state[2] as LearnStore),
        ChangeNotifierProvider.value(value: state[3] as LearningLog),
        ChangeNotifierProvider<Ownership?>.value(value: Ownership(prefs)),
        ChangeNotifierProvider<TogetherSession?>.value(value: null),
        ChangeNotifierProvider<KindleUpdate?>.value(value: null),
      ],
      child: MaterialApp(
        theme: buildTheme(Paper.light(0), Brightness.light),
        supportedLocales: supportedLocales,
        localizationsDelegates: localizationsDelegates,
        home: ReaderPage(sku: 'T1', file: _eng(at), cat: 'talmud-bavli'),
      ),
    ));
    await settle(tester, 4);
    final reader = Provider.of<ReaderController>(tester.element(find.byType(Overlay).last), listen: false);
    await until(tester, () => !reader.landing, 'the reader opened');
    if (mode == ViewMode.tzurasHadaf) {
      await until(tester, () => stepsOf(tester).pages.keys.toSet().containsAll([_eng(at), _amudim[_amudim.indexOf(at) + 1]].map((a) => a.startsWith('tal') ? a : _eng(a))), 'the pages opened');
    }
    await settle(tester, 4);
    return reader;
  }

  testWidgets('zoomed a little and moved on to the next daf: never a frame without a page, and none opened twice', (tester) async {
    final reader = await open(tester);
    final steps = stepsOf(tester);
    expect(steps.pages.keys, containsAll([_eng('003a'), _eng('003b')]));
    steps.zoom(_eng('003a'), 0.3);
    await tester.pump();
    await settle(tester, 8);
    expect(steps.viewing, _eng('003a'));
    final before = [...session.asked];
    for (var i = 0; i < 6 && steps.viewing == _eng('003a'); i++) {
      await tester.dragFrom(const Offset(200, 780), const Offset(0, -400));
      for (var f = 0; f < 40; f++) {
        if (f.isEven) await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        await tester.pump(const Duration(milliseconds: 40));
        expect(steps.viewer?.viewing, isTrue, reason: 'the zoomed page went away');
        expect(find.byType(DafPageView, skipOffstage: false), findsWidgets);
      }
    }
    expect(steps.viewing, _eng('003b'));
    expect(steps.viewer!.scale, closeTo(1.3, 1e-6));
    expect(reader.currentFile, _eng('003b'));
    await settle(tester);
    expect(steps.viewing, _eng('003b'), reason: 'and it stays open as the dafim around it load');
    final again = session.asked.skip(before.length).where(before.contains);
    expect(again.where((f) => f.contains('003')), isEmpty, reason: 'neither page was loaded over again');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  }, semanticsEnabled: false);

  testWidgets('for a screen reader the zoomed page has buttons to the dafim beside it, and the list says what is on it', (tester) async {
    final reader = await open(tester);
    final steps = stepsOf(tester);
    steps.zoom(_eng('003a'), 0.5);
    await tester.pump();
    await settle(tester, 8);
    for (final (to, button) in [('003b', 'Next amud'), ('004a', 'Next amud'), ('003b', 'Previous amud')]) {
      await tester.tap(find.byTooltip(button));
      await settle(tester, 12);
      expect((steps.viewing, reader.currentFile), (_eng(to), _eng(to)));
      expect(steps.viewer!.scale, closeTo(1.5, 1e-6));
      expect(tester.takeException(), isNull);
    }
    steps.viewer!.fit();
    await settle(tester, 8);
    expect(steps.viewing, isNull);
    expect(find.semantics.byLabel(RegExp('phrase 3 of 003b')), findsOne);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('reader mode goes on at the same phrase through every change of view', (tester) async {
    final reader = await open(tester);
    final steps = stepsOf(tester);
    await tester.longPressAt(const Offset(60, 500));
    await settle(tester, 4);
    expect(reader.readerMode, isTrue);
    expect(steps.phrase, isNotNull);
    await tester.pump(const Duration(milliseconds: 500));
    for (var i = 0; i < 3; i++) {
      await tester.tapAt(const Offset(60, 500));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 450)));
      await tester.pump(const Duration(milliseconds: 800));
    }
    final page = steps.file!, phrase = steps.pages[page]!.rid!(steps.phrase!);
    expect(phrase, isNot(endsWith('-ph-0')));

    // Into the text: the same phrase, selected and stepping on from there.
    reader.setMode(ViewMode.interlinear);
    await settle(tester);
    expect((reader.readerMode, reader.selectedPhrase, steps.phrase), (true, phrase, null));
    await tester.tapAt(const Offset(60, 500));
    await settle(tester, 4);
    final next = reader.selectedPhrase!;
    expect(next, isNot(phrase));

    // Between two views of the text, twice before either has rendered.
    reader
      ..setMode(ViewMode.hebrew)
      ..setMode(ViewMode.translation);
    await settle(tester);
    expect((reader.readerMode, reader.selectedPhrase, reader.mode), (true, next, ViewMode.translation));
    expect(reader.docAt(reader.currentSection)!.blocks.map((b) => b.plainText).join(), contains('phrase 1'), reason: 'the view asked for last is the one shown');

    // And back to the page.
    reader.setMode(ViewMode.tzurasHadaf);
    await settle(tester, 16);
    final back = stepsOf(tester);
    expect(back.pages[back.file]!.rid!(back.phrase!), next);
    expect(reader.selectedPhrase, isNull);
    final was = back.phrase;
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 450)));
    await tester.tapAt(const Offset(60, 500));
    await settle(tester, 4);
    expect(back.phrase, isNot(was), reason: 'a tap still steps');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('switched back and forth at once, nothing is left loading', (tester) async {
    final reader = await open(tester);
    reader
      ..setMode(ViewMode.interlinear)
      ..setMode(ViewMode.tzurasHadaf)
      ..setMode(ViewMode.hebrew);
    await settle(tester, 20);
    expect(reader.landing, isFalse);
    expect(reader.items.where((i) => i.kind == ItemKind.loading), isEmpty);
    expect(reader.items.where((i) => i.kind == ItemKind.daf), isEmpty);
    expect(reader.items.where((i) => i.kind == ItemKind.block), isNotEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('read-along on the page: listens for the words as they are vowelled, and lights them where they are printed', (tester) async {
    final reader = await open(tester);
    final steps = stepsOf(tester);
    final engine = _Engine();
    final along = ReadAlongSession(reader, daf: steps, viewport: () => const Rect.fromLTWH(0, 60, 420, 840), engine: engine);
    await tester.runAsync(along.start);
    await tester.pump();
    // The amud before is taken too, for a reader who goes back into it.
    final from = engine.word;
    expect(from, anyOf(0, 36));
    expect(engine.texts.skip(from).take(3), ['תְּפִלָּה', 'קְרִיאַת', 'שְׁמַע']);
    expect(engine.slots[from], readWords('תְּפִלָּה').single.slots);
    final first = readAlongDafMark.value!;
    expect(first.file, reader.currentFile);
    // Both words an abbreviation stands for light it.
    engine.hear(engine.word + 1);
    final short = readAlongDafMark.value!.word.words;
    engine.hear(engine.word + 1);
    expect(readAlongDafMark.value!.word.words, short);
    expect(short, isNot(first.word.words));
    // On into the next amud.
    expect(engine.texts.length, greaterThan(from + 36));
    engine.hear(from + 36);
    await settle(tester);
    expect(readAlongDafMark.value!.file, _eng('003b'));
    // A tap moves it to the word tapped.
    final page = steps.pages[_eng('003b')]!;
    final rect = page.wordRect!(page.spoken[4])!;
    await tester.tapAt(rect.center);
    await tester.pump();
    expect(engine.word, from + 36 + 4);
    expect(steps.phrase, isNull, reason: 'and selects nothing');
    // The view changed: it goes on in the text.
    reader.setMode(ViewMode.interlinear);
    await settle(tester, 16);
    expect(readAlongDafMark.value, isNull);
    expect(readAlongMark.value, isNotNull);
    along.dispose();
    await tester.pumpWidget(const SizedBox());
  });

  for (final mode in [ViewMode.tzurasHadaf, ViewMode.hebrew]) {
    testWidgets('read-along: the phrase and its translation go along with the reading, catching at each new one ($mode)', (tester) async {
      final engine = _Engine();
      ReadAlongSession.makeEngine = () => engine;
      addTearDown(() => ReadAlongSession.makeEngine = ReadAlong.new);
      final reader = await open(tester, mode: mode, size: const Size(1000, 900));
      final onDaf = mode == ViewMode.tzurasHadaf;
      final steps = onDaf ? stepsOf(tester) : null;
      String? shown() => (onDaf ? steps!.phrase : reader.selectedPhrase)?.split('-ph-').last;
      String? tooltip() => tester.widgetList<TooltipFace>(find.byType(TooltipFace)).map((t) => t.runs.map((r) => r.text).join()).firstOrNull;
      await tester.tap(find.byIcon(Icons.mic_none));
      await settle(tester);
      expect(readAlongActive.value, isTrue);
      final from = engine.word;
      expect(shown(), '0', reason: 'the phrase begun at');
      expect(tooltip(), contains('phrase 0 of'));
      engine.hear(from + 2);
      await settle(tester, 2);
      expect(shown(), '0');
      // Three words to a phrase: the next one's first is not enough.
      engine.hear(from + 3);
      await settle(tester, 2);
      expect(shown(), '0', reason: 'it catches');
      engine.hear(from + 4);
      await settle(tester, 6);
      expect(shown(), '1');
      expect(tooltip(), contains('phrase 1 of'));
      // Skipped ahead, and gone back.
      engine.hear(from + 21);
      await settle(tester, 8);
      expect(shown(), '7');
      expect(tooltip(), contains('phrase 7 of'));
      engine.hear(from + 6);
      await settle(tester, 8);
      expect(shown(), '2');
      expect(tooltip(), contains('phrase 2 of'));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }, variant: const TargetPlatformVariant({TargetPlatform.macOS}));
  }
}
