import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openscroll/app.dart';
import 'package:openscroll/core/api.dart';
import 'package:openscroll/core/catalog.dart';
import 'package:openscroll/core/daily_learning.dart';
import 'package:openscroll/core/storage.dart';
import 'package:openscroll/core/transport.dart';
import 'package:openscroll/state/downloads.dart';
import 'package:openscroll/state/session.dart';
import 'package:openscroll/state/settings.dart';
import 'package:openscroll/ui/downloads_page.dart';
import 'package:openscroll/ui/theme.dart';
import 'package:openscroll/ui/widgets/bookshelf.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeApi extends ArtScrollApi {
  _FakeApi(this.volumes) : super('0123456789abcdef0123456789abcdef', Transport());
  final Map<String, List<String>> volumes;

  @override
  Future<String> getContents(String sku) async => jsonEncode([for (final f in volumes[sku]!) {'filename': f}]);

  @override
  Future<Uint8List> getFile(String filename) async => Uint8List.fromList(utf8.encode(filename * 40));
}

CatalogBook _book(String id, String title, List<String> skus) => CatalogBook(
      id: id,
      slug: id,
      category: 'talmud-bavli',
      cat1: '',
      lang: 'english',
      title: title,
      description: '',
      volumes: [
        for (var i = 0; i < skus.length; i++)
          CatalogVolume(sku: skus[i], label: 'Vol. ${i + 1}', seq: i + 1, range: '', span: null, subtitle: ''),
      ],
    );

void main() {
  group('spine gauge', () {
    test('each volume counts equally: downloaded whole, kept by its share', () {
      final g = SpineGauge.of(const [
        VolumePresence(sku: 'a', files: 10, stored: 10, downloaded: true),
        VolumePresence(sku: 'b', files: 10, stored: 5),
        VolumePresence(sku: 'c', files: 10, stored: 1),
        VolumePresence(sku: 'd', files: 10),
      ]);
      expect(g.downloaded, 0.25);
      expect(g.kept, closeTo(0.15, 1e-9));
      expect(g.percent, 40);
      expect(g.complete, isFalse);
    });

    test('never rounds a partial book to 100% or a stored page to 0%', () {
      expect(const SpineGauge(downloaded: 0, kept: 0.999).percent, 99);
      expect(const SpineGauge(downloaded: 0, kept: 0.001).percent, 1);
      expect(const SpineGauge(downloaded: 1, kept: 0).percent, 100);
      expect(const SpineGauge(downloaded: 1, kept: 0).complete, isTrue);
    });

    testWidgets('a gauged spine is named with its share on this device', (tester) async {
      final book = _book('shabbos', 'Shabbos', ['S1', 'S2']);
      Future<void> pump(SpineGauge g) => tester.pumpWidget(MaterialApp(
            theme: buildTheme(Paper.light(0), Brightness.light),
            home: Scaffold(body: Center(child: BookSpine(book: book, gauge: g, onTap: () {}))),
          ));
      await pump(const SpineGauge(downloaded: 0.5, kept: 0.25));
      expect(find.bySemanticsLabel(RegExp(r'Shabbos, 75% on this device')), findsOneWidget);
      expect(find.text('75%'), findsOneWidget);
      await pump(const SpineGauge(downloaded: 1, kept: 0));
      expect(find.byIcon(Icons.check), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp(r'100% on this device')), findsOneWidget);
    });
  });

  group('Offline page', () {
    late Directory dir;
    setUpAll(() async {
      dir = await Directory.systemTemp.createTemp('offline_test');
      Hive.init(dir.path);
    });
    tearDownAll(() async {
      await Hive.close();
      await dir.delete(recursive: true);
    });

    for (final (name, size) in [('phone', const Size(390, 844)), ('desktop', const Size(1280, 860))]) {
      testWidgets('shows only books with something stored, on $name', (tester) async {
        late Session session;
        late Settings settings;
        await tester.runAsync(() async {
          SharedPreferences.setMockInitialValues({});
          final prefs = await SharedPreferences.getInstance();
          settings = Settings(prefs);
          final store = await ContentStore.open(null);
          await store.indexed;
          await store.clearAll();
          final api = _FakeApi({
            'B1': ['b1.xml', 'b2.xml'],
            'S1': ['s1.xml', 's2.xml'],
            'S2': ['s3.xml', 's4.xml'],
            'E1': ['e1.xml'],
          });
          await store.download(api, ['B1']);
          await store.contentsJson(api, 'S1');
          await store.file(api, 's1.xml');
          // Contents alone: not on the shelves.
          await store.contentsJson(api, 'E1');
          session = Session(
            prefs: prefs,
            settings: settings,
            store: store,
            catalog: Catalog([
              _book('berachos', 'Berachos', ['B1']),
              _book('shabbos', 'Shabbos', ['S1', 'S2']),
              _book('eruvin', 'Eruvin', ['E1']),
            ]),
            learning: await LearningTable.load(),
          );
        });
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final onError = FlutterError.onError;
        FlutterError.onError = (details) {
          // The test font's glyphs are full em squares; see l10n_test.
          if (details.exceptionAsString().contains('RenderFlex overflowed')) return;
          onError?.call(details);
        };
        addTearDown(() => FlutterError.onError = onError);
        await tester.pumpWidget(MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: settings),
            ChangeNotifierProvider.value(value: session),
            ChangeNotifierProvider(create: (_) => Downloads(session)),
          ],
          child: MaterialApp(
            theme: buildTheme(Paper.light(0), Brightness.light),
            localizationsDelegates: localizationsDelegates,
            supportedLocales: supportedLocales,
            home: const Scaffold(body: DownloadsPage()),
          ),
        ));
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.bySemanticsLabel(RegExp(r'^Berachos, 100% on this device')), findsOneWidget);
        expect(find.bySemanticsLabel(RegExp(r'^Shabbos, 25% on this device')), findsOneWidget);
        expect(find.bySemanticsLabel(RegExp(r'^Eruvin')), findsNothing);
        expect(find.text('1 of 2 complete'), findsOneWidget);

        // Berachos is selected first; pick Shabbos and see its volumes.
        await tester.tap(find.bySemanticsLabel(RegExp(r'^Shabbos, 25%')));
        await tester.pumpAndSettle();
        expect(find.text('Download the rest (2 volumes)'), findsOneWidget);
        expect(find.text('Not on this device'), findsOneWidget);

        await tester.tap(find.text('From reading'));
        await tester.pump();
        expect(find.bySemanticsLabel(RegExp(r'^Berachos')), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
