import Flutter
import Security
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Reminders (flutter_local_notifications): shown while the app is open,
    // and their taps reach Dart, only with the app as the centre's delegate.
    UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    // The key the downloaded books are encrypted with (lib/core/content_key.dart).
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "OpenScrollKeystore") {
      let channel = FlutterMethodChannel(name: "openscroll/keystore", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { call, result in
        guard call.method == "contentKey" else {
          result(FlutterMethodNotImplemented)
          return
        }
        do {
          result(try ContentKeychain.key())
        } catch {
          result(FlutterError(code: "keystore", message: "\(error)", details: nil))
        }
      }
    }
    // Links that open the app (lib/state/launch_inbox.dart).
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "OpenScrollLinks") {
      LinkInbox.shared.attach(registrar.messenger())
    }
    // Siri learns today's programmes by name.
    if #available(iOS 16.4, *) { OpenScrollShortcuts.updateAppShortcutParameters() }
    // Menu bar commands to Dart (lib/state/menu_commands.dart).
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "OpenScrollMenu") {
      menuChannel = FlutterMethodChannel(name: "openscroll/menu", binaryMessenger: registrar.messenger())
    }
  }

  private var menuChannel: FlutterMethodChannel?

  /// Settings… (⌘,) in the app menu of iPadOS's menu bar, and in the
  /// keyboard shortcuts list.
  override func buildMenu(with builder: UIMenuBuilder) {
    super.buildMenu(with: builder)
    guard builder.system == .main else { return }
    let settings = UIKeyCommand(
      title: "Settings…", action: #selector(openSettings(_:)), input: ",", modifierFlags: .command)
    let group = UIMenu(options: .displayInline, children: [settings])
    if builder.menu(for: .preferences) != nil {
      builder.insertChild(group, atStartOfMenu: .preferences)
    } else {
      builder.insertChild(group, atStartOfMenu: .application)
    }
  }

  @objc func openSettings(_ sender: Any?) {
    menuChannel?.invokeMethod("settings", arguments: nil)
  }
}

/// The books' key: 32 random bytes made once, in the Keychain, on this device
/// only and only once it has been unlocked since starting. A Keychain that
/// cannot be read (locked since a restart) is an error, never a new key: a
/// new one would make every stored book unreadable for good.
enum ContentKeychain {
  static let service = "com.openscroll.content"
  static let account = "content-key"

  static func key() throws -> String {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne,
    ]
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecSuccess, let data = item as? Data, data.count == 32 {
      return data.base64EncodedString()
    }
    guard status == errSecItemNotFound else {
      throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
    }
    var bytes = [UInt8](repeating: 0, count: 32)
    let made = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
    guard made == errSecSuccess else {
      throw NSError(domain: NSOSStatusErrorDomain, code: Int(made))
    }
    let data = Data(bytes)
    let add: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
      kSecValueData as String: data,
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    ]
    let added = SecItemAdd(add as CFDictionary, nil)
    guard added == errSecSuccess else {
      throw NSError(domain: NSOSStatusErrorDomain, code: Int(added))
    }
    return data.base64EncodedString()
  }
}
