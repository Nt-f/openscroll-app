import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'read_along_marks.dart';

/// One printed line (or word) tinted.
@immutable
class DafInk {
  const DafInk(this.box, this.color, this.radius);

  /// The line's box in the coordinate map: from well above the letters (the
  /// leading over the line) down to their foot. Measured on the printed
  /// pages, the ink fills only its lower two thirds, and that is what is
  /// tinted; a tap has the whole box.
  final Rect box;
  final Color color;
  final double radius;

  Rect get letters => Rect.fromLTRB(box.left, box.top + box.height * 0.36, box.right, box.bottom);

  @override
  bool operator ==(Object other) => other is DafInk && other.box == box && other.color == color && other.radius == radius;
  @override
  int get hashCode => Object.hash(box, color, radius);
}

/// Everything tinted on a daf's page, in one painting.
class DafInkPainter extends CustomPainter {
  const DafInkPainter(this.ink);
  final List<DafInk> ink;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    for (final i in ink) {
      canvas.drawRRect(RRect.fromRectAndRadius(i.letters, Radius.circular(i.radius)), paint..color = i.color);
    }
  }

  @override
  bool shouldRepaint(DafInkPainter old) => !listEquals(old.ink, ink);

  @override
  bool hitTest(Offset position) => false;
}

/// Hears the taps of a daf's page and answers for whatever is printed there:
/// the first of [targets] the tap falls in. A tap on none of them is let
/// through. While reading along, every tap is the reading's instead.
class DafTaps extends StatelessWidget {
  const DafTaps({super.key, required this.targets, required this.onReadAlong, required this.child});
  final List<(Rect, VoidCallback)> targets;
  final void Function(Offset at) onReadAlong;
  final Widget child;

  VoidCallback? _at(Offset p) {
    for (final (rect, tap) in targets) {
      if (rect.contains(p)) return tap;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
        excludeFromSemantics: true,
        onTapUp: (d) {
          if (readAlongActive.value) {
            onReadAlong(d.localPosition);
          } else {
            _at(d.localPosition)?.call();
          }
        },
        child: _HitWhere(test: (p) => _at(p) != null, child: child),
      );
}

/// Takes pointers only where [test] says there is something to take.
class _HitWhere extends SingleChildRenderObjectWidget {
  const _HitWhere({required this.test, super.child});
  final bool Function(Offset) test;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderHitWhere(test);
  @override
  void updateRenderObject(BuildContext context, _RenderHitWhere renderObject) => renderObject.test = test;
}

class _RenderHitWhere extends RenderProxyBox {
  _RenderHitWhere(this.test);
  bool Function(Offset) test;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!size.contains(position) || !test(position)) return false;
    result.add(BoxHitTestEntry(this, position));
    return true;
  }
}

/// [builder], while something (a screen reader, a test) wants semantics.
class WithSemantics extends StatefulWidget {
  const WithSemantics({super.key, required this.builder});
  final WidgetBuilder builder;

  @override
  State<WithSemantics> createState() => _WithSemanticsState();
}

class _WithSemanticsState extends State<WithSemantics> {
  void _changed() => setState(() {});

  @override
  void initState() {
    super.initState();
    SemanticsBinding.instance.addSemanticsEnabledListener(_changed);
  }

  @override
  void dispose() {
    SemanticsBinding.instance.removeSemanticsEnabledListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SemanticsBinding.instance.semanticsEnabled ? widget.builder(context) : const SizedBox.shrink();
}
