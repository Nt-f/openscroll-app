import 'dart:math' as math;
import 'dart:ui' show PathMetric;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../eink/eink.dart';
import '../eink/eink_theme.dart';
import '../state/settings.dart';
import 'theme.dart';
import '../l10n/strings.dart';

/// Shows the animated logo until [app] is ready, then fades into it.
///
/// main() runs this before the content store, catalog and learning table have
/// loaded, so the reader has something to watch instead of the bare launch
/// screen. It lives outside MaterialApp, which does not exist yet, and takes
/// its colours from the saved settings directly.
///
/// Not used on the web: there, index.html draws the same animation in CSS
/// while the engine itself downloads, and a second copy starting over when
/// Flutter arrives would be a visible restart.
class BootSplash extends StatefulWidget {
  const BootSplash({super.key, required this.settings, required this.app});

  final Settings settings;
  final Future<Widget> app;

  @override
  State<BootSplash> createState() => _BootSplashState();
}

class _BootSplashState extends State<BootSplash> with SingleTickerProviderStateMixin {
  late final AnimationController _fade =
      AnimationController(vsync: this, duration: Eink.enabled ? Duration.zero : const Duration(milliseconds: 280), value: 1);
  Widget? _app;
  Object? _error;
  bool _gone = false;

  @override
  void initState() {
    super.initState();
    widget.app.then((app) {
      if (!mounted) return;
      setState(() => _app = app);
      _fade.reverse().whenComplete(() {
        if (mounted) setState(() => _gone = true);
      });
    }, onError: (Object error, StackTrace stack) {
      FlutterError.reportError(FlutterErrorDetails(exception: error, stack: stack, library: 'boot'));
      if (mounted) setState(() => _error = error);
    });
  }

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final custom = widget.settings.theme == AppTheme.custom ? customPaper(widget.settings) : null;
    final dark = switch (widget.settings.theme) {
      AppTheme.dark => true,
      AppTheme.light => false,
      AppTheme.system => MediaQuery.platformBrightnessOf(context) == Brightness.dark,
      AppTheme.custom => Paper.brightnessOn(custom!.bg) == Brightness.dark,
    };
    final paper = Eink.enabled ? einkPaper : custom ?? (dark ? Paper.night : Paper.light(widget.settings.warmth));

