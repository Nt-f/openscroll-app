import 'dart:math';

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

/// Fires a burst of confetti on an overlay.
class ConfettiController extends ChangeNotifier {
  bool _big = false;

  void burst({bool big = false}) {
    _big = big;
    notifyListeners();
  }
}

/// The web reader's palette: gold, ember, blue, green, violet, rose.
const _colors = [
  Color(0xFFF5C542), Color(0xFFE0653A), Color(0xFF3A86E0), Color(0xFF4CAF7D), Color(0xFFB06AE0), Color(0xFFE05A8A),
];

class _Piece {
  _Piece(Random r, Size size, int index)
      : x = index.isEven ? size.width * 0.08 : size.width * 0.92,
        y = size.height * 0.95,
        vx = (index.isEven ? 1 : -1) * (4 + r.nextDouble() * 5) + (r.nextDouble() - 0.5) * 0.9 * 3,
        vy = -(11 + r.nextDouble() * 7),
        rotation = r.nextDouble() * pi,
        spin = (r.nextDouble() - 0.5) * 0.32,
        width = 6 + r.nextDouble() * 6,
        height = 3 + r.nextDouble() * 5,
        color = _colors[index % _colors.length];

  double x, y, vx, vy, rotation;
  final double spin, width, height;
  final Color color;
}

/// A short confetti burst, ported from the web reader's `confetti.ts`: two
/// fountains from the lower corners arcing towards the middle, moving in
/// pixels per 60 Hz frame scaled by the real frame time, so it runs at the
/// same speed on a 120 Hz phone as on a 60 Hz laptop. Skipped when the
/// system asks for less motion.
class ConfettiOverlay extends StatefulWidget {
  const ConfettiOverlay({super.key, required this.controller});
  final ConfettiController controller;

  @override
  State<ConfettiOverlay> createState() => _ConfettiOverlayState();
}

class _ConfettiOverlayState extends State<ConfettiOverlay> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_step);
  final _pieces = <_Piece>[];
  final _random = Random();
  Size _size = Size.zero;
  Duration _previous = Duration.zero;
  Duration _duration = const Duration(milliseconds: 2600);
  double _remaining = 0;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_fire);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_fire);
    _ticker.dispose();
    super.dispose();
  }

  void _fire() {
    if (_size == Size.zero || MediaQuery.disableAnimationsOf(context)) return;
    final big = widget.controller._big;
    final count = big ? 260 : 140;
    _duration = Duration(milliseconds: big ? 3400 : 2600);
    _pieces
      ..clear()
      ..addAll(List.generate(count, (i) => _Piece(_random, _size, i)));
    _previous = Duration.zero;
    _remaining = 1;
    if (_ticker.isActive) _ticker.stop();
    _ticker.start();
  }

  void _step(Duration elapsed) {
    _remaining = 1 - elapsed.inMicroseconds / _duration.inMicroseconds;
    if (_remaining <= 0) {
      _ticker.stop();
      setState(_pieces.clear);
      return;
    }
    // Frames of 60 Hz this tick stands for; clamped so a stalled frame does
    // not throw everything off the screen.
    final dt = ((elapsed - _previous).inMicroseconds / 16667).clamp(0.2, 3.5);
    _previous = elapsed;
    final drag = pow(0.995, dt).toDouble();
    for (final p in _pieces) {
      p.vy += 0.32 * dt; // gravity
      p.vx *= drag;
      p.x += p.vx * dt;
      p.y += p.vy * dt;
      p.rotation += p.spin * dt;
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        _size = box.biggest;
        if (_pieces.isEmpty) return const SizedBox.expand();
        return CustomPaint(size: box.biggest, painter: _ConfettiPainter(_pieces, min(1, _remaining * 2.5)));
      });
}

class _ConfettiPainter extends CustomPainter {
  _ConfettiPainter(this.pieces, this.alpha);
  final List<_Piece> pieces;
  final double alpha;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    for (final p in pieces) {
      paint.color = p.color.withValues(alpha: alpha);
      canvas.save();
      canvas.translate(p.x, p.y);
      canvas.rotate(p.rotation);
      canvas.drawRect(Rect.fromCenter(center: Offset.zero, width: p.width, height: p.height), paint);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_ConfettiPainter old) => true;
}
