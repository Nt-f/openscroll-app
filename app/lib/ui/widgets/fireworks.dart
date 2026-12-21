import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

/// A fireworks display, ported from the web reader's `fireworks.ts`.
///
/// Confetti marks a day's learning; this marks a mesechta, which is hundreds
/// of those, so it is a proper display: shells that climb and arrest at the
/// top of their arc, six burst shapes, a building pace and a finale.
/// Everything moves in pixels per 60 Hz frame scaled by the real frame time.

/// Hue, saturation and lightness of each shell colour; white comes last and
/// is drawn from a shorter hat than the rest.
const _palette = <(double, double, double)>[
  (45, 100, 62), // gold
  (8, 100, 63), // ember
  (210, 100, 68), // blue
  (145, 90, 60), // green
  (280, 95, 72), // violet
  (185, 95, 66), // teal
  (330, 95, 72), // rose
  (42, 30, 96), // warm white — a magnesium shell, not a grey one
];

enum _Style { peony, chrysanthemum, ring, willow, palm, crackle }

class _Spark {
  _Spark({
    required this.x,
    required this.y,
    required this.vx,
    required this.vy,
    required this.hue,
    required this.saturation,
    required this.lightness,
    this.life = 64,
    this.size = 2.1,
    this.drag = 0.965,
    this.gravity = 0.055,
    this.twinkle = 0,
  });
  double x, y, vx, vy, age = 0;
  final double hue, saturation, lightness, life, size, drag, gravity, twinkle;
}

class _Shell {
  _Shell({required this.x, required this.y, required this.vx, required this.vy, required this.target, required this.hue, required this.style, required this.power, required this.count});
  double x, y, vx, vy;
  final double target, hue, power;
  final _Style style;
  final int count;
}

class _Flash {
  _Flash(this.x, this.y, this.hue, this.radius);
  final double x, y, hue, radius;
  double age = 0;
}

const _shellGravity = 0.14;

/// How much of a frame's travel each spark is drawn as. Longer than the web
/// version's 1.35: there the canvas keeps a fading trail between frames,
/// here every frame is drawn fresh, so the streak carries the trail itself.
const _tail = 3.2;

class FireworksView extends StatefulWidget {
  const FireworksView({super.key, this.duration = const Duration(seconds: 12), this.onDone});
  final Duration duration;
  final VoidCallback? onDone;

  @override
  State<FireworksView> createState() => _FireworksViewState();
}