    return Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (_app != null) KeyedSubtree(key: const ValueKey('app'), child: _app!),
          if (!_gone)
            KeyedSubtree(
              key: const ValueKey('splash'),
              child: IgnorePointer(
                ignoring: _app != null,
                child: FadeTransition(
                  opacity: _fade,
                  child: SplashScreen(paper: paper, dark: dark && !Eink.enabled, error: _error, strings: S.forSetting(widget.settings.uiLanguage)),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The full-screen loading animation: the roll pops in and its curl spins as
/// the sheet unrolls, the lines write in right to left, as Hebrew does, the
/// name rises underneath, and the lines keep erasing and rewriting in a ripple
/// for as long as loading takes. The same timeline as the web app's splash.
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key, required this.paper, required this.dark, this.error, this.strings = S.en});

  final Paper paper;
  final bool dark;

  /// Startup failed: say so under the mark rather than spin for ever.
  final Object? error;

  /// Shown before the app's localizations exist, so chosen from the saved setting.
  final S strings;

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> with SingleTickerProviderStateMixin {
  /// Seconds since the splash appeared.
  final _t = ValueNotifier<double>(0);
  late final Ticker _ticker = createTicker((elapsed) => _t.value = elapsed.inMicroseconds / 1e6);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (Eink.still(context)) {
      // Reduced motion: the finished drawing, still.
      _ticker.stop();
      _t.value = _Timeline.settled;
    } else if (!_ticker.isActive) {
      _ticker.start();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final paper = widget.paper;
    final colors = widget.dark ? _MarkColors.onDark : _MarkColors.onLight;
    return Semantics(
      label: widget.strings.loading,
      child: ColoredBox(
        color: paper.bg,
        child: Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.sizeOf(context).height * 0.06),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 150,
                  height: 150 / _MarkPainter.aspect,
                  child: CustomPaint(
                    painter: _MarkPainter(_t, colors),
                  ),
                ),
                const SizedBox(height: 22),
                ValueListenableBuilder<double>(
                  valueListenable: _t,
                  builder: (context, t, child) {
                    final p = _Timeline.word(t);
                    return Opacity(
                      opacity: p,
                      child: Transform.translate(offset: Offset(0, 10 * (1 - p)), child: child),
                    );
                  },
                  // The wordmark: Literata Bold, "Open" in the scroll's ink and
                  // "Scroll" in the bright gold.
                  child: Text.rich(
                    TextSpan(children: [
                      TextSpan(text: 'Open', style: TextStyle(color: colors.ink)),
                      TextSpan(text: 'Scroll', style: TextStyle(color: colors.accent)),
                    ]),
                    style: const TextStyle(fontFamily: 'Literata', fontWeight: FontWeight.w700, fontSize: 32, height: 1, letterSpacing: -0.3, decoration: TextDecoration.none),
                  ),
                ),
                if (widget.error != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(32, 24, 32, 0),
                    child: Text(
                      widget.strings.couldNotStart(widget.error!),
                      textAlign: TextAlign.center,
                      style: TextStyle(fontFamily: Eink.enabled ? sans : null, fontFamilyFallback: Eink.enabled ? sansFallback : null, fontSize: 14, height: 1.4, color: paper.muted, decoration: TextDecoration.none),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The mark's own colours (brand-kit/README.md), the same on every paper:
/// the mark is a brand asset, not themed.
class _MarkColors {
  const _MarkColors({required this.ink, required this.accent, required this.short});

  /// The scroll and its sheet; the long lines; the short lines.
  final Color ink, accent, short;

  static const onLight = _MarkColors(ink: Color(0xFF000000), accent: Color(0xFFC79A00), short: Color(0xFF8C6A12));
  static const onDark = _MarkColors(ink: Color(0xFFFFFFFF), accent: Color(0xFFF5C518), short: Color(0xFFB8903A));
}

/// When each part moves, in seconds: the brand kit's unroll (motion/unroll-*),
/// then, while the app is still starting, its loader (motion/loader-*).
/// Everything waits a moment, so a fast start fades out a blank page instead
/// of flashing half a drawing.
abstract final class _Timeline {
  static const _wait = 0.15;
  static const _draw = Cubic(0.33, 1, 0.68, 1);
  static const _write = Cubic(0.65, 0, 0.35, 1);
  static const _rise = Cubic(0.2, 0.8, 0.2, 1);

  /// The unroll has finished and holds.
  static const settled = _wait + 2.4;
  static const _loop = 1.6;

  static double _span(double t, double start, double duration) => ((t - start) / duration).clamp(0.0, 1.0);

  static double roll(double t) => _draw.transform(_span(t, _wait, 0.9));
  static double sheet(double t) => _draw.transform(_span(t, _wait + 0.72, 0.4));
  static double word(double t) => _rise.transform(_span(t, _wait + 1.3, 0.7));

  /// The drawn stretch of line [i], as fractions of its length from its left
  /// end: written in left to right, then (looping) cleared from the left and
  /// written again, each line a tenth of a second after the one above.
  static (double, double) line(int i, double t) {
    if (t < settled) return (0, _draw.transform(_span(t, _wait + 0.98 + 0.12 * i, 0.36)));
    // The loop picks up with every line drawn, about to clear.
    final a = ((t - settled - 0.1 * i) / _loop + 0.5) % 1;
    if (a < 0.35) return (0, _write.transform(a / 0.35));
    if (a < 0.5) return (0, 1);
    if (a < 0.85) return (_write.transform((a - 0.5) / 0.35), 1);
    return (1, 1);
  }
}

/// The Scroll S, on the brand kit's own grid (tools/build.py): a scroll of two
/// turns round a hollow core whose sheet runs out along the bottom, and four
/// lines above it.
class _MarkPainter extends CustomPainter {
  _MarkPainter(this.t, this.colors) : super(repaint: t);

  final ValueListenable<double> t;
  final _MarkColors colors;

  static const _stroke = 4.6;
  static const _box = Rect.fromLTWH(1.7, 23.7, 93.6, 52.6);

  /// Each line's y and its ends.
  static const _rows = [(26.0, 66.0, 93.0), (38.0, 58.0, 67.0), (50.0, 61.5, 89.5), (62.0, 83.0, 93.0)];
  static const _sheetEnd = 84.0;

  static final List<Offset> _spiral = () {
    const cx = 28.0, rOut = 24.0, rIn = 9.0, pitch = 8.0, top = 26.0, bottom = 74.0;
    const k = (bottom - top) / (rOut + (rOut - pitch / 2));
    const cy = bottom - rOut * k;
    const b = pitch / (2 * math.pi);
    const end = 2 * math.pi * 4 + 3 * math.pi / 2;
    const start = end - (rOut - rIn) / b;
    return [
      for (var i = 0; i <= 700; i++)
        () {
          final phi = start + (end - start) * i / 700;
          final r = rOut - b * (end - phi);
          return Offset(cx + r * math.cos(phi), cy - r * k * math.sin(phi));
        }(),
    ];
  }();

  static final PathMetric _roll = (Path()..addPolygon(_spiral, false)).computeMetrics().first;

  /// The aspect of the mark: width over height.
  static double get aspect => _box.width / _box.height;

  @override
  void paint(Canvas canvas, Size size) {
    final time = t.value;
    canvas.save();
    final scale = math.min(size.width / _box.width, size.height / _box.height);
    canvas.translate((size.width - _box.width * scale) / 2, (size.height - _box.height * scale) / 2);
    canvas.scale(scale);
    canvas.translate(-_box.left, -_box.top);

    Paint pen(Color c) => Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeWidth = _stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // The scroll, drawn from its core outward.
    final roll = _Timeline.roll(time);
    if (roll > 0) canvas.drawPath(_roll.extractPath(0, _roll.length * roll), pen(colors.ink));

    // Its sheet, run out along the bottom.
    final sheet = _Timeline.sheet(time);
    if (sheet > 0) {
      final from = _spiral.last;
      canvas.drawLine(from, Offset(from.dx + (_sheetEnd - from.dx) * sheet, from.dy), pen(colors.ink));
    }

    // The lines, written in one by one.
    for (var i = 0; i < _rows.length; i++) {
      final (from, to) = _Timeline.line(i, time);
      if (to - from < 0.005) continue;
      final (y, a, b) = _rows[i];
      final colour = b - a > 15 ? colors.accent : colors.short;
      canvas.drawLine(Offset(a + (b - a) * from, y), Offset(a + (b - a) * to, y), pen(colour));
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.colors != colors || old.t != t;
}
