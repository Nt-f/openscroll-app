import Flutter
import Foundation

/// Links that open the app, handed to Dart (lib/state/launch_inbox.dart): held
/// until it asks for the one that launched it, and passed on as they come
/// after that. From the widgets, from App Intents, and from anywhere else as
/// openscroll:// or https://openscroll.ink/app. What they may open is decided
/// in Dart (lib/core/app_links.dart), as any app can send one.
@MainActor
final class LinkInbox {
  static let shared = LinkInbox()
  private var channel: FlutterMethodChannel?
  private var pending: String?
  private var asked = false

  func attach(_ messenger: FlutterBinaryMessenger) {
    asked = false
    let channel = FlutterMethodChannel(name: "openscroll/launch", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self, call.method == "take" else { return result(FlutterMethodNotImplemented) }
      self.asked = true
      result(self.pending)
      self.pending = nil
    }
    self.channel = channel
  }

  func open(_ link: String) {
    if asked, let channel { channel.invokeMethod("open", arguments: link) } else { pending = link }
  }

  func open(_ url: URL?) {
    guard let url, url.scheme == "openscroll" || (url.scheme == "https" && url.host == "openscroll.ink") else { return }
    open(url.absoluteString)
  }
}
