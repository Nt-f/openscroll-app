import 'dart:js_interop';

import 'package:material_ui/material_ui.dart';

@JS('document.getElementById')
external JSObject? _byId(JSString id);

@JS('window.getComputedStyle')
external _Style _computedStyle(JSObject element);

@JS('window.addEventListener')
external void _addListener(JSString type, JSFunction listener);

@JS('window.removeEventListener')
external void _removeListener(JSString type, JSFunction listener);

extension type _Style(JSObject _) implements JSObject {
  external JSString get paddingTop;
  external JSString get paddingRight;
  external JSString get paddingBottom;
  external JSString get paddingLeft;
}

/// The padding of the hidden #safe-area element in web/index.html, which is
/// the device's `env(safe-area-inset-*)`; CSS pixels are Flutter's logical
/// pixels on the web.
EdgeInsets safeAreaInsets() {
  try {
    final element = _byId('safe-area'.toJS);
    if (element == null) return EdgeInsets.zero;
    final style = _computedStyle(element);
    double px(JSString v) => double.tryParse(v.toDart.replaceAll('px', '').trim()) ?? 0;
    return EdgeInsets.fromLTRB(px(style.paddingLeft), px(style.paddingTop), px(style.paddingRight), px(style.paddingBottom));
  } catch (_) {
    return EdgeInsets.zero;
  }
}

void Function() onResize(void Function() listener) {
  final js = ((JSAny _) => listener()).toJS;
  _addListener('resize'.toJS, js);
  return () => _removeListener('resize'.toJS, js);
}
