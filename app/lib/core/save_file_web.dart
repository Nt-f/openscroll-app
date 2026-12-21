import 'dart:js_interop';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'save_file.dart';

// Just the few browser calls a download needs, declared here: the app does
// not depend on package:web.
@JS('document')
external _Document get _document;

extension type _Document._(JSObject _) implements JSObject {
  external _Anchor createElement(String tag);
  external _Element get body;
}

extension type _Element._(JSObject _) implements JSObject {
  external void append(JSObject node);
}

extension type _Anchor._(JSObject _) implements JSObject {
  external set href(String value);
  external set download(String value);
  external void click();
  external void remove();
}

@JS('Blob')
extension type _Blob._(JSObject _) implements JSObject {
  external factory _Blob(JSArray<JSAny> parts, _BlobOptions options);
}

extension type _BlobOptions._(JSObject _) implements JSObject {
  external factory _BlobOptions({String type});
}

@JS('URL.createObjectURL')
external String _createObjectUrl(_Blob blob);

@JS('URL.revokeObjectURL')
external void _revokeObjectUrl(String url);

Future<SaveOutcome> saveFile(String name, String mimeType, Uint8List bytes, {Rect? origin}) async {
  final url = _createObjectUrl(_Blob([bytes.toJS].toJS, _BlobOptions(type: mimeType)));
  final a = _document.createElement('a')
    ..href = url
    ..download = name;
  _document.body.append(a);
  a.click();
  a.remove();
  // After the click has been handled: revoking at once can cancel it.
  Future<void>.delayed(const Duration(seconds: 2), () => _revokeObjectUrl(url));
  return const SaveOutcome(SaveKind.downloaded);
}
