import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'core/catalog.dart';
import 'core/content_key.dart';
import 'core/daily_learning.dart';
import 'core/storage.dart';
import 'core/together_webrtc.dart';
import 'core/learn_client.dart';
import 'eink/eink.dart';
import 'eink/kindle_update.dart';
import 'state/downloads.dart';
import 'state/learn.dart';
import 'state/learning_log.dart';
import 'state/library.dart';
import 'state/prefetch.dart';
import 'state/schedules.dart';
import 'state/search.dart';
import 'state/ownership.dart';
import 'state/session.dart';
import 'state/settings.dart';
import 'state/sync.dart';
import 'state/today_feed.dart';
import 'state/together.dart';
import 'state/app_update.dart';
import 'state/updates.dart';
import 'ui/splash.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Just the preferences first: they are quick, and they say which paper the
  // splash should be drawn on.
  final prefs = await SharedPreferences.getInstance();
  final settings = Settings(prefs);
  Eink.init(enabled: Eink.fromEnvironment || (!kIsWeb && settings.einkPreferred), refreshEvery: settings.einkRefreshEvery);
  final app = _start(prefs, settings);

  // On the web, index.html's own splash covers the whole wait and is taken
  // down on Flutter's first frame, so that frame should be the app itself.
  if (kIsWeb) {
    runApp(await app);
    return;
  }
  runApp(BootSplash(settings: settings, app: app));
}

/// Opens everything the app reads from, and returns the app.
Future<Widget> _start(SharedPreferences prefs, Settings settings) async {
  final directory = kIsWeb ? null : (await getApplicationSupportDirectory()).path;
  // The books are encrypted at rest with this device's key (core/content_key.dart).
  final key = await ContentKey.load(prefs, directory: directory);
  // Debug builds only: which key (a fingerprint, never the key), so a run
  // on a device shows it is the same one from launch to launch.
  if (kDebugMode) debugPrint('OpenScroll: content key ${key == null ? 'none' : sha256.convert(key).toString().substring(0, 8)}');
  final results = await Future.wait([
    ContentStore.open(directory, key: key),
    Catalog.load(),
    LearningTable.load(),
    loadLearnBands(),
  ]);

  final session = Session(
    prefs: prefs,
    settings: settings,
    store: results[0] as ContentStore,
    catalog: results[1] as Catalog,
    learning: results[2] as LearningTable,
  );
  // In the background: what is downloaded reads without it.
  session.connect();

  final library = LibraryState(prefs);
  // What the account holds by subscription, and until when (see
  // state/ownership.dart).
  final ownership = Ownership(prefs);
  // The Kindle build's own updates (eink/kindle_update.dart): only under the
  // Kindle launcher.
  final kindleUpdate = KindleUpdate.fromEnvironment();
  if (kindleUpdate != null) {
    await kindleUpdate.load();
    kindleUpdate.start();
  }
  // And the desktop's and Android's, for a copy from the site.
  final appUpdate = await AppUpdate.fromEnvironment();
  appUpdate?.start();
  final ownershipDriver = OwnershipDriver(ownership: ownership, session: session);
  session.onAccountChanged = () {
    library.forgetAccess();
    ownership.forget();
    ownershipDriver.checkNow();
  };
  // Bookmarks, notes, highlights and ribbons: on the device always, synced
  // with the account once one is linked.
  final sync = SyncStore(prefs, deviceId: () => session.deviceId)..migrateLegacy(library.legacyBookmarks);
  final syncDriver = SyncDriver(store: sync, session: session);
  final schedules = ScheduleStore(prefs);
  // Chazarah and stats hear every tick, to know the day it was really made.
  final log = LearningLog(prefs);
  library.onDone = log.noteDone;
  final downloads = Downloads(session, library: library, prefs: prefs)..restore();
  final prefetcher = Prefetcher(prefs: prefs, session: session, settings: settings, library: library, schedules: schedules, downloads: downloads)
    ..start();
  // Checks downloaded volumes for updates, once a day, quietly.
  final updates = Updates(prefs: prefs, session: session, settings: settings, downloads: downloads)..start();
  // The home-screen widget and the reminders, kept in step with Today.
  final feed = TodayFeed(settings: settings, session: session, library: library, schedules: schedules, log: log)..start();

  // Learn mode: progress (local first, synced when linked) and the shared
  // analyses, both through the deployment's /learn endpoints.
  LearnClient? learnClientCache;
  LearnClient learnClient() {
    final base = settings.learnBase(web: kIsWeb);
    if (learnClientCache?.base != base) {
      learnClientCache?.close();
      learnClientCache = LearnClient(base: base);
    }
    return learnClientCache!;
  }

  final learn = LearnStore(settings: settings, bands: results[3] as Map<String, int>);
  await learn.load();
  final learnAnalyses = LearnAnalyses(store: results[0] as ContentStore, client: learnClient);
  final learnSync = LearnSyncDriver(store: learn, session: session, settings: settings, client: learnClient);

  return MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: learn),
      ChangeNotifierProvider.value(value: learnAnalyses),
      Provider.value(value: learnSync),
      ChangeNotifierProvider.value(value: settings),
      ChangeNotifierProvider.value(value: session),
      ChangeNotifierProvider.value(value: library),
      ChangeNotifierProvider.value(value: ownership),
      ChangeNotifierProvider<KindleUpdate?>.value(value: kindleUpdate),
      ChangeNotifierProvider<AppUpdate?>.value(value: appUpdate),
      Provider.value(value: ownershipDriver),
      ChangeNotifierProvider.value(value: sync),
      Provider.value(value: syncDriver),
      ChangeNotifierProvider.value(value: schedules),
      ChangeNotifierProvider.value(value: log),
      ChangeNotifierProvider.value(value: downloads),
      ChangeNotifierProvider.value(value: prefetcher),
      ChangeNotifierProvider.value(value: updates),
      Provider.value(value: feed),
      ChangeNotifierProvider(create: (_) => SearchState(session)),
      // Learn together: app-wide, as a session outlives any one reader page.
      ChangeNotifierProvider(create: (_) => TogetherSession(settings: settings, connector: const WebRtcConnector())),
    ],
    child: const OpenScrollApp(),
  );
}
