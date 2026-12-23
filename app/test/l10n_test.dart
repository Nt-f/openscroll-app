import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoSlidingSegmentedControl;
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openscroll/core/learn_client.dart';
import 'package:openscroll/state/learn.dart';
import 'package:openscroll/app.dart';
import 'package:openscroll/core/catalog.dart';
import 'package:openscroll/core/daily_learning.dart';
import 'package:openscroll/core/schedules.dart';
import 'package:openscroll/core/storage.dart';
import 'package:openscroll/l10n/strings.dart';
import 'package:openscroll/state/downloads.dart';
import 'package:openscroll/state/learning_log.dart';
import 'package:openscroll/state/library.dart';
import 'package:openscroll/state/prefetch.dart';
import 'package:openscroll/state/schedules.dart';
import 'package:openscroll/state/search.dart';
import 'package:openscroll/state/session.dart';
import 'package:openscroll/state/settings.dart';
import 'package:openscroll/state/sync.dart';
import 'package:openscroll/core/bnh.dart';
import 'package:openscroll/ui/saved_page.dart';
import 'package:openscroll/ui/reader/marks.dart' show recordIcon;
import 'package:openscroll/ui/home_page.dart';
import 'package:openscroll/ui/stats_page.dart';
import 'package:openscroll/core/chazarah.dart';
import 'package:openscroll/ui/settings_page.dart';
import 'package:openscroll/ui/theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('strings', () {
    test('every language names every shelf, program, view and unit', () {
      for (final s in [S.en, S.he, S.yi]) {
        for (final c in categories) {
          expect(s.shelfTitle(c), isNotEmpty);
          for (final p in c.yomi) {
            expect(s.program(p.type, p.label), isNotEmpty);
          }
        }
        for (final m in ViewMode.values) {
          expect(s.viewMode(m), isNotEmpty);
        }
        for (final k in UnitKind.values) {
          expect(s.unitCount(k, 3), contains('3'));
        }
        for (var d = 1; d <= 7; d++) {
          expect(s.weekday(d), isNotEmpty);
        }
      }
    });

    test('Hebrew and Yiddish translate the shelves and programs rather than fall back', () {
      for (final s in [S.he, S.yi]) {
        for (final c in categories) {
          expect(s.shelfTitle(c), isNot(c.title), reason: '${s.code} ${c.id}');
          for (final p in c.yomi) {
            expect(s.program(p.type, p.label), isNot(p.label), reason: '${s.code} ${p.type}');
          }
        }
      }
    });

    test('Yiddish weekdays and dates', () {
      expect(S.yi.weekday(DateTime.sunday), 'זונטיק');
      expect(S.yi.weekday(DateTime.saturday), 'שבת');
      expect(S.yi.weekday(DateTime.monday), 'מאָנטיק');
      expect(S.yi.weekday(DateTime.friday), 'פֿרײַטיק');
      expect(S.yi.dailyLearning, "דער טאָג'ס לערנען");
      expect(S.yi.navLibrary, 'ביבליאָטעק');
      expect(S.he.mastheadDate(DateTime(2026, 11, 19)), 'יום חמישי, 19 בנובמבר');
      expect(S.en.mastheadDate(DateTime(2026, 11, 19)), 'Thursday, 19 November');
    });

    test('the setting maps to a locale and back to strings', () {
      expect(localeFor(UiLanguage.system), isNull);
      expect(S.forCode(localeFor(UiLanguage.hebrew)!.languageCode), same(S.he));
      expect(S.forCode(localeFor(UiLanguage.yiddish)!.languageCode), same(S.yi));
      expect(S.forCode('fr'), same(S.en));
    });
  });

  group('pages', () {
    late Directory dir;
    late Settings settings;
    late Session session;
    late SharedPreferences prefs;

    setUpAll(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      dir = await Directory.systemTemp.createTemp('l10n_test');
      Hive.init(dir.path);
    });
    tearDownAll(() => dir.delete(recursive: true));

    late SyncStore sync;

    Future<void> pump(WidgetTester tester, UiLanguage language, Widget page, {void Function(Settings s)? tweak, void Function(SyncStore s)? records, void Function(LibraryState l)? library}) async {
      await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        prefs = await SharedPreferences.getInstance();
        settings = Settings(prefs)..uiLanguage = language;
        tweak?.call(settings);
        session = Session(
          prefs: prefs,
          settings: settings,
          store: await ContentStore.open(null),
          catalog: Catalog(const []),
          learning: await LearningTable.load(),
        );
        sync = SyncStore(prefs, deviceId: () => session.deviceId);
        records?.call(sync);
      });
      // The test font draws every glyph as a full em square, so any heading
      // "overflows" in every language, English too; real overflow is checked
      // in screenshots with the real fonts. Anything else still fails.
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
          ChangeNotifierProvider.value(value: settings),
          ChangeNotifierProvider.value(value: session),
          ChangeNotifierProvider(create: (_) {
            final l = LibraryState(prefs);
            library?.call(l);
            return l;
          }),
          ChangeNotifierProvider(create: (_) => ScheduleStore(prefs)),
          ChangeNotifierProvider(create: (_) => LearningLog(prefs)),
          ChangeNotifierProvider(create: (_) => Downloads(session)),
          // Never started: no timers, no network.
          ChangeNotifierProvider(
            create: (c) => Prefetcher(
              prefs: prefs,
              session: session,
              settings: settings,
              library: c.read<LibraryState>(),
              schedules: c.read<ScheduleStore>(),
              downloads: c.read<Downloads>(),
            ),
          ),
          ChangeNotifierProvider(create: (_) => SearchState(session)),
          ChangeNotifierProvider.value(value: sync),
          // Learn mode: progress in memory, and no server to ask.
          ChangeNotifierProvider(create: (_) => LearnStore(settings: settings, storage: MemoryLearnStorage())),
          ChangeNotifierProvider(create: (_) => LearnAnalyses(store: null, client: () => LearnClient(base: ''))),
          // Not linked, so it never syncs: no network.
          Provider(create: (_) => SyncDriver(store: sync, session: session), dispose: (_, d) => d.dispose()),
        ],
        child: MaterialApp(
          theme: buildTheme(Paper.light(0), Brightness.light),
          locale: localeFor(language),
          supportedLocales: supportedLocales,
          localizationsDelegates: localizationsDelegates,
          home: Scaffold(body: page),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 100));
    }

    TextDirection direction(WidgetTester tester, Finder f) => Directionality.of(tester.element(f));

    for (final (language, s) in [(UiLanguage.hebrew, S.he), (UiLanguage.yiddish, S.yi)]) {
      testWidgets('Settings in ${s.code} reads right to left, in its own words', (tester) async {
        await pump(tester, language, const SettingsPage());
        expect(find.text(s.settings), findsOneWidget);
        expect(find.text(s.appearance), findsOneWidget);
        expect(find.text(s.languageRow), findsOneWidget);
        expect(find.text(S.en.theme), findsNothing);
        expect(find.text(s.theme), findsOneWidget);
        expect(direction(tester, find.text(s.settings)), TextDirection.rtl);
        expect(tester.takeException(), isNull);
      });

      testWidgets('Today in ${s.code} reads right to left, in its own words', (tester) async {
        await pump(tester, language, const HomePage());
        expect(find.text(s.dailyLearning), findsOneWidget);
        expect(find.text(s.mastheadDate(DateTime.now())), findsOneWidget);
        expect(find.text(S.en.dailyLearning), findsNothing);
        expect(direction(tester, find.text(s.dailyLearning)), TextDirection.rtl);
        expect(tester.takeException(), isNull);
      });
    }

    for (final (language, s) in [(UiLanguage.english, S.en), (UiLanguage.hebrew, S.he), (UiLanguage.yiddish, S.yi)]) {
      testWidgets('Today in ${s.code} lists chazarah apart, and a review can be ticked', (tester) async {
        await pump(tester, language, const HomePage(), tweak: (st) => st.following = ['dafyomi']);
        final context = tester.element(find.byType(HomePage));
        final now = DateTime.now();
        final yesterday = DateTime(now.year, now.month, now.day - 1);
        context.read<LibraryState>().setDone('dafyomi', true, yesterday);
        final log = context.read<LearningLog>()..setPlan('dafyomi', ReviewPlan(since: yesterday));
        await tester.pump(const Duration(milliseconds: 100));
        // (In Hebrew and Yiddish the heading and the plans button share a word.)
        expect(find.text(s.chazarahCaps), findsWidgets);
        expect(find.text('0/1'), findsOneWidget);
        expect(direction(tester, find.text('0/1')), s.rtl ? TextDirection.rtl : TextDirection.ltr);
        // The day's own count is the day's learning only.
        expect(find.textContaining(s.learnedOf(1).trim(), findRichText: true), findsOneWidget);
        await tester.tap(find.byTooltip(s.markLearned).last);
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text('1/1'), findsOneWidget, reason: 'done today stays on the list, ticked');
        expect(log.reviewsDone, 1);
        expect(tester.takeException(), isNull);
      });

      testWidgets('Stats in ${s.code}', (tester) async {
        await pump(tester, language, const StatsPage(), tweak: (st) => st.following = ['dafyomi']);
        final context = tester.element(find.byType(StatsPage));
        final now = DateTime.now();
        context.read<LibraryState>().setDone('dafyomi', true, now);
        context.read<LearningLog>().addTime('talmud-bavli:berachos', 'Berachos', const Duration(minutes: 75));
        await tester.pump(const Duration(seconds: 1));
        expect(find.text(s.stats), findsOneWidget);
        expect(find.text(s.duration(75 * 60)), findsWidgets);
        expect(find.text('Berachos'), findsOneWidget);
        expect(direction(tester, find.text(s.stats)), s.rtl ? TextDirection.rtl : TextDirection.ltr);
        expect(tester.takeException(), isNull);
      });
    }

    for (final (language, s) in [(UiLanguage.english, S.en), (UiLanguage.hebrew, S.he)]) {
      testWidgets('custom colours in ${s.code}: rows, a picker, and a warning on faint text', (tester) async {
        await pump(tester, language, const SettingsPage(), tweak: (st) {
          st.theme = AppTheme.custom;
          st.customColors = {...st.customColors, 'bg': 0xFFFFFFFF, 'fg': 0xFFBBBBBB};
        });
        expect(find.text(s.customBackground), findsOneWidget);
        expect(find.text(s.customAccent2), findsOneWidget);
        // Warmth means nothing to a page of the reader's own colour.
        expect(find.text(s.paperWarmth), findsNothing);
        expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
        // The account card spins while it connects, so the page never settles.
        await tester.tap(find.text(s.customText));
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text(s.hexColour), findsOneWidget);
        expect(direction(tester, find.text(s.hexColour)), TextDirection.ltr);
        // The picker's own, over the account form still loading beneath it.
        await tester.enterText(find.descendant(of: find.byType(Dialog), matching: find.byType(TextField)), '#111111');
        await tester.tap(find.text(s.apply));
        await tester.pump(const Duration(milliseconds: 400));
        expect(settings.customColors['fg'], 0xFF111111);
        // Readable again: the warning, and the reset inside it, are gone.
        expect(find.byIcon(Icons.warning_amber_rounded), findsNothing);
        expect(find.text(s.resetColours), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    for (final (language, s) in [(UiLanguage.english, S.en), (UiLanguage.hebrew, S.he), (UiLanguage.yiddish, S.yi)]) {
      testWidgets('Saved in ${s.code}: records by kind, filters, and the device-only note', (tester) async {
        await pump(tester, language, const SavedPage(), records: (sync) {
          sync.create(BnhKind.highlight, {'filename': 'f.xml', 'sku': 'X', 'title': 'a phrase', 'highlightcolor_id': 'local-blue'});
          sync.create(BnhKind.note, {'filename': 'f.xml', 'sku': 'X', 'title': 'גמרא\t  "נקראו"', 'text': 'my note'});
          sync.create(BnhKind.bookmark, {'filename': 'g.xml', 'sku': 'X', 'title': 'a place'});
        });
        expect(find.text(s.highlights), findsWidgets);
        expect(find.text(s.notes), findsWidgets);
        expect(find.text('my note'), findsOneWidget);
        expect(find.text(s.syncLocalOnly), findsOneWidget);
        await tester.tap(find.widgetWithText(ChoiceChip, s.notes));
        await tester.pump();
        expect(find.text('a place'), findsNothing);
        expect(find.text('my note'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('a record swiped away from Saved can be taken back', (tester) async {
      await pump(tester, UiLanguage.english, const SavedPage(), records: (sync) {
        sync.create(BnhKind.bookmark, {'filename': 'g.xml', 'sku': 'X', 'title': 'a place'});
      });
      expect(find.text('a place'), findsOneWidget);
      await tester.drag(find.text('a place'), const Offset(-600, 0));
      await tester.pumpAndSettle();
      expect(find.text('a place'), findsNothing);
      expect(find.text(S.en.savedRemoved), findsOneWidget);
      await tester.tap(find.text(S.en.undo));
      await tester.pumpAndSettle();
      expect(find.text('a place'), findsOneWidget);
      expect(sync.visible.single.fields['is_active'], '1');
      expect(tester.takeException(), isNull);
    });

    // The iOS app's pages, drawn as Flutter draws them there (the native
    // views themselves stay out: no Liquid Glass in a test).
    for (final (language, s) in [(UiLanguage.english, S.en), (UiLanguage.hebrew, S.he), (UiLanguage.yiddish, S.yi)]) {
      testWidgets('iOS in ${s.code}: Saved filters by a segmented control', (tester) async {
        await pump(tester, language, const SavedPage(), records: (sync) {
          sync.create(BnhKind.note, {'filename': 'f.xml', 'sku': 'X', 'title': 'a', 'text': 'my note'});
          sync.create(BnhKind.bookmark, {'filename': 'g.xml', 'sku': 'X', 'title': 'a place'});
        });
        expect(find.byType(ChoiceChip), findsNothing);
        expect(find.byType(CupertinoSlidingSegmentedControl<int>), findsOneWidget);
        await tester.tap(find.descendant(of: find.byType(CupertinoSlidingSegmentedControl<int>), matching: find.byIcon(recordIcon(BnhKind.note))));
        await tester.pumpAndSettle();
        expect(find.text('a place'), findsNothing);
        expect(find.text('my note'), findsOneWidget);
        // The last note swiped away: the filter goes back to all.
        await tester.drag(find.text('my note'), Offset(direction(tester, find.text('my note')) == TextDirection.rtl ? 600 : -600, 0));
        await tester.pumpAndSettle();
        expect(find.text('a place'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

      testWidgets('iOS in ${s.code}: a setting is chosen from the pull-down menu', (tester) async {
        await pump(tester, language, const SettingsPage());
        await tester.tap(find.text(s.theme));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.byType(AlertDialog), findsNothing);
        expect(find.byIcon(Icons.check_rounded), findsOneWidget);
        expect(tester.takeException(), isNull);
      }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

      testWidgets('Android in ${s.code}: a setting is chosen in a dialog', (tester) async {
        await pump(tester, language, const SettingsPage());
        await tester.tap(find.text(s.theme));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(find.text(s.theme), findsNWidgets(2));
        expect(tester.takeException(), isNull);
      }, variant: TargetPlatformVariant.only(TargetPlatform.android));

      testWidgets('Today in ${s.code} leads with where the reader left off', (tester) async {
        await pump(tester, language, const HomePage(), library: (l) => l.notePlace(const Place(sku: 'X', file: 'f.xml'), title: 'Berachos 12b', book: 'Talmud'));
        expect(find.text('Berachos 12b'), findsOneWidget);
        expect(find.text(s.continueReading), findsOneWidget);
        final card = tester.getRect(find.text('Berachos 12b'));
        final heading = tester.getRect(find.text(s.dailyLearning));
        expect(card.top, lessThan(heading.top));
        expect(tester.takeException(), isNull);
        // The book's cover, given up on with no session to ask by.
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 21));
      });
    }

    testWidgets('English stays left to right', (tester) async {
      await pump(tester, UiLanguage.english, const SettingsPage());
      expect(find.text('Theme'), findsOneWidget);
      expect(direction(tester, find.text('Settings')), TextDirection.ltr);
      await pump(tester, UiLanguage.english, const HomePage());
      expect(find.text('Daily learning'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
