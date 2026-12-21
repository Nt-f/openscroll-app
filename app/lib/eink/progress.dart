import 'package:material_ui/material_ui.dart';

import 'eink.dart';

/// A circular progress indicator, except on e-ink, where one that spins
/// is a refresh every frame: there a waiting one is a still hourglass, and
/// one with a value is drawn still (it changes only when the value does).
class Busy extends StatelessWidget {
  const Busy({super.key, this.value, this.strokeWidth, this.color});

  final double? value;
  final double? strokeWidth;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    if (!Eink.still(context)) return CircularProgressIndicator(value: value, strokeWidth: strokeWidth, color: color);
    if (value != null) return CircularProgressIndicator(value: value, strokeWidth: strokeWidth ?? 3, color: color ?? Colors.black);
    return LayoutBuilder(
      builder: (context, box) {
        final size = box.hasBoundedWidth && box.maxWidth < 36 ? box.maxWidth : 28.0;
        return Center(
          child: Icon(
            Icons.hourglass_empty,
            size: size,
            color: color ?? IconTheme.of(context).color,
            semanticLabel: MaterialLocalizations.of(context).refreshIndicatorSemanticLabel,
          ),
        );
      },
    );
  }
}

/// A linear progress indicator; on e-ink a waiting one is a still dotted
/// rule rather than a sliding bar.
class BusyBar extends StatelessWidget {
  const BusyBar({super.key, this.value, this.minHeight, this.color, this.backgroundColor, this.borderRadius});

  final double? value;
  final double? minHeight;
  final Color? color;
  final Color? backgroundColor;
  final BorderRadius? borderRadius;

  @override
  Widget build(BuildContext context) {
    final still = Eink.still(context);
    if (!still || value != null) {
      return LinearProgressIndicator(
        value: value,
        minHeight: minHeight,
        color: still ? Colors.black : color,
        backgroundColor: still ? const Color(0xFFDDDDDD) : backgroundColor,
        borderRadius: borderRadius,
      );
    }
    return SizedBox(
      height: minHeight ?? 4,
      width: double.infinity,
      child: const CustomPaint(painter: _Dots()),
    );
  }
}

class _Dots extends CustomPainter {
  const _Dots();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = Colors.black;
    final r = (size.height / 2).clamp(1.0, 3.0);
    for (var x = r; x < size.width; x += r * 5) {
      canvas.drawCircle(Offset(x, size.height / 2), r, paint);
    }
  }

  @override
  bool shouldRepaint(_Dots old) => false;
}
