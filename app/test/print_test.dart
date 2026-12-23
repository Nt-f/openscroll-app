import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openscroll/core/catalog.dart';
import 'package:openscroll/core/daily_learning.dart';
import 'package:openscroll/core/print_plan.dart';
import 'package:openscroll/core/storage.dart';
import 'package:openscroll/state/library.dart';
import 'package:openscroll/state/schedules.dart';
import 'package:openscroll/state/session.dart';
import 'package:openscroll/state/settings.dart';
import 'package:openscroll/ui/print/print_jobs.dart';
import 'package:openscroll/ui/print/print_page.dart';
import 'package:openscroll/ui/print/sheets.dart';
import 'package:openscroll/ui/theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A session whose files are given, not fetched.
class _Files extends Session {
  _Files(this.files, {required super.prefs, required super.settings, required super.store, required super.catalog, required super.learning});
  final Map<String, Object> files;

  @override
  Future<Uint8List> file(String name) async => switch (files[name] ?? (throw StateError('no $name'))) {
        final String text => Uint8List.fromList(utf8.encode(text)),
        final Uint8List bytes => bytes,
        _ => throw StateError(name),
      };
}

// The publisher's shape, invented words; long enough to run onto a second
// page.
final _amud = '''<page type="translation"><talmud>
<section sec-type="Mishna" id="t-sec-1"><title>Mishnah</title>
${[for (var i = 0; i < 40; i++) '<statement id="t-st-$i" type="statement"><statement-para><phrase id="t-ph-$i"><original>מאימתי קורין</original><translation><bold>FROM WHEN</bold> may one recite the words, a passage long enough to wrap over several lines of the page, number $i<xref rid="t-fn-1">1</xref></translation></phrase></statement-para></statement>'].join('\n')}
</section></talmud>
<fn-group type="regular"><footnote id="t-fn-1"><label>1.</label><p>A note on the passage.</p></footnote></fn-group></page>''';

Future<void> _font(String family, List<String> files) async {
  final loader = FontLoader(family);
  for (final f in files) {
    loader.addFont(Future.value(ByteData.sublistView(File('assets/fonts/$f').readAsBytesSync())));
  }
  await loader.load();
}

