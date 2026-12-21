import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'keyboard.dart';

/// E-ink mode: a Kindle (or any black-and-white, slow-refresh panel).
///
/// On when the launcher sets `OPENSCROLL_EINK=1`, or when the reader asked
/// for it in Settings (applied at the next start). Resolved once, in main(),
/// before anything is built: the theme, the router's transitions, the
/// keyboard and the cursor all read it as a constant.
///
/// The embedder is told two things over `openscroll/eink` (JSON codec,
/// fire-and-forget): `refresh {full: true}` asks for a flashing refresh that
/// clears ghosting, and `mode {fast: bool}` picks the fast waveform while
/// typing or dragging. Platforms without the channel ignore both.
abstract final class Eink {
  static bool _enabled = false;

  /// Whether the app is drawing for e-ink.
  static bool get enabled => _enabled;

  /// The launcher asked for e-ink (the Kindle, or a desktop preview of it).
  static bool get fromEnvironment {
    if (kIsWeb) return false;
    try {
      return Platform.environment['OPENSCROLL_EINK'] == '1';
    } catch (_) {
      return false;
    }
  }

  /// Turns e-ink mode on or off for this run. [refreshEvery] is how many
  /// page turns pass between full refreshes (0: never).
  static void init({required bool enabled, int refreshEvery = 6}) {
    _enabled = enabled;
    turns.every = refreshEvery;
    // A blinking cursor is a panel refresh every half second. The flag is
    // read at run time (not in an assert), so it holds in release too.
    EditableText.debugDeterministicCursor = enabled;
    if (enabled) {
      TextInput.setInputControl(EinkKeyboard.instance);
      EinkKeyboard.registered = true;
    } else if (EinkKeyboard.registered) {
      TextInput.restorePlatformInputControl();
      EinkKeyboard.registered = false;
    }
  }

  @visibleForTesting
  static set debugEnabled(bool value) => _enabled = value;

  static const channel = MethodChannel('openscroll/eink', JSONMethodCodec());

  /// Calls made to the embedder, newest last; for tests.
  @visibleForTesting
  static final List<(String, Object?)> debugCalls = [];

  static Future<void> _invoke(String method, Object? args) async {
    if (!_enabled) return;
    debugCalls.add((method, args));
    if (debugCalls.length > 50) debugCalls.removeAt(0);
    try {
      await channel.invokeMethod<void>(method, args);
    } on MissingPluginException {
      // Not a Kindle, or an embedder without the channel yet.
    } on PlatformException catch (e) {
      debugPrint('OpenScroll: eink $method failed ($e)');
    }
  }

  static Timer? _refreshTimer;

  /// Asks for a full (flashing) refresh now.
  static void fullRefresh() {
    _refreshTimer?.cancel();
    _refreshTimer = null;
    turns.reset();
    _invoke('refresh', const {'full': true});
  }

  /// Asks for a full refresh once the frame now being built is out, and
  /// a moment more, so the flash clears the new screen rather than the old
  /// one, and a push and pop in quick succession flash once.
  static void scheduleFullRefresh() {
    if (!_enabled) return;
    _refreshTimer?.cancel();
    _refreshTimer = null;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _refreshTimer?.cancel();
      _refreshTimer = Timer(const Duration(milliseconds: 120), fullRefresh);
    });
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  static bool? _fast;

  /// Fast, low-quality waveform on (typing, dragging) or off.
  static void fast(bool on) {
    if (!_enabled || _fast == on) return;
    _fast = on;
    _invoke('mode', {'fast': on});
  }

  /// Counts page turns; every [PageTurnCounter.every]th asks for a full
  /// refresh.
  static final turns = PageTurnCounter(onRefresh: fullRefresh);

  /// One page turn, for the full-refresh rule.
  static void pageTurned() {
    if (_enabled) turns.turn();
  }

  /// Whether motion should be left out here: e-ink, or the platform's own
  /// reduce-motion setting.
  static bool still(BuildContext context) => _enabled || (MediaQuery.maybeDisableAnimationsOf(context) ?? false);

  /// [d], or nothing when motion is left out.
  static Duration duration(BuildContext context, Duration d) => still(context) ? Duration.zero : d;
}

/// Counts page turns and fires [onRefresh] on every [every]th.
class PageTurnCounter {
  PageTurnCounter({this.every = 6, required this.onRefresh});

  /// Turns between full refreshes; 0 or less never refreshes.
  int every;
  final VoidCallback onRefresh;
  int _count = 0;

  int get count => _count;

  /// One turn. True when it brought on a refresh.
  bool turn() {
    if (every <= 0) return false;
    _count++;
    if (_count >= every) {
      _count = 0;
      onRefresh();
      return true;
    }
    return false;
  }

  /// A full refresh happened some other way: start counting again.
  void reset() => _count = 0;
}

/// Asks for a full refresh whenever a route comes or goes. One per
/// navigator: the root and each shell.
class EinkRouteObserver extends NavigatorObserver {
  void _changed() => Eink.scheduleFullRefresh();

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => _changed();

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _changed();

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => _changed();

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) => _changed();
}
