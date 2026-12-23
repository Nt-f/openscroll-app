import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoLocalizations, GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart' show GlobalWidgetsLocalizations;
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'eink/eink.dart';
import 'eink/eink_scroll.dart';
import 'eink/eink_theme.dart';
import 'eink/keyboard_view.dart';
import 'eink/status_bar.dart';
import 'core/app_links.dart';
import 'core/links.dart' show LinkTarget;
import 'core/reminders.dart' show learnLink;
import 'l10n/strings.dart';
import 'state/launch_inbox.dart';
import 'state/library.dart';
import 'state/menu_commands.dart';
import 'state/session.dart';
import 'state/settings.dart';
import 'state/share_inbox.dart';
import 'ui/print/print_page.dart';
import 'ui/web_insets.dart';
import 'state/today_feed.dart';
import 'ui/book_page.dart';
import 'ui/category_page.dart';
import 'ui/chazarah.dart';
import 'ui/downloads_page.dart';
import 'ui/home_page.dart';
import 'ui/learn_pages.dart';
import 'ui/library_page.dart';
import 'ui/native_chrome.dart';
import 'ui/open_learning.dart';
import 'ui/open_link.dart';
import 'ui/reader/reader_page.dart';
import 'ui/saved_page.dart';
import 'ui/schedule_pages.dart';
import 'ui/settings_page.dart';
import 'ui/shell.dart';
import 'ui/stats_page.dart';
import 'ui/theme.dart';

final _rootKey = GlobalKey<NavigatorState>();

/// The app's messenger, for what arrives from outside any page (a link
/// shared to the app).
final _messengerKey = GlobalKey<ScaffoldMessengerState>();

final router = GoRouter(
  navigatorKey: _rootKey,
  initialLocation: '/',
  // Native glass (iOS) steps aside for sheets and pages that come over it
  // (ui/native_chrome.dart); on e-ink, a full refresh as each page comes or
  // goes (no-op elsewhere). The shell's navigator needs observers of its own.
  observers: [NativeChrome.observer(), EinkRouteObserver()],
  routes: [
    ShellRoute(
      observers: [NativeChrome.observer(), EinkRouteObserver()],
      builder: (context, state, child) => AppShell(location: state.uri.path, child: child),
      routes: [
        GoRoute(path: '/', pageBuilder: (c, s) => const NoTransitionPage(child: HomePage())),
        GoRoute(
          path: '/library',
          pageBuilder: (c, s) => NoTransitionPage(child: LibraryPage(query: s.uri.queryParameters['q'])),
          routes: [
            GoRoute(
              path: ':cat',
              builder: (c, s) => CategoryPage(categoryId: s.pathParameters['cat']!),
              routes: [
                GoRoute(
                  path: ':book',
                  builder: (c, s) => BookPage(categoryId: s.pathParameters['cat']!, slug: s.pathParameters['book']!),
                ),
              ],
            ),
          ],
        ),
        GoRoute(path: '/saved', pageBuilder: (c, s) => const NoTransitionPage(child: SavedPage())),
        // A tab; opened from elsewhere (the reader, the menu bar) it is pushed
        // and has a way back.
        GoRoute(path: '/settings', pageBuilder: (c, s) => const NoTransitionPage(child: _Pushed(onlyWhenPushed: true, child: SettingsPage()))),
        // An ordinary page within the shell, reached from the Library rather
        // than the navigation bar: a way back, and the bar stays.
        GoRoute(path: '/downloads', builder: (c, s) => const _Pushed(child: DownloadsPage())),
        // The reader's own learning schedules.
        GoRoute(path: '/schedules/new', builder: (c, s) => const ScheduleEditorPage()),
        GoRoute(path: '/schedules/:id', builder: (c, s) => ScheduleDetailPage(id: s.pathParameters['id']!)),
        GoRoute(path: '/schedules/:id/edit', builder: (c, s) => ScheduleEditorPage(id: s.pathParameters['id'])),
        // Chazarah plans and learning stats.
        GoRoute(path: '/chazarah', builder: (c, s) => const ChazarahPlansPage()),
        GoRoute(path: '/stats', builder: (c, s) => const StatsPage()),
        // Printing the learning for Shabbos and Yom Tov, and a year's schedule.
        GoRoute(path: '/print', builder: (c, s) => const PrintPage()),
      ],
    ),
    // Links by name (core/app_links.dart), as the web reader is given them;
    // the installed apps read the same ones as they arrive.
    GoRoute(path: '/today', redirect: (c, s) => '/'),
    GoRoute(path: '/search', redirect: (c, s) => _pageOf(s.uri)),
    GoRoute(path: '/continue', redirect: (c, s) => c.read<LibraryState>().recents.firstOrNull?.place.route ?? '/'),
    for (final path in ['/learn', '/daf', '/daf/:tractate', '/daf/:tractate/:daf']) GoRoute(path: path, builder: (c, s) => _LinkPage('$webHome#${s.uri}')),
    // Learn mode's own pages, over everything, as the reader is.
    GoRoute(path: '/learn/calibrate', parentNavigatorKey: _rootKey, builder: (c, s) => const CalibrationPage()),
    GoRoute(path: '/learn/review', parentNavigatorKey: _rootKey, builder: (c, s) => const ReviewPage()),
    GoRoute(
      path: '/read/:sku',
      parentNavigatorKey: _rootKey,
      pageBuilder: (context, state) {
        final q = state.uri.queryParameters;
        return MaterialPage(
          key: ValueKey(state.uri.toString()),
          child: ReaderPage(
            key: ValueKey('${state.pathParameters['sku']}|${q['file']}|${q['at']}|${q['learn']}'),
            sku: state.pathParameters['sku']!,
            file: q['file'],
            anchor: q['at'],
            cat: q['cat'],
            learn: q['learn'],
            learnLabel: q['label'],
            until: q['until'],
          ),
        );
      },
    ),
  ],
);

