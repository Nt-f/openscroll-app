import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openscroll/app.dart' show localizationsDelegates, supportedLocales;
import 'package:openscroll/core/catalog.dart';
import 'package:openscroll/core/daily_learning.dart';
import 'package:openscroll/core/storage.dart';
import 'package:openscroll/l10n/strings.dart';
import 'package:openscroll/state/downloads.dart';
import 'package:openscroll/state/library.dart';
import 'package:openscroll/state/session.dart';
import 'package:openscroll/state/settings.dart';
import 'package:openscroll/ui/theme.dart';
import 'package:openscroll/ui/widgets/download_all.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Records what would be queued, and downloads nothing.
class _Queue extends Downloads {
  _Queue(super.session, {super.library});
  final queued = <(String, List<String>)>[];
  @override
  void enqueue(String title, List<String> skus, {bool refresh = false}) => queued.add((title, skus));
}

CatalogBook _book(String id, List<String> skus) => CatalogBook(
      id: id,
      slug: id,
      category: 'talmud',
      cat1: '',
      lang: 'en',
      title: id,
      description: '',
      volumes: [for (final s in skus) CatalogVolume(sku: s, label: s, seq: null, range: '', span: null, subtitle: '')],
    );

void main() {
  late Directory dir;
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    dir = await Directory.systemTemp.createTemp('download_all_test');
    Hive.init(dir.path);
  });
  tearDownAll(() => dir.delete(recursive: true));

  testWidgets('download all: asked first, every volume checked, only what the account opens queued', (tester) async {
    late Session session;
    late LibraryState library;
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      session = Session(prefs: prefs, settings: Settings(prefs), store: await ContentStore.open(null), catalog: Catalog(const []), learning: await LearningTable.load());
      library = LibraryState(prefs)
        ..noteAccess('a1', true)
        ..noteAccess('a2', false);
    });
    final downloads = _Queue(session, library: library);
    final probed = <String>[];
    final books = [_book('Berachos', ['a1', 'a2']), _book('Shabbos', ['b1', 'b2', 'b3'])];
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: session),
        ChangeNotifierProvider.value(value: library),
        ChangeNotifierProvider<Downloads>.value(value: downloads),
      ],
      child: MaterialApp(
        theme: buildTheme(Paper.light(0), Brightness.light),
        supportedLocales: supportedLocales,
        localizationsDelegates: localizationsDelegates,
        home: Scaffold(
          body: DownloadAllButton(
            title: 'Talmud',
            books: books,
            // a1 and b1 open, b2 does not, b3 could not be told (offline),
            // and a2, refused before, has been bought since.
            probe: (sku) async {
              probed.add(sku);
              return switch (sku) { 'a1' || 'a2' || 'b1' => true, 'b2' => false, _ => null };
            },
          ),
        ),
      ),
    ));
    await tester.tap(find.text(S.en.downloadAll));
    await tester.pumpAndSettle();
    // Every volume not on the device, a2's earlier refusal notwithstanding.
    expect(find.text(S.en.downloadAllMessage(5)), findsOneWidget);
    expect(downloads.queued, isEmpty);
    await tester.tap(find.widgetWithText(FilledButton, S.en.downloadAll));
    await tester.pumpAndSettle();
    expect(probed..sort(), ['a1', 'a2', 'b1', 'b2', 'b3'], reason: 'asked every time, never taken from what was learned');
    expect([for (final (t, s) in downloads.queued) '$t:${s.join(',')}'], ['Berachos:a1,a2', 'Shabbos:b1']);
    expect(find.text(S.en.downloadAllQueued(3)), findsOneWidget);
    expect(library.access['a2'], isTrue, reason: 'and what it learned is kept for the background downloads');
    expect(library.access['b3'], isNull, reason: 'not told is not refused: asked again next time');
  });

  testWidgets('a refusal learned before linking is forgotten once the account changes', (tester) async {
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final session = Session(prefs: prefs, settings: Settings(prefs), store: await ContentStore.open(null), catalog: Catalog(const []), learning: await LearningTable.load());
      final library = LibraryState(prefs)..noteAccess('TBA1', false);
      session.onAccountChanged = library.forgetAccess;
      session.setLinked(true);
      expect(library.access, isEmpty);
      // And stays forgotten across a restart.
      expect(LibraryState(prefs).access, isEmpty);
      library.noteAccess('TBA1', true);
      session.setLinked(true); // no change: what this account showed stands
      expect(library.access['TBA1'], isTrue);
      session.accountChanged(); // linked again, perhaps to another account
      expect(library.access, isEmpty);
    });
  });
}
