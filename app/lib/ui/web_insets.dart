import 'package:material_ui/material_ui.dart';

import 'web_insets_native.dart' if (dart.library.js_interop) 'web_insets_web.dart' as platform;

/// Gives the web build the device's safe area.
///
/// A phone's home-screen web app is laid out to the screen's edges
/// (`viewport-fit=cover` in web/index.html) but Flutter's web engine reports
/// no padding for the home indicator or the notch, so every `SafeArea` and
/// the navigation bar sat on top of them. The page measures
/// `env(safe-area-inset-*)` and this widget folds it into the MediaQuery,
/// taking the larger of the two per side so an engine that does start
/// reporting insets is not padded twice. Native builds pass straight through.
class WebInsets extends StatefulWidget {
  const WebInsets({super.key, required this.child});
  final Widget child;

  @override
  State<WebInsets> createState() => _WebInsetsState();
}

class _WebInsetsState extends State<WebInsets> {
  EdgeInsets _insets = platform.safeAreaInsets();
  void Function()? _unlisten;

  @override
  void initState() {
    super.initState();
    // Rotating the phone moves the notch from the top to a side.
    _unlisten = platform.onResize(() {
      final next = platform.safeAreaInsets();
      if (next != _insets && mounted) setState(() => _insets = next);
    });
  }

  @override
  void dispose() {
    _unlisten?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_insets == EdgeInsets.zero) return widget.child;
    final media = MediaQuery.of(context);
    EdgeInsets widen(EdgeInsets e) => EdgeInsets.fromLTRB(
          e.left > _insets.left ? e.left : _insets.left,
          e.top > _insets.top ? e.top : _insets.top,
          e.right > _insets.right ? e.right : _insets.right,
          e.bottom > _insets.bottom ? e.bottom : _insets.bottom,
        );
    return MediaQuery(
      data: media.copyWith(padding: widen(media.padding), viewPadding: widen(media.viewPadding)),
      child: widget.child,
    );
  }
}