String _pageOf(Uri uri) => switch (parseAppLink('$webHome#$uri')) { PageLink(:final route) => route, _ => '/' };

/// A link that takes some finding (which volume holds the daf): opened over
/// Today, in place of this.
class _LinkPage extends StatefulWidget {
  const _LinkPage(this.link);
  final String link;

  @override
  State<_LinkPage> createState() => _LinkPageState();
}

class _LinkPageState extends State<_LinkPage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final app = context.findAncestorStateOfType<_OpenScrollAppState>();
      router.go('/');
      app?._openLink(widget.link);
    });
  }

  @override
  Widget build(BuildContext context) => const Scaffold();
}

class OpenScrollApp extends StatefulWidget {
  const OpenScrollApp({super.key});

  @override
  State<OpenScrollApp> createState() => _OpenScrollAppState();
}

class _OpenScrollAppState extends State<OpenScrollApp> {
  @override
  void initState() {
    super.initState();
    // After the first frame, so a link that launched the app opens over
    // the library rather than racing the router to its first page.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ShareInbox.listen(_openShared);
      // A widget, a shortcut, Siri or an assistant, one of OpenScroll's own
      // links from anywhere; and a tap on a reminder.
      LaunchInbox.listen(_openLink);
      // Settings… in the menu bar (macOS, iPadOS).
      MenuCommands.listen(onSettings: _openSettings);
      final reminders = context.read<TodayFeed>().reminders;
      reminders.onOpen = _openLearning;
      reminders.launchLink().then((link) => link == null ? null : _openLearning(link));
    });
  }

  @override
  void dispose() {
    ShareInbox.stop();
    LaunchInbox.stop();
    MenuCommands.stop();
    super.dispose();
  }

  void _openSettings() {
    if (!mounted || router.state.uri.path == '/settings') return;
    router.push('/settings');
  }

  /// Opens one of OpenScroll's own links (core/app_links.dart). One that is
  /// not, or that names nothing here, leaves the app as it was.
  void _openLink(String link) {
    switch (parseAppLink(link)) {
      case PageLink(:final route):
        _show(route);
      case ContinueLink():
        _show(context.read<LibraryState>().recents.firstOrNull?.place.route ?? '/');
      case final DafLink daf:
        _openDaf(daf);
      case LearnLink(:final calendar, :final day):
        _openLearning(learnLink(calendar, day));
      case null:
        break;
    }
  }

  /// A tab is gone to; anything else is opened over what is there, with the
  /// way back, unless it is what is there.
  void _show(String route) {
    if (!mounted || router.state.uri.toString() == route) return;
    const tabs = {'/', '/library', '/saved', '/settings'};
    tabs.contains(Uri.parse(route).path) ? router.go(route) : router.push(route);
  }

  Future<void> _openDaf(DafLink daf) async {
    if (!mounted) return;
    final settings = context.read<Settings>();
    await openTarget(
      LinkTarget(file: daf.file),
      session: context.read<Session>(),
      settings: settings,
      library: context.read<LibraryState>(),
      router: router,
      messenger: _messengerKey.currentState,
      t: S.forSetting(settings.uiLanguage),
    );
  }

  void _openLearning(String link) {
    final navigator = _rootKey.currentContext;
    if (!mounted || navigator == null) return;
    openLearningLink(navigator, link);
  }

  void _openShared(String text) {
    if (!mounted) return;
    final settings = context.read<Settings>();
    openArtScrollLink(
      text,
      session: context.read<Session>(),
      settings: settings,
      library: context.read<LibraryState>(),
      router: router,
      messenger: _messengerKey.currentState,
      t: S.forSetting(settings.uiLanguage),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<Settings>();
    Eink.turns.every = settings.einkRefreshEvery;
    if (Eink.enabled) {
      // One look: black on white, whatever the theme says.
      final eink = buildEinkTheme();
      return MaterialApp.router(
        title: 'OpenScroll',
        debugShowCheckedModeBanner: false,
        theme: eink,
        darkTheme: eink,
        themeMode: ThemeMode.light,
        themeAnimationDuration: Duration.zero,
        scrollBehavior: const EinkScrollBehavior(),
        routerConfig: router,
        scaffoldMessengerKey: _messengerKey,
        locale: localeFor(settings.uiLanguage),
        supportedLocales: supportedLocales,
        localizationsDelegates: localizationsDelegates,
        // Motion off everywhere that asks, and the keyboard over every route.
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          // The device status bar (and its quick settings) over every route:
          // on the Kindle the stock one is gone while the app runs.
          child: EinkStatusHost(child: EinkKeyboardHost(child: child ?? const SizedBox.shrink())),
        ),
      );
    }
    final highlight = Color(settings.highlightColor);
    final custom = settings.theme == AppTheme.custom ? customTheme(settings) : null;
    final light = custom ?? buildTheme(Paper.light(settings.warmth).withHighlight(highlight), Brightness.light);
    final dark = custom ?? buildTheme(Paper.night.withHighlight(highlight), Brightness.dark);
    return MaterialApp.router(
      title: 'OpenScroll',
      debugShowCheckedModeBanner: false,
      theme: light,
      darkTheme: dark,
      themeMode: switch (settings.theme) {
        AppTheme.system => ThemeMode.system,
        AppTheme.light => ThemeMode.light,
        AppTheme.dark => ThemeMode.dark,
        // One palette either way; its brightness is the page's own.
        AppTheme.custom => custom!.brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
      },
      routerConfig: router,
      scaffoldMessengerKey: _messengerKey,
      locale: localeFor(settings.uiLanguage),
      supportedLocales: supportedLocales,
      localizationsDelegates: localizationsDelegates,
      builder: (context, child) => WebInsets(child: child ?? const SizedBox.shrink()),
    );
  }
}

