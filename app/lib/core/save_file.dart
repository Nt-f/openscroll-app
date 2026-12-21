import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'save_file_native.dart' if (dart.library.js_interop) 'save_file_web.dart' as platform;

/// What became of a file handed over by [saveFile].
enum SaveKind {
  /// Written to [SaveOutcome.path].
  saved,

  /// Taken by the browser as a download; where it went is the browser's.
  downloaded,

  /// Handed to the share sheet, and something was picked.
  shared,

  /// The share sheet was closed without picking anything.
  dismissed,
}

class SaveOutcome {
  const SaveOutcome(this.kind, [this.path]);
  final SaveKind kind;
  final String? path;
}

/// Hands a generated file to the person: a download on the web; on a phone,
/// the share sheet, so the calendar (or whatever app they pick) takes it
/// directly; on the desktop, a file in Downloads, opened so the system
/// passes it to the calendar.
///
/// A phone falls back to saving when the share sheet cannot be shown.
/// [origin] is where an iPad's share popover points from.
Future<SaveOutcome> saveFile(String name, String mimeType, Uint8List bytes, {Rect? origin}) =>
    platform.saveFile(name, mimeType, bytes, origin: origin);
