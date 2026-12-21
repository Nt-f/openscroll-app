import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    MenuChannel.shared = FlutterMethodChannel(
      name: "openscroll/menu", binaryMessenger: flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }
}

/// Menu bar commands to Dart (lib/state/menu_commands.dart).
enum MenuChannel {
  static var shared: FlutterMethodChannel?
}
