import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openscroll/app.dart';
import 'package:openscroll/core/catalog.dart';
import 'package:openscroll/core/daily_learning.dart';
import 'package:openscroll/core/server_search.dart';
import 'package:openscroll/core/storage.dart';
import 'package:openscroll/l10n/strings.dart';
import 'package:openscroll/state/library.dart';
import 'package:openscroll/state/search.dart';
import 'package:openscroll/state/session.dart';
import 'package:openscroll/state/settings.dart';
import 'package:openscroll/ui/reader/search_sheet.dart';
import 'package:openscroll/ui/theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory dir;
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    dir = await Directory.systemTemp.createTemp('search_sheet_test');
    Hive.init(dir.path);
  });
  tearDownAll(() => dir.delete(recursive: true));

  Map<String, dynamic> row(String id, String sku) => {
        'id': id,
        'sku': sku,
        'phrase_id': 'p-$id',
        'filename': 'f-$id.xml',
        'tractate_name': 'Book $sku',
        'title_left': 'Place $id',
        'type': 'T',
        'snippet': 'before <b>Michal</b> after $id',
      };

  testWidgets('scrolling to the end asks for each next page, once', (tester) async {
    late Session session;
    late SearchState search;
    late SharedPreferences prefs;
    final starts = <int>[];
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      session = Session(
        prefs: prefs,
        settings: Settings(prefs),
        store: await ContentStore.open(null),
        catalog: Catalog(const []),
        learning: await LearningTable.load(),
      );
      search = SearchState(
        session,
        serverFetch: (q, start, limit) async {
          starts.add(start);
          final n = start + limit > 45 ? 45 - start : limit;
          return ServerPage.fromJson({
            'total': 45,
            'results': [for (var i = start; i < start + n; i++) row('$i', 'OWN')],
          });
        },
        accessProbe: (_) async => true,
      );
    });
    tester.view.physicalSize = const Size(390, 844) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: session),
        ChangeNotifierProvider(create: (_) => LibraryState(prefs)),
        ChangeNotifierProvider.value(value: search),
      ],
      child: MaterialApp(
        theme: buildTheme(Paper.light(0), Brightness.light),
        supportedLocales: supportedLocales,
        localizationsDelegates: localizationsDelegates,
        home: Scaffold(body: SearchSheet(onOpen: (_, _, _) {})),
      ),
    ));
    await tester.tap(find.text(S.en.entireLibrary));
    await tester.enterText(find.byType(TextField), 'Michal');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    await tester.pump();
    expect(starts, [0]);
    await tester.drag(find.byType(ListView), const Offset(0, -3000));
    await tester.pump();
    await tester.pump();
    // Every scroll event near the end asks; only one load at a time goes.
    expect(starts.take(2), [0, 20]);
    await tester.drag(find.byType(ListView), const Offset(0, -6000));
    await tester.pump();
    await tester.pump();
    expect(starts, [0, 20, 40]);
    expect(search.server.done, isTrue);
    expect(find.text(S.en.loadMoreResults), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final (language, s) in [(UiLanguage.english, S.en), (UiLanguage.hebrew, S.he), (UiLanguage.yiddish, S.yi)]) {
    testWidgets('entire library in ${s.code}: highlighted hits, unowned marked, owned open', (tester) async {
      late Session session;
      late LibraryState library;
      late SearchState search;
      final opened = <String>[];
      final asked = <ServerQuery>[];
      final probed = <String>[];
      await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final settings = Settings(prefs)..uiLanguage = language;
        session = Session(
          prefs: prefs,
          settings: settings,
          store: await ContentStore.open(null),
          catalog: Catalog(const []),
          learning: await LearningTable.load(),
        );
        library = LibraryState(prefs)..noteAccess('OWN', true);
        search = SearchState(
          session,
          serverFetch: (q, start, limit) async {
            asked.add(q);
            return ServerPage.fromJson({
              'total': 3,
              'results': [row('1', 'OWN'), row('2', 'CHUEI'), row('3', 'MAYBE')],
            });
          },
          // This account has OWN and MAYBE; CHUEI is not in it.
          accessProbe: (sku) async {
            probed.add(sku);
            return sku != 'CHUEI';
          },
        );
      });
      // Chips wrap; anything else overflowing still fails (see l10n_test).
      final onError = FlutterError.onError;
      FlutterError.onError = (details) {
        if (details.exceptionAsString().contains('RenderFlex overflowed')) return;
        onError?.call(details);
      };
      addTearDown(() => FlutterError.onError = onError);
      tester.view.physicalSize = const Size(390, 844) * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: session),
          ChangeNotifierProvider.value(value: library),
          ChangeNotifierProvider.value(value: search),
        ],
        child: MaterialApp(
          theme: buildTheme(Paper.light(0), Brightness.light),
          locale: localeFor(language),
          supportedLocales: supportedLocales,
          localizationsDelegates: localizationsDelegates,
          home: Scaffold(body: SearchSheet(onOpen: (sku, file, at) => opened.add('$sku|$file|$at'))),
        ),
      ));
      await tester.tap(find.text(s.entireLibrary));
      await tester.pump();
      expect(find.text(s.searchOriginal), findsOneWidget);
      await tester.tap(find.text(s.exactPhrase));
      await tester.enterText(find.byType(TextField), 'Michal');
      // Typing is debounced: nothing is asked until the pause.
      await tester.pump(const Duration(milliseconds: 100));
      expect(asked, isEmpty);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(asked.single.mode.name, 'exact');
      expect(asked.single.original, isFalse);
      await tester.pump();
      await tester.pump();
      expect(probed, ['CHUEI', 'MAYBE']);
      expect(library.access['CHUEI'], isFalse);
      expect(find.text(s.searchLibraryCount(3)), findsOneWidget);
      expect(find.text(s.notInYourLibrary), findsOneWidget);
      expect(find.textContaining('after 1', findRichText: true), findsOneWidget);

      await tester.tap(find.textContaining('after 2', findRichText: true));
      expect(opened, isEmpty);
      await tester.tap(find.textContaining('after 1', findRichText: true));
      await tester.pump();
      await tester.tap(find.textContaining('after 3', findRichText: true));
      await tester.pump();
      expect(opened, ['OWN|f-1.xml|p-1', 'MAYBE|f-3.xml|p-3']);
      // The list asked about the unknown in the background; each tap asked
      // again, whatever was known: a book may be bought since.
      expect(probed, ['CHUEI', 'MAYBE', 'OWN', 'MAYBE']);
      expect(tester.takeException(), isNull);
      // Leaves no debounce timer behind.
      await tester.pumpWidget(const SizedBox());
    });
  }
}