/// The interface's language as a locale; null follows the device.
Locale? localeFor(UiLanguage language) => switch (language) {
      UiLanguage.system => null,
      UiLanguage.english => const Locale('en'),
      UiLanguage.hebrew => const Locale('he'),
      UiLanguage.yiddish => const Locale('yi'),
    };

/// A device in any other language gets English, the first.
const supportedLocales = [Locale('en'), Locale('he'), Locale('yi')];

/// Yiddish has no Material, Cupertino or Widgets localization of its own: it
/// borrows Hebrew's, which also turns the whole chrome right to left, while
/// our own words (l10n/strings.dart) are Yiddish.
const localizationsDelegates = <LocalizationsDelegate<Object>>[
  _AsHebrew<MaterialLocalizations>(GlobalMaterialLocalizations.delegate),
  _AsHebrew<CupertinoLocalizations>(GlobalCupertinoLocalizations.delegate),
  _AsHebrew<WidgetsLocalizations>(GlobalWidgetsLocalizations.delegate),
  GlobalMaterialLocalizations.delegate,
  GlobalCupertinoLocalizations.delegate,
  GlobalWidgetsLocalizations.delegate,
];

/// Answers for Yiddish with the Hebrew localizations of [inner].
class _AsHebrew<T> extends LocalizationsDelegate<T> {
  const _AsHebrew(this.inner);
  final LocalizationsDelegate<T> inner;

  @override
  bool isSupported(Locale locale) => locale.languageCode == 'yi';

  @override
  Future<T> load(Locale locale) => inner.load(const Locale('he'));

  @override
  bool shouldReload(_AsHebrew<T> old) => false;
}

/// A page pushed over the shell: the page's own heading, and a back button.
class _Pushed extends StatelessWidget {
  const _Pushed({required this.child, this.onlyWhenPushed = false});
  final Widget child;

  /// A tab's page: the back bar only when something was pushed under it.
  final bool onlyWhenPushed;

  @override
  Widget build(BuildContext context) => onlyWhenPushed && !context.canPop() ? child : Scaffold(
        appBar: AppBar(
          toolbarHeight: 48,
          leading: ChromeBackButton(onPressed: () => context.canPop() ? context.pop() : context.go('/library')),
        ),
        body: child,
      );
}
