import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Commands from the system menu bar: on macOS the app menu's Settings…
/// (⌘,), and the same item in iPadOS's menu bar. The native side
/// (macos/Runner/AppDelegate.swift, ios/Runner/AppDelegate.swift) calls
/// `settings` over `openscroll/menu`.
class MenuCommands {
  MenuCommands._();

  static const _channel = MethodChannel('openscroll/menu');

  static bool get supported =>
      !kIsWeb && (defaultTargetPlatform == TargetPlatform.macOS || defaultTargetPlatform == TargetPlatform.iOS);

  static void listen({required VoidCallback onSettings}) {
    if (!supported) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'settings') onSettings();
    });
  }

  static void stop() {
    if (supported) _channel.setMethodCallHandler(null);
  }
}
