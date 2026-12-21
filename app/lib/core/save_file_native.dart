import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'save_file.dart';

Future<SaveOutcome> saveFile(String name, String mimeType, Uint8List bytes, {Rect? origin}) async {
  if (Platform.isAndroid || Platform.isIOS) {
    try {
      return await _share(name, mimeType, bytes, origin);
    } catch (e) {
      // No share sheet to be had: saving still gets the file to the person.
      debugPrint('[save] share failed, saving instead: $e');
    }
  }
  return SaveOutcome(SaveKind.saved, await _save(name, bytes));
}

/// A phone cannot open a bare file path from another app (Android forbids
/// file:// across apps), but the share sheet hands the file itself to the
/// app picked — a calendar imports an .ics from there.
Future<SaveOutcome> _share(String name, String mimeType, Uint8List bytes, Rect? origin) async {
  // Shared from a file of its own name, so the receiving app sees
  // "Daf Yomi.ics" rather than a generated one.
  final dir = await getTemporaryDirectory();
  final file = File('${dir.path}${Platform.pathSeparator}$name');
  await file.writeAsBytes(bytes, flush: true);
  final result = await SharePlus.instance.share(ShareParams(
    files: [XFile(file.path, mimeType: mimeType, name: name)],
    sharePositionOrigin: origin,
  ));
  return SaveOutcome(result.status == ShareResultStatus.dismissed ? SaveKind.dismissed : SaveKind.shared);
}

Future<String> _save(String name, Uint8List bytes) async {
  Directory? dir;
  try {
    dir = await getDownloadsDirectory();
  } catch (_) {
    // Not every platform has one (iOS); the documents folder does instead.
  }
  dir ??= await getApplicationDocumentsDirectory();
  // Not guaranteed to exist: a fresh install may have no Downloads folder.
  await dir.create(recursive: true);
  final file = File('${dir.path}${Platform.pathSeparator}$name');
  await file.writeAsBytes(bytes, flush: true);
  // A desktop opens the file in the default calendar.
  if (Platform.isLinux || Platform.isMacOS || Platform.isWindows) {
    try {
      await launchUrl(Uri.file(file.path));
    } catch (_) {}
  }
  return file.path;
}
