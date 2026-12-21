import 'dart:convert';
import 'dart:io' show File;
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The key the downloaded books are encrypted with on this device
/// (ContentStore), 32 random bytes made once per install.
///
/// Where it is kept decides what the encryption is worth:
/// - **Android:** in the app's preferences, wrapped by a key in the Android
///   Keystore that never leaves it (hardware-backed where the phone has the
///   hardware). Copied off the phone, the books and the wrapped key are of
///   no use. (MainActivity.kt, channel `openscroll/keystore`.)
/// - **iPhone and iPad:** in the Keychain, this device only, after its first
///   unlock. (AppDelegate.swift, the same channel.)
/// - **Desktop and the Kindle:** a key file in the app's own support
///   directory. The books are not readable as files, but whoever can read
///   that directory can read the key.
/// - **Web:** in the site's local storage, beside the books in IndexedDB:
///   they are not stored as plain text, and no more than that.
///
/// Null when the keystore could not be reached: the store then reads what it
/// can and writes unencrypted, rather than making a key that would be lost
/// with the one the keystore keeps.
abstract final class ContentKey {
  static const _channel = MethodChannel('openscroll/keystore');
  static const _prefsKey = 'openscroll.contentKey.v1';
  static const _fileName = 'content.key';

  static Future<Uint8List?> load(SharedPreferences prefs, {String? directory}) async {
    try {
      if (kIsWeb) return await _fromPrefs(prefs);
      switch (defaultTargetPlatform) {
        case TargetPlatform.android || TargetPlatform.iOS:
          final encoded = await _channel.invokeMethod<String>('contentKey');
          final key = encoded == null ? null : base64Decode(encoded);
          return key != null && key.length == 32 ? key : null;
        default:
          return directory == null ? await _fromPrefs(prefs) : await _fromFile('$directory/$_fileName');
      }
    } catch (e) {
      debugPrint('OpenScroll: content key unavailable ($e)');
      return null;
    }
  }

  static Uint8List _random() {
    final r = Random.secure();
    return Uint8List.fromList(List.generate(32, (_) => r.nextInt(256)));
  }

  static Future<Uint8List> _fromPrefs(SharedPreferences prefs) async {
    final held = prefs.getString(_prefsKey);
    if (held != null) {
      final key = base64Decode(held);
      if (key.length == 32) return key;
    }
    final key = _random();
    await prefs.setString(_prefsKey, base64Encode(key));
    return key;
  }

  static Future<Uint8List> _fromFile(String path) async {
    final file = File(path);
    if (await file.exists()) {
      final key = await file.readAsBytes();
      if (key.length == 32) return key;
    }
    final key = _random();
    await file.writeAsBytes(key, flush: true);
    return key;
  }
}
