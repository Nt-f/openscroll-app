import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api.dart';
import '../core/catalog.dart';
import '../core/daily_learning.dart';
import '../core/free_texts.dart' show isFreeFile;
import '../core/storage.dart';
import '../core/transport.dart';
import 'settings.dart';

enum SessionState { connecting, ready, offline, failed }

/// The app's long-lived services and the ArtScroll session.
///
/// Registration happens once per launch, in the background: everything
/// already downloaded reads without it, so nothing waits on it unless it has
/// to fetch.
class Session extends ChangeNotifier {
  Session({
    required SharedPreferences prefs,
    required this.settings,
    required this.store,
    required this.catalog,
    required this.learning,
  }) : _prefs = prefs {
    var id = prefs.getString(_deviceKey) ?? '';
    if (id.isEmpty) {
      id = newDeviceId();
      prefs.setString(_deviceKey, id);
    }
    deviceId = id;
    linked = prefs.getBool(_linkedKey) ?? false;
    _build();
    _applyStorageSettings();
    settings.addListener(_applyStorageSettings);
  }

  /// The store lives in core/ and knows nothing of Settings: it is told.
  void _applyStorageSettings() {
    final limit = settings.readingLimitMb * 1024 * 1024;
    final tighter = limit > 0 && (store.readingLimit == 0 || limit < store.readingLimit);
    store
      ..keepReading = settings.keepReading
      ..readingLimit = limit;
    catalog.showFree = settings.fetchSefaria;
    if (tighter) store.evict();
  }

  static const _deviceKey = 'openscroll.device-id';
  static const _linkedKey = 'openscroll.account-linked';

  final SharedPreferences _prefs;
  final Settings settings;
  final ContentStore store;
  final Catalog catalog;
  final LearningTable learning;

  late String deviceId;
  late ArtScrollApi api;
  SessionState state = SessionState.connecting;
  /// The server's own message when it refused us; empty when it could not
  /// be reached at all (state offline, see [needsProxy]).
  String error = '';

  /// Offline because the web build has no proxy address set.
  bool needsProxy = false;

  /// Whether this device is linked to an artscroll.com account, as last seen.
  bool linked = false;

  Completer<void> _ready = Completer<void>();

  void _build() {
    api = ArtScrollApi(deviceId, Transport(proxyBase: settings.proxyBase));
  }

  /// Registers this device. Safe to call again — after the network returns,
  /// or after the proxy address changes.
  Future<void> connect() async {
    if (_ready.isCompleted) _ready = Completer<void>();
    state = SessionState.connecting;
    error = '';
    notifyListeners();
    try {
      await api.registerDevice();
      state = SessionState.ready;
      store.offline = false;
      _retries = 0;
      _retry?.cancel();
    } on ArtScrollApiError catch (e) {
      state = SessionState.failed;
      error = e.apiError;
    } catch (e) {
      state = SessionState.offline;
      store.offline = true;
      // Worded by the interface (see unreachable in l10n/strings.dart).
      error = '';
      // An empty proxy address is right when the site serves its own proxy
      // (the Cloudflare deployment does); only say a proxy is missing when
      // the site has none: its /healthz answers 404, rather than nothing.
      needsProxy = Transport.isWeb && settings.proxyBase.isEmpty && await _siteHasNoProxy();
      debugPrint('OpenScroll: starting without a session ($e)');
      _retryLater();
    }
    if (!_ready.isCompleted) _ready.complete();
    notifyListeners();
  }

  Timer? _retry;
  int _retries = 0;

  /// While unreachable, tries again on its own: 5 s, 10 s, 20 s … up to a
  /// minute apart, so a dropped connection heals without a tap.
  void _retryLater() {
    _retry?.cancel();
    final seconds = (5 * (1 << _retries.clamp(0, 4))).clamp(5, 60);
    _retries++;
    _retry = Timer(Duration(seconds: seconds), () {
      if (state == SessionState.offline) connect();
    });
  }

  Future<bool> _siteHasNoProxy() async {
    try {
      final r = await http.get(Uri.base.resolve('/healthz')).timeout(const Duration(seconds: 5));
      return r.statusCode == 404;
    } catch (_) {
      return false; // no answer at all: offline, not misconfigured
    }
  }

  /// Waits (briefly) for registration before a fetch that needs the token.
  Future<void> ready() => _ready.future.timeout(const Duration(seconds: 20), onTimeout: () {});

  void reconfigure() {
    api.transport.close();
    _build();
    connect();
  }

  /// Forgets this device entirely: a new id, a new registration.
  Future<void> resetDevice() async {
    await api.logout();
    deviceId = newDeviceId();
    await _prefs.setString(_deviceKey, deviceId);
    setLinked(false);
    reconfigure();
  }

  void setLinked(bool value) {
    final changed = value != linked;
    linked = value;
    _prefs.setBool(_linkedKey, value);
    if (changed) onAccountChanged?.call();
    notifyListeners();
  }

  /// Heard whenever the account this device reads for changes: linked,
  /// unlinked, or linked to another. What was learned of the last one's
  /// library (LibraryState.access) is not true of this one.
  VoidCallback? onAccountChanged;

  /// A link made while already linked (another account, or the same one
  /// again): [setLinked] sees no change, so it is said here.
  void accountChanged() => onAccountChanged?.call();

  /// Fetches the reader is waiting on right now. Background work (see
  /// state/prefetch.dart) goes to the store directly and holds back while
  /// this is above zero, so it never slows a page being opened.
  int _foreground = 0;
  bool get busy => _foreground > 0;

  Future<T> _inForeground<T>(Future<T> Function() work) async {
    _foreground++;
    try {
      return await work();
    } finally {
      _foreground--;
    }
  }

  Future<String> contents(String sku) => _inForeground(() async {
        if (!isFreeSku(sku)) await ready();
        return store.contentsJson(api, sku);
      });

  Future<Uint8List> file(String name) => _inForeground(() async {
        if (!isFreeFile(name) && !await store.has(name)) await ready();
        return store.file(api, name);
      });
}
