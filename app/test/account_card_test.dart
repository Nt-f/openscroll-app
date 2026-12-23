import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openscroll/app.dart' show localizationsDelegates, supportedLocales;
import 'package:openscroll/core/api.dart';
import 'package:openscroll/core/catalog.dart';
import 'package:openscroll/core/daily_learning.dart';
import 'package:openscroll/core/storage.dart';
import 'package:openscroll/state/learn.dart';
import 'package:openscroll/state/learning_log.dart';
import 'package:openscroll/state/library.dart';
import 'package:openscroll/state/ownership.dart';
import 'package:openscroll/state/schedules.dart';
import 'package:openscroll/state/session.dart';
import 'package:openscroll/state/settings.dart';
import 'package:openscroll/state/sync.dart';
import 'package:openscroll/ui/settings_page.dart';
import 'package:openscroll/ui/theme.dart';
import 'package:openscroll/ui/widgets/book_cover.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The store, answering when it is told to.
class _Api extends ArtScrollApi {
  _Api(super.deviceId, super.transport);
  bool answer = false;

  @override
  Future<AccountStatus> accountStatus() async {
    while (!answer) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    return AccountStatus(
      connected: true,
      headline: 'This Device is Currently Connected to Your ArtScroll.com Account',
      details: const ['This device is currently connected to', '"someone@example.com"', 'on ArtScroll.com!', 'If you believe this is an error,', 'please call ArtScroll at 1-800-637-6724...447.', 'User ID: 123456'],
    );
  }
}

class _Session extends Session {
  _Session({required super.prefs, required super.settings, required super.store, required super.catalog, required super.learning}) {
    api = _Api(deviceId, api.transport);
    state = SessionState.ready;
    linked = true;
  }
  final asked = <String>[];

  @override
  Future<void> ready() async {}

  @override
  Future<Uint8List> file(String name) async {
    asked.add(name);
    throw StateError('offline');
  }
}

void main() {
  late SharedPreferences prefs;
  late Settings settings;
  late _Session session;
  late SyncStore sync;
  late Ownership ownership;

  Future<void> pump(WidgetTester tester, Widget page, Size size) async {
    await tester.runAsync(() async {
      Hive.init((await Directory.systemTemp.createTemp('account_card_test')).path);
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      settings = Settings(prefs);
      session = _Session(prefs: prefs, settings: settings, store: await ContentStore.open(null), catalog: Catalog(const []), learning: await LearningTable.load());
      sync = SyncStore(prefs, deviceId: () => 'x');
      ownership = Ownership(prefs)..applyCheck({'active_subscriptions': <String>[], 'rentals': <Object>[]});
    });
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider<Session>.value(value: session),
        ChangeNotifierProvider.value(value: sync),
        ChangeNotifierProvider.value(value: ownership),
        ChangeNotifierProvider(create: (_) => ScheduleStore(prefs)),
        ChangeNotifierProvider(create: (_) => LibraryState(prefs)),
        ChangeNotifierProvider(create: (_) => LearningLog(prefs)),
        ChangeNotifierProvider(create: (_) => LearnStore(settings: settings, storage: MemoryLearnStorage())),
      ],
      child: MaterialApp(
        theme: buildTheme(Paper.light(0), Brightness.light),
        supportedLocales: supportedLocales,
        localizationsDelegates: localizationsDelegates,
        home: Scaffold(body: page),
      ),
    ));
    await tester.pump();
  }

  double card(WidgetTester tester) => tester.getSize(find.ancestor(of: find.text('Sign out'), matching: find.byType(Card))).height;

  for (final (name, size) in [('a phone', const Size(390, 844)), ('a desktop', const Size(1280, 800))]) {
    testWidgets('on $name the account card is one size before and after the store answers', (tester) async {
      await pump(tester, const SettingsPage(), size);
      expect(find.text('User ID: 123456'), findsNothing);
      final waiting = card(tester);
      (session.api as _Api).answer = true;
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump();
      expect(find.text('User ID: 123456'), findsOneWidget);
      expect(card(tester), waiting);
    });
  }

  testWidgets('the whole library, bought once, stands where the subscription did', (tester) async {
    await pump(tester, const SettingsPage(), const Size(1280, 800));
    (session.api as _Api).answer = true;
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.text('Subscription'), findsOneWidget);
    ownership.noteWhole();
    await tester.pump();
    expect(find.text('Subscription'), findsNothing);
    expect(find.text('The entire library is yours'), findsOneWidget);
  });

  testWidgets('wide, one section shows at a time beside the list of them', (tester) async {
    await pump(tester, const SettingsPage(), const Size(1280, 800));
    (session.api as _Api).answer = true;
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.text('Theme'), findsNothing);
    await tester.tap(find.text('Appearance'));
    await tester.pump();
    expect(find.text('Theme'), findsOneWidget);
    expect(find.text('Sign out'), findsNothing);
  });

  testWidgets('a cover keeps its place, and its spine where there is no picture', (tester) async {
    BookCover.forget();
    Widget cover(String sku) => Center(child: BookCover(sku: sku, width: 48, height: 68, fallback: const Text('spine')));
    await pump(tester, cover('TSA1EI'), const Size(390, 844));
    expect(session.asked, ['tsa1ei.png']);
    await tester.pump();
    expect(find.text('spine'), findsOneWidget);
    expect(tester.getSize(find.byType(BookCover)), const Size(48, 68));
    await pump(tester, cover('SEF-T01'), const Size(390, 844));
    expect(session.asked, isEmpty, reason: 'a free volume has no cover to ask for');
  });
}
