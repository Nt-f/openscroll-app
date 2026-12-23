import 'dart:io';

import 'package:cupertino_native_better/cupertino_native_better.dart' show CNButton, CNTabBar, PlatformVersion, ThemeHelper;
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoSwitch;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openscroll/app.dart' show localizationsDelegates, supportedLocales;
import 'package:openscroll/core/catalog.dart';
import 'package:openscroll/core/daily_learning.dart';
import 'package:openscroll/core/storage.dart';
import 'package:openscroll/state/downloads.dart';
import 'package:openscroll/state/session.dart';
import 'package:openscroll/state/settings.dart';
import 'package:openscroll/ui/native_chrome.dart';
import 'package:openscroll/ui/shell.dart';
import 'package:openscroll/ui/theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The native views themselves cannot draw in a test (they are UIKit); what
/// is tested is which chrome each platform gets and how it is wired: the
/// tabs, the selection, the router, the language, the theme handed over.
void main() {
  late Settings settings;
  late Session session;
  late Directory dir;

  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('native_chrome_test');
    Hive.init(dir.path);
  });
  tearDownAll(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  setUp(() {
    NativeChrome.debugLiquidGlass = null;
    // On a Mac host the package would find macOS 26 and try real views.
    PlatformVersion.debugForceFallbacks = true;
  });
  tearDown(() {
    PlatformVersion.reset();
    NativeChrome.debugLiquidGlass = null;
    debugDefaultTargetPlatformOverride = null;
  });

  Future<GoRouter> pumpShell(WidgetTester tester, {String at = '/', Locale? locale, Brightness brightness = Brightness.light}) async {
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      settings = Settings(prefs);
      session = Session(prefs: prefs, settings: settings, store: await ContentStore.open(null), catalog: Catalog(const []), learning: await LearningTable.load());
    });
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Widget page(String name) => Center(child: Text(name));
    final router = GoRouter(
      initialLocation: at,
      routes: [
        ShellRoute(
          builder: (context, state, child) => AppShell(location: state.uri.path, child: child),
          routes: [
            GoRoute(path: '/', builder: (c, s) => page('today')),
            GoRoute(path: '/library', builder: (c, s) => page('library')),
            GoRoute(path: '/saved', builder: (c, s) => page('saved')),
            GoRoute(path: '/settings', builder: (c, s) => page('settings')),
            GoRoute(path: '/stats', builder: (c, s) => page('stats')),
          ],
        ),
      ],
    );
    final theme = buildTheme(brightness == Brightness.dark ? Paper.night : Paper.light(0), brightness);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: settings),
          ChangeNotifierProvider.value(value: session),
          ChangeNotifierProvider(create: (_) => Downloads(session)),
        ],
        child: MaterialApp.router(theme: theme, locale: locale, localizationsDelegates: localizationsDelegates, supportedLocales: supportedLocales, routerConfig: router),
      ),
    );
    await tester.pump();
    return router;
  }

  group('Material elsewhere', () {
    for (final platform in [TargetPlatform.android, TargetPlatform.linux, TargetPlatform.macOS]) {
      testWidgets('${platform.name}: the Material navigation bar, unchanged', (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        // Even told the device has glass: only the iOS app takes it.
        NativeChrome.debugLiquidGlass = true;
        await pumpShell(tester);
        expect(find.byType(NavigationBar), findsOneWidget);
        expect(find.byType(CNTabBar), findsNothing);
        expect(tester.widget<Scaffold>(find.byType(Scaffold).first).extendBody, isFalse);
        debugDefaultTargetPlatformOverride = null;
      });
    }

    testWidgets('iOS before 26 keeps Material', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      // No override: the package's own check, which a test host fails.
      await pumpShell(tester);
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byType(CNTabBar), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('the Settings switch turns the native chrome off', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      NativeChrome.debugLiquidGlass = true;
      await pumpShell(tester);
      expect(find.byType(CNTabBar), findsOneWidget);
      settings.update((s) => s.nativeChrome = false);
      await tester.pump();
      expect(find.byType(CNTabBar), findsNothing);
      expect(find.byType(NavigationBar), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('iOS 26', () {
    testWidgets('the native tab bar: tabs, symbols, selection and the router', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      NativeChrome.debugLiquidGlass = true;
      final router = await pumpShell(tester, at: '/library');
      expect(find.byType(NavigationBar), findsNothing);
      var bar = tester.widget<CNTabBar>(find.byType(CNTabBar));
      expect(bar.items.map((i) => i.label), ['Today', 'Library', 'Saved', 'Settings']);
      expect(bar.items.map((i) => i.icon?.name), ['sun.max.fill', 'book.fill', 'bookmark.fill', 'gearshape.fill']);
      // Sized by iOS, never the package's own 24 points.
      expect(bar.items.map((i) => i.icon?.size), everyElement(0));
      expect(bar.currentIndex, 1);
      expect(bar.textDirection, TextDirection.ltr);
      // The tabs' pages scroll under the floating bar.
      expect(tester.widget<Scaffold>(find.byType(Scaffold).first).extendBody, isTrue);

      // A tap goes through the router, and the bar follows it.
      bar.onTap(2);
      await tester.pump();
      expect(router.routerDelegate.currentConfiguration.uri.path, '/saved');
      bar = tester.widget<CNTabBar>(find.byType(CNTabBar));
      expect(bar.currentIndex, 2);

      // Re-tapping the tab shown stays put.
      bar.onTap(2);
      await tester.pump();
      expect(router.routerDelegate.currentConfiguration.uri.path, '/saved');

      // Settings is the tab beside Saved.
      bar.onTap(3);
      await tester.pump();
      expect(router.routerDelegate.currentConfiguration.uri.path, '/settings');
      expect(tester.widget<CNTabBar>(find.byType(CNTabBar)).currentIndex, 3);

      // A page pushed within the shell keeps the last tab lit, and its
      // content above the bar.
      router.go('/stats');
      await tester.pump();
      expect(tester.widget<CNTabBar>(find.byType(CNTabBar)).currentIndex, 0);
      expect(tester.widget<Scaffold>(find.byType(Scaffold).first).extendBody, isFalse);

      // The lit tab, tapped there, goes back to its root.
      tester.widget<CNTabBar>(find.byType(CNTabBar)).onTap(0);
      await tester.pump();
      expect(router.routerDelegate.currentConfiguration.uri.path, '/');
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('Hebrew: the labels translated, the bar right to left', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      NativeChrome.debugLiquidGlass = true;
      await pumpShell(tester, locale: const Locale('he'));
      final bar = tester.widget<CNTabBar>(find.byType(CNTabBar));
      expect(bar.textDirection, TextDirection.rtl);
      expect(bar.items.first.label, isNot('Today'));
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets("the app's dark theme reaches the native views on a light device", (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      NativeChrome.debugLiquidGlass = true;
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      await pumpShell(tester, brightness: Brightness.dark);
      final context = tester.element(find.byType(CNTabBar));
      expect(ThemeHelper.isDark(context), isTrue);
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('controls', () {
    Future<void> pump(WidgetTester tester, Widget child) async {
      await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        settings = Settings(await SharedPreferences.getInstance());
      });
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: settings,
          child: MaterialApp(
            theme: buildTheme(Paper.light(0), Brightness.light),
            home: Scaffold(
              appBar: AppBar(leading: ChromeBackButton(onPressed: () {})),
              body: Center(child: child),
            ),
          ),
        ),
      );
    }

    testWidgets('Android: Material switch and back arrow', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await pump(tester, AdaptiveSwitch(value: true, onChanged: (_) {}));
      expect(find.byType(CupertinoSwitch), findsNothing);
      expect(find.byType(BackButton), findsOneWidget);
      expect(find.byType(CNButton), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets("iOS app: iOS's switch, and back on glass", (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      NativeChrome.debugLiquidGlass = true;
      var value = true;
      await pump(tester, AdaptiveSwitch(value: value, onChanged: (v) => value = v));
      expect(find.byType(CupertinoSwitch), findsOneWidget);
      expect(find.byType(BackButton), findsNothing);
      expect(find.byType(CNButton), findsOneWidget);
      await tester.tap(find.byType(CupertinoSwitch));
      await tester.pump();
      expect(value, isFalse);
      debugDefaultTargetPlatformOverride = null;
    });

    test('the reader bar is glass only while shown and off the traditional page', () {
      expect(readerBarGlass(native: true, chromeVisible: true, onDafPage: false), isTrue);
      expect(readerBarGlass(native: true, chromeVisible: true, onDafPage: true), isFalse);
      expect(readerBarGlass(native: true, chromeVisible: false, onDafPage: false), isFalse);
      expect(readerBarGlass(native: false, chromeVisible: true, onDafPage: false), isFalse);
    });

    test('which pages scroll under the tab bar', () {
      for (final p in ['/', '/library', '/saved', '/settings', '/downloads']) {
        expect(scrollsUnderTabBar(p), isTrue, reason: p);
      }
      for (final p in ['/library/talmud-bavli', '/schedules/x', '/stats', '/chazarah']) {
        expect(scrollsUnderTabBar(p), isFalse, reason: p);
      }
    });
  });
}
