import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  /// The app menu's Settings… (⌘,): the Flutter side opens its settings page
  /// (lib/state/menu_commands.dart).
  @IBAction func openSettings(_ sender: Any?) {
    mainFlutterWindow?.makeKeyAndOrderFront(nil)
    MenuChannel.shared?.invokeMethod("settings", arguments: nil)
  }
}