class _FireworksViewState extends State<FireworksView> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_step);
  final _random = Random();
  final _sparks = <_Spark>[];
  final _shells = <_Shell>[];
  final _flashes = <_Flash>[];
  Size _size = Size.zero;
  Duration _previous = Duration.zero;
  double _nextLaunch = 120;
  double _dt = 1;
  bool _done = false;

  double get _width => _size.width;
  double get _height => _size.height;
  double get _intensity => _width < 520 ? 0.72 : 0.9;
  int get _budget => (2000 * _intensity).round();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (MediaQuery.disableAnimationsOf(context)) {
        _finish();
        return;
      }
      _ticker.start();
    });
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  void _finish() {
    if (_done) return;
    _done = true;
    _ticker.stop();
    widget.onDone?.call();
  }

  T _pick<T>(List<T> list) => list[_random.nextInt(list.length)];
  double _shellHue() => _pick(_random.nextDouble() < 0.14 ? _palette : _palette.sublist(0, _palette.length - 1)).$1;

  _Spark _spark(double x, double y, double angle, double speed, double hue,
      {double? vx, double? vy, double life = 64, double size = 2.1, double drag = 0.965, double gravity = 0.055, double twinkle = 0, double? saturation, double? lightness}) {
    final entry = _palette.firstWhere((e) => e.$1 == hue, orElse: () => (hue, 95, 68));
    return _Spark(
      x: x,
      y: y,
      vx: vx ?? cos(angle) * speed,
      vy: vy ?? sin(angle) * speed,
      hue: hue,
      saturation: saturation ?? entry.$2,
      lightness: lightness ?? entry.$3,
      life: life,
      size: size,
      drag: drag,
      gravity: gravity,
      twinkle: twinkle,
    );
  }

  void _burst(_Shell shell) {
    final room = max(0, _budget - _sparks.length);
    final count = min(shell.count, room);
    if (count <= 0) return;
    final x = shell.x, y = shell.y, hue = shell.hue, power = shell.power;
    final second = _shellHue();
    _flashes.add(_Flash(x, y, hue, power * 9));
    for (var i = 0; i < count; i++) {
      final turn = i / count * pi * 2;
      final r = _random.nextDouble;
      switch (shell.style) {
        case _Style.ring:
          // Evenly spaced, near-constant speed, tipped out of the screen plane.
          final tilt = 0.35 + r() * 0.4;
          final speed = power * (0.94 + r() * 0.12);
          _sparks.add(_spark(x, y, turn, speed, i % 7 == 0 ? second : hue, vy: sin(turn) * speed * tilt, life: 78 + r() * 20, drag: 0.975, gravity: 0.04, size: 2.3));
        case _Style.willow:
          // Slow, heavy and long-lived: the sparks stall and then rain.
          final speed = power * 0.55 * (0.55 + r() * 0.45);
          _sparks.add(_spark(x, y, r() * pi * 2, speed, hue, life: 150 + r() * 60, drag: 0.935, gravity: 0.085, size: 2.4, twinkle: r() < 0.3 ? 0.22 : 0));
        case _Style.palm:
          // Few, fat, fast fronds that keep going.
          final speed = power * (1.15 + r() * 0.5);
          _sparks.add(_spark(x, y, r() * pi * 2, speed, hue, life: 96 + r() * 44, drag: 0.978, gravity: 0.062, size: 3.1));
        case _Style.crackle:
          // Sparks that flicker on the way down.
          final speed = power * sqrt(r()) * 1.05;
          _sparks.add(_spark(x, y, r() * pi * 2, speed, r() < 0.4 ? second : hue, life: 74 + r() * 40, drag: 0.955, gravity: 0.05, size: 1.9, twinkle: 0.35 + r() * 0.5));
        case _Style.chrysanthemum:
          // The classic sphere, drawn wide and left to fall in its own time.
          final speed = power * (0.78 + r() * 0.26);
          _sparks.add(_spark(x, y, r() * pi * 2, speed, hue, life: 110 + r() * 50, drag: 0.958, gravity: 0.058, size: 2.5, twinkle: r() < 0.18 ? 0.3 : 0));
        case _Style.peony:
          // A shell of sparks, hollow-ish, gone fairly quickly.
          final speed = power * (0.84 + r() * 0.2);
          _sparks.add(_spark(x, y, r() * pi * 2, speed, hue, life: 70 + r() * 34, drag: 0.952, gravity: 0.055, size: 2.2));
      }
    }
  }

  void _launch() {
    if (_shells.length > 14) return;
    final x = _width * (0.18 + _random.nextDouble() * 0.64);
    final target = _height * (0.16 + _random.nextDouble() * 0.34);
    final climb = max(80.0, _height - target);
    _shells.add(_Shell(
      x: x,
      y: _height + 8,
      vx: (_random.nextDouble() - 0.5) * 1.7,
      // Exactly enough to arrest at the target height.
      vy: -sqrt(2 * _shellGravity * climb),
      target: target,
      hue: _shellHue(),
      style: _pick(_Style.values),
      power: (4.6 + _random.nextDouble() * 3.4) * (_width < 520 ? 0.78 : 1),
      count: ((110 + _random.nextDouble() * 130) * _intensity).round(),
    ));
  }

  void _step(Duration now) {
    if (_size == Size.zero) return;
    final elapsed = now.inMicroseconds / 1000.0;
    final dt = ((now - _previous).inMicroseconds / 16667).clamp(0.2, 3.5).toDouble();
    _previous = now;
    _dt = dt;
    final duration = widget.duration.inMilliseconds.toDouble();
    final finale = duration - 2400;

    if (elapsed < duration && elapsed >= _nextLaunch) {
      final inFinale = elapsed >= finale;
      final volley = inFinale ? 2 + _random.nextInt(4) : 1 + _random.nextInt(2);
      for (var i = 0; i < volley; i++) {
        _launch();
      }
      // The display builds: sparse at first, one on top of another by the end.
      final pace = 1 - min(1.0, elapsed / max(1.0, finale));
      _nextLaunch = elapsed + (inFinale ? 130 + _random.nextDouble() * 160 : 200 + pace * 520 + _random.nextDouble() * 260);
    }

    for (var i = _shells.length - 1; i >= 0; i--) {
      final s = _shells[i];
      s.vy += _shellGravity * dt;
      s.x += s.vx * dt;
      s.y += s.vy * dt;
      if (_sparks.length < _budget) {
        _sparks.add(_spark(s.x, s.y, 0, 0, 45,
            vx: s.vx * 0.4 + (_random.nextDouble() - 0.5) * 0.6,
            vy: s.vy * 0.34 + _random.nextDouble() * 0.8,
            life: 15 + _random.nextDouble() * 12,
            size: 1.5,
            lightness: 86,
            saturation: 70,
            gravity: 0.03,
            drag: 0.9));
      }
      if (s.vy >= -0.9 || s.y <= s.target) {
        _burst(s);
        _shells.removeAt(i);
      } else if (s.y > _height + 40) {
        _shells.removeAt(i);
      }
    }

    for (var i = _flashes.length - 1; i >= 0; i--) {
      _flashes[i].age += dt;
      if (_flashes[i].age >= 9) _flashes.removeAt(i);
    }

    for (var i = _sparks.length - 1; i >= 0; i--) {
      final p = _sparks[i];
      p.age += dt;
      if (p.age >= p.life) {
        _sparks.removeAt(i);
        continue;
      }
      final drag = pow(p.drag, dt).toDouble();
      p.vx *= drag;
      p.vy *= drag;
      p.vy += p.gravity * dt;
      p.x += p.vx * dt;
      p.y += p.vy * dt;
    }

    if ((elapsed > duration && _sparks.isEmpty && _shells.isEmpty) || elapsed > duration + 6000) {
      setState(() {});
      _finish();
      return;
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        _size = box.biggest;
        return CustomPaint(size: box.biggest, painter: _FireworksPainter(_sparks, _shells, _flashes, _dt));
      });
}

