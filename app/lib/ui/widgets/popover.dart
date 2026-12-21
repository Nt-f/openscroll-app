import 'package:material_ui/material_ui.dart';

import '../../eink/eink.dart';
import '../theme.dart';

/// The global rectangle of a widget, for anchoring a popover to it.
Rect? rectOf(BuildContext context) {
  final box = context.findRenderObject();
  if (box is! RenderBox || !box.hasSize) return null;
  return box.localToGlobal(Offset.zero) & box.size;
}

/// Opens [builder] in a card that drops from [anchor] (the button that asked
/// for it), instead of a drawer sliding up from the bottom of the screen.
///
/// The card sits below the anchor when there is room and above it otherwise,
/// is kept inside the screen with a margin, scrolls when its content is taller
/// than [maxHeightFactor] of the screen, and closes on a tap outside it or
/// Escape. With no anchor it opens centred near the top.
Future<T?> showPopover<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  Rect? anchor,
  double width = 420,
  double maxHeightFactor = 0.78,
}) {
  return Navigator.of(context).push<T>(
    PageRouteBuilder<T>(
      opaque: false,
      barrierDismissible: true,
      barrierColor: Eink.enabled ? Colors.transparent : Colors.black.withValues(alpha: 0.12),
      barrierLabel: 'Close',
      transitionDuration: Eink.duration(context, const Duration(milliseconds: 170)),
      reverseTransitionDuration: Eink.duration(context, const Duration(milliseconds: 120)),
      pageBuilder: (context, _, _) => _Popover(anchor: anchor, width: width, maxHeightFactor: maxHeightFactor, child: Builder(builder: builder)),
      transitionsBuilder: (context, animation, _, child) {
        final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeIn);
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(scale: Tween(begin: 0.96, end: 1.0).animate(curved), alignment: Alignment.topCenter, child: child),
        );
      },
    ),
  );
}

class _Popover extends StatelessWidget {
  const _Popover({required this.anchor, required this.width, required this.maxHeightFactor, required this.child});
  final Rect? anchor;
  final double width;
  final double maxHeightFactor;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final media = MediaQuery.of(context);
    final screen = media.size;
    const margin = 10.0;
    final w = (screen.width - margin * 2).clamp(0.0, width);
    final maxH = screen.height * maxHeightFactor;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () => Navigator.of(context).maybePop(),
      child: CustomSingleChildLayout(
        // Above an on-screen keyboard, as a Scaffold's body is.
        delegate: _PopoverLayout(
          anchor: anchor,
          width: w,
          maxHeight: maxH,
          padding: media.padding.copyWith(bottom: media.padding.bottom > media.viewInsets.bottom ? media.padding.bottom : media.viewInsets.bottom),
          margin: margin,
        ),
        child: GestureDetector(
          onTap: () {}, // taps inside the card stay inside
          child: Material(
            color: paper.panel,
            elevation: Eink.enabled ? 0 : 10,
            shadowColor: Colors.black.withValues(alpha: 0.35),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: Eink.enabled ? BorderSide(color: paper.fg, width: 2) : BorderSide.none,
            ),
            clipBehavior: Clip.antiAlias,
            child: child,
          ),
        ),
      ),
    );
  }
}

class _PopoverLayout extends SingleChildLayoutDelegate {
  _PopoverLayout({required this.anchor, required this.width, required this.maxHeight, required this.padding, required this.margin});
  final Rect? anchor;
  final double width, maxHeight, margin;
  final EdgeInsets padding;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final room = constraints.maxHeight - padding.vertical - margin * 2;
    return BoxConstraints(minWidth: width, maxWidth: width, maxHeight: maxHeight.clamp(0, room));
  }

  @override
  Offset getPositionForChild(Size size, Size child) {
    final a = anchor;
    final top = padding.top + margin;
    final bottom = size.height - padding.bottom - margin;
    if (a == null) return Offset((size.width - child.width) / 2, top + 48);
    // Line the card up under the anchor, kept on screen.
    final x = (a.center.dx - child.width / 2).clamp(margin, size.width - child.width - margin);
    final below = a.bottom + 6;
    final y = below + child.height <= bottom ? below : (a.top - 6 - child.height).clamp(top, bottom - child.height);
    return Offset(x, y);
  }

  @override
  bool shouldRelayout(_PopoverLayout old) => old.anchor != anchor || old.width != width || old.maxHeight != maxHeight || old.padding != padding;
}

/// Hands a scroll controller to content that used to be given one by a
/// draggable bottom sheet, so it can live in a popover instead.
class PopoverScroll extends StatefulWidget {
  const PopoverScroll({super.key, required this.builder});
  final Widget Function(BuildContext context, ScrollController controller) builder;

  @override
  State<PopoverScroll> createState() => _PopoverScrollState();
}

class _PopoverScrollState extends State<PopoverScroll> {
  final _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _controller);
}
