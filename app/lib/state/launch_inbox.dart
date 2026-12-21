import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Taps on the home-screen widget: which reading (or Today) it opened.
///
/// The same shape as ShareInbox, over MainActivity's `openscroll/launch`
/// channel: the activity holds the link that launched it until asked
/// ([listen] takes it), and hands over each later tap while the app is open.
/// The links are core/reminders.dart's (learnLink, todayLink). Reminder taps
/// arrive through the notifications plugin instead (ReminderService).
class LaunchInbox {
  LaunchInbox._();

  static const _channel = MethodChannel('openscroll/launch');

  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<void> listen(void Function(String link) onLink) async {
    if (!supported) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'open' && call.arguments is String) onLink(call.arguments as String);
    });
    try {
      final first = await _channel.invokeMethod<String>('take');
      if (first != null && first.isNotEmpty) onLink(first);
    } on MissingPluginException {
      // Under test, or an embedding without the channel.
    } on PlatformException {
      // As above.
    }
  }

  static void stop() {
    if (supported) _channel.setMethodCallHandler(null);
  }
}
