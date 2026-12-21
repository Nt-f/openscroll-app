import 'package:material_ui/material_ui.dart';

/// Native platforms report their safe area to Flutter themselves.
EdgeInsets safeAreaInsets() => EdgeInsets.zero;

void Function() onResize(void Function() listener) => () {};