class _FireworksPainter extends CustomPainter {
  _FireworksPainter(this.sparks, this.shells, this.flashes, this.dt);
  final List<_Spark> sparks;
  final List<_Shell> shells;
  final List<_Flash> flashes;
  final double dt;

  static Color _hsl(double h, double s, double l, double a) => HSLColor.fromAHSL(a.clamp(0, 1), h % 360, (s / 100).clamp(0, 1), (l / 100).clamp(0, 1)).toColor();

  @override
  void paint(Canvas canvas, Size size) {
    // Sparks add light where they overlap, which is what makes the middle of
    // a fresh burst read as white-hot.
    canvas.saveLayer(Offset.zero & size, Paint());
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..blendMode = BlendMode.plus;

    for (final f in flashes) {
      final left = 1 - f.age / 9;
      final radius = f.radius * (0.35 + (1 - left) * 0.65);
      final glow = Paint()
        ..blendMode = BlendMode.plus
        ..shader = ui.Gradient.radial(Offset(f.x, f.y), max(1, radius), [
          _hsl(f.hue, 60, 92, left * left * 0.85),
          _hsl(f.hue, 90, 55, 0),
        ]);
      canvas.drawCircle(Offset(f.x, f.y), radius, glow);
    }

    for (final s in shells) {
      stroke
        ..color = _hsl(42, 80, 88, 0.95)
        ..strokeWidth = 2.2;
      canvas.drawLine(Offset(s.x - s.vx * dt * _tail, s.y - s.vy * dt * _tail), Offset(s.x, s.y), stroke);
    }

    for (final p in sparks) {
      final left = 1 - p.age / p.life;
      // Full brightness for most of the life, then out.
      var alpha = min(1.0, left * 2.6);
      if (p.twinkle != 0) alpha *= 0.45 + 0.55 * sin(p.age * p.twinkle).abs();
      stroke
        ..color = _hsl(p.hue, p.saturation, p.lightness, alpha)
        ..strokeWidth = p.size * (0.65 + left * 0.35);
      canvas.drawLine(Offset(p.x - p.vx * dt * _tail, p.y - p.vy * dt * _tail), Offset(p.x, p.y), stroke);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_FireworksPainter old) => true;
}
