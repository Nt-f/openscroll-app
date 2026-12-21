import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Text shared to OpenScroll from another app's share sheet — how a link
/// from the ArtScroll app, an email or a chat reaches us without our
/// claiming ArtScroll's links (core/links.dart).
///
/// Android only, through MainActivity's `openscroll/share` channel: the
/// activity holds what launched it until asked ([take]), and hands over
/// whatever is shared while the app is already open ([listen]). iOS would
/// need a share extension, a target of its own; the web has no share
/// target. Both paste instead.
class ShareInbox {
  ShareInbox._();

  static const _channel = MethodChannel('openscroll/share');

  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Calls [onText] with the text that launched the app, if any, and with
  /// each later share.
  static Future<void> listen(void Function(String text) onText) async {
    if (!supported) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'shared' && call.arguments is String) onText(call.arguments as String);
    });
    try {
      final first = await _channel.invokeMethod<String>('take');
      if (first != null && first.isNotEmpty) onText(first);
    } on MissingPluginException {
      // Under test, or an embedding without the channel: nothing shared.
    } on PlatformException {
      // As above.
    }
  }

  static void stop() {
    if (supported) _channel.setMethodCallHandler(null);
  }
}