void main() {
  late Directory dir;
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    dir = await Directory.systemTemp.createTemp('print_test');
    Hive.init(dir.path);
    await _font('FrankRuhlLibre', ['FrankRuhlLibre-Regular.ttf', 'FrankRuhlLibre-Bold.ttf']);
    await _font('Literata', ['Literata-Regular.ttf', 'Literata-Bold.ttf', 'Literata-Italic.ttf', 'Literata-BoldItalic.ttf']);
    await _font('Inter', ['Inter-Regular.ttf', 'Inter-SemiBold.ttf', 'Inter-Bold.ttf']);
  });
  tearDownAll(() => dir.delete(recursive: true));

  testWidgets('a year as bookmarks and as a mini book; a reading as pages of text', (tester) async {
    // Where to leave the PDFs to look at (unset: not kept).
    final out = Platform.environment['PRINT_OUT'];
    // A real section to print instead of the invented one.
    final real = Platform.environment['PRINT_SECTION'];
    late BuildContext context;
    late Session session;
    late Settings settings;
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      settings = Settings(prefs);
      // Looks to check by eye: the modern look, statements shaded.
      if (Platform.environment['PRINT_MODERN'] != null) {
        settings
          ..look = ReadingLook.modern
          ..statementBreakdown = true;
      }
      final files = <String, Object>{'t-002a.xml': real == null ? _amud : File(real).readAsStringSync()};
      // Its figures, beside it.
      if (real != null) {
        for (final f in File(real).parent.listSync().whereType<File>().where((f) => f.path.endsWith('.png'))) {
          files[f.uri.pathSegments.last] = f.readAsBytesSync();
        }
      }
      session = _Files(
        files,
        prefs: prefs,
        settings: settings,
        store: await ContentStore.open(null),
        catalog: Catalog(const []),
        learning: await LearningTable.load(),
      );
    });
    await tester.pumpWidget(MultiProvider(
      providers: [ChangeNotifierProvider<Session>.value(value: session), ChangeNotifierProvider<Settings>.value(value: settings)],
      child: MaterialApp(home: Builder(builder: (c) {
        context = c;
        return const SizedBox();
      })),
    ));

    await tester.runAsync(() async {
      final stage = offscreenFor(context);
      final table = session.learning;
      final bavli = categoryById('talmud-bavli')!;
      final rows = scheduleRows(
        from: DateTime(2026, 12, 6),
        days: 365,
        readingOn: (d) => table.readingsFor(bavli, d).where((r) => r.calendar == 'dafyomi').firstOrNull?.reference,
        hebrewDate: table.hebrewDate,
      );
      expect(rows.where((r) => r.reading != null).length, greaterThan(300), reason: 'Daf Yomi every day');
      final info = ScheduleSheetInfo(title: 'Daf Yomi', hebrewDate: table.hebrewDate);
      for (final bookmark in [true, false]) {
        final printout = await printSheets(stage, scheduleSheets(info, rows, bookmark: bookmark));
        // 365 days: 7 faces of 56 make three sheets of bookmarks; a cover
        // and 14 pages of 28 make four sheets of mini book.
        expect(printout.pages, bookmark ? 3 : 4);
        expect(String.fromCharCodes(printout.pdf.sublist(0, 5)), '%PDF-');
        if (out != null) File('$out/${bookmark ? 'bookmark' : 'minibook'}.pdf').writeAsBytesSync(printout.pdf);
        printout.dispose();
      }

      final reading = PrintReading(
        title: 'Berachos 2',
        occasion: 'Shabbos · Daf Yomi',
        sections: [PrintSection(file: 't-002a.xml', title: 'Berachos 2a')],
        options: settings.renderOptions(ViewMode.interlinear, inlineNotesShelf: false),
        hebrewView: false,
      );
      final skipped = <String>[];
      final text = await printReadings(context, stage, [reading], footnotes: true, skipped: (f, e) => skipped.add('$f: $e'));
      expect(skipped, isEmpty);
      expect(text.pages, greaterThanOrEqualTo(2), reason: 'forty passages run past a page');
      if (out != null) File('$out/text.pdf').writeAsBytesSync(text.pdf);
      text.dispose();
    });
  });

  testWidgets('the print page lists the coming Shabbos and makes a schedule', (tester) async {
    late Session session;
    late Settings settings;
    late SharedPreferences prefs;
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      settings = Settings(prefs);
      session = _Files(const {}, prefs: prefs, settings: settings, store: await ContentStore.open(null), catalog: Catalog(const []), learning: await LearningTable.load());
    });
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<Session>.value(value: session),
        ChangeNotifierProvider<Settings>.value(value: settings),
        ChangeNotifierProvider(create: (_) => LibraryState(prefs)),
        ChangeNotifierProvider(create: (_) => ScheduleStore(prefs)),
      ],
      child: MaterialApp(theme: buildTheme(Paper.light(0), Brightness.light), home: const PrintPage()),
    ));
    await tester.pump();
    // The followed programmes for the coming Shabbos, each to tick.
    expect(find.byType(CheckboxListTile), findsWidgets);
    await tester.tap(find.text('Schedule'));
    await tester.pump();
    expect(find.text('Bookmark'), findsOneWidget);
    await tester.tap(find.text('Make PDF'));
    // The work is real (pictures, compression) and timed (a test's clock
    // is fake): turn both until it is done.
    for (var i = 0; i < 200 && find.text('Save PDF').evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.text('3 pages'), findsOneWidget, reason: 'a year of bookmarks');
    expect(find.text('Save PDF'), findsOneWidget);
  });
}
