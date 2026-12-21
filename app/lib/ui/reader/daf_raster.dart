import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../eink/eink.dart';
import 'page_zoom.dart';

/// The printed page as pixels, kept sharp at any zoom without ever going
/// blank.
///
/// The page at fit is always there underneath. Once a zoom settles, a
/// sharper copy is rendered beside it and, when it is ready, faded in over
/// it, the stretched page staying in view until then. Rebuilding the page
/// view at the new size instead (what this replaced) threw the old pixels
/// away first, and the page went white for as long as the new ones took.
///
/// On e-ink the sharper copy is only the part of the page on screen, at
/// exactly the screen's resolution, and it is swapped in rather than faded:
/// a whole daf at 3x is ~60 MB of pixels, held three times over while
/// pdfium, pdfrx and Flutter each have a copy, and the Kindle's OOM killer
/// took the app.
class DafRaster extends StatefulWidget {
  const DafRaster({super.key, required this.document, required this.zoom});
  final PdfDocument document;
  final PageZoomController zoom;

  /// A sharper copy stays within this many pixels, however far the page is
  /// zoomed: a wide screen at 5x would otherwise ask for a picture of
  /// hundreds of megabytes.
  static const pixelBudget = 24e6;

  /// How many times the fit resolution a settled zoom of [scale] is drawn
  /// at, for a page [pixels] device pixels in size at fit.
  static int sharpnessFor(double scale, double pixels) {
    final cap = pixels <= 0 ? 1 : math.max(1, math.sqrt(pixelBudget / pixels).floor());
    return math.min(scale.ceil(), cap);
  }

  @override
  State<DafRaster> createState() => _DafRasterState();
}

class _DafRasterState extends State<DafRaster> with SingleTickerProviderStateMixin {
  /// The sharper copy on screen, and the rectangle of the page (at fit,
  /// in logical pixels) it covers: the whole page, or on e-ink a tile.
  _Layer? _shown;

  /// The copy it is fading out to make way for, kept until the fade ends.
  _Layer? _leaving;

  late final AnimationController _fade = AnimationController(vsync: this, duration: const Duration(milliseconds: 260))
    ..addStatusListener((status) {
      if (status == AnimationStatus.completed) _dropLeaving();
    });

  PdfPageRenderCancellationToken? _token;
  int _gen = 0;

  /// What is being rendered now, so the same request is not made twice
  /// (on e-ink a settle and the move that led to it both ask).
  (Rect, double)? _inFlight;
  Size _size = Size.zero;
  Timer? _tileSettle;

  /// E-ink: whether the page at fit is to be painted, which it need not be
  /// while the tile covers the whole screen. Drawing it stretched under a
  /// tile that hides it was over half of each frame on a Kindle.
  final _baseNeeded = ValueNotifier<bool>(true);

  @override
  void initState() {
    super.initState();
    widget.zoom.settled.addListener(_onSettled);
    if (Eink.enabled) widget.zoom.addListener(_onMoved);
  }

  @override
  void didUpdateWidget(DafRaster old) {
    super.didUpdateWidget(old);
    if (old.zoom != widget.zoom) {
      old.zoom.settled.removeListener(_onSettled);
      old.zoom.removeListener(_onMoved);
      widget.zoom.settled.addListener(_onSettled);
      if (Eink.enabled) widget.zoom.addListener(_onMoved);
    }
    if (old.document != widget.document) {
      _cancel();
      _dropLeaving();
      _shown?.image.dispose();
      _shown = null;
      _onSettled();
    }
  }

  @override
  void dispose() {
    widget.zoom.settled.removeListener(_onSettled);
    widget.zoom.removeListener(_onMoved);
    _cancel();
    _tileSettle?.cancel();
    _fade.dispose();
    _shown?.image.dispose();
    _leaving?.image.dispose();
    _baseNeeded.dispose();
    super.dispose();
  }

  void _cancel() {
    _gen++;
    _inFlight = null;
    _token?.cancel();
    _token = null;
  }

  void _dropLeaving() {
    final leaving = _leaving;
    if (leaving == null) return;
    _leaving = null;
    leaving.image.dispose();
    if (mounted) setState(() {});
  }

  // ── What to draw ──────────────────────────────────────────────────────────

  void _onSettled() {
    if (Eink.enabled) {
      _renderTile();
      return;
    }
    final scale = widget.zoom.settled.value;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final want = DafRaster.sharpnessFor(scale, _size.width * _size.height * dpr * dpr);
    if (want <= 1) {
      // Back at fit the page beneath is as sharp: let the copy go.
      _cancel();
      if (_shown != null) _replace(null);
      return;
    }
    if (_shown?.factor == want) return;
    _render(Offset.zero & _size, want.toDouble() * dpr, factor: want);
  }

  /// E-ink: the page moved. The tile is redrawn once it has been still for
  /// a moment; whether the page beneath is needed is known at once.
  void _onMoved() {
    _updateCoverage();
    if (!widget.zoom.viewing) return;
    _tileSettle?.cancel();
    _tileSettle = Timer(const Duration(milliseconds: 250), _renderTile);
  }

  /// What of the page (at fit) is in the viewer now.
  Rect? _visible() {
    final z = widget.zoom;
    if (!z.viewing || z.scale <= 1 || _size.isEmpty) return null;
    final view = z.viewport;
    final r = Rect.fromLTWH(-z.offset.dx / z.scale, -z.offset.dy / z.scale, view.width / z.scale, view.height / z.scale);
    final on = r.intersect(Offset.zero & _size);
    return on.isEmpty ? null : on;
  }

  void _updateCoverage() {
    final tile = _shown?.rect;
    final visible = _visible();
    _baseNeeded.value = !(tile != null && visible != null && tile.inflate(0.5).contains(visible.topLeft) && tile.inflate(0.5).contains(visible.bottomRight));
  }

  void _renderTile() {
    final visible = _visible();
    if (visible == null) {
      _cancel();
      if (_shown != null) _replace(null);
      return;
    }
    // A quarter of the screen extra on each side, so short pans and the
    // next nudge stay sharp without a re-render.
    final mx = visible.width / 4, my = visible.height / 4;
    final rect = Rect.fromLTRB(visible.left - mx, visible.top - my, visible.right + mx, visible.bottom + my).intersect(Offset.zero & _size);
    _render(rect, widget.zoom.scale * MediaQuery.devicePixelRatioOf(context));
  }

  /// Renders [rect] of the page at [px] device pixels per logical pixel of
  /// the page at fit, and shows it once ready.
  Future<void> _render(Rect rect, double px, {int factor = 0}) async {
    final doc = widget.document;
    if (doc.pages.isEmpty || _size.isEmpty) return;
    final want = (rect, px);
    if (_inFlight == want) return;
    if (_shown case final shown? when factor == 0 && shown.px == px && shown.rect.inflate(0.5).contains(rect.topLeft) && shown.rect.inflate(0.5).contains(rect.bottomRight)) return;
    _cancel();
    _inFlight = want;
    final gen = _gen;
    final page = doc.pages.first;
    final token = _token = page.createCancellationToken();
    final full = _size * px;
    final x = (rect.left * px).floor(), y = (rect.top * px).floor();
    ui.Image? image;
    try {
      image = await page.renderForDisplay(
        x: x,
        y: y,
        width: (rect.right * px).ceil() - x,
        height: (rect.bottom * px).ceil() - y,
        fullWidth: full.width,
        fullHeight: full.height,
        backgroundColor: 0xffffffff,
        cancellationToken: token,
      );
    } catch (e) {
      debugPrint('OpenScroll: daf render failed ($e)');
    }
    if (gen == _gen) _inFlight = null;
    if (image == null) return;
    if (!mounted || gen != _gen) {
      image.dispose();
      return;
    }
    _token = null;
    _replace(_Layer(image, Rect.fromLTWH(x / px, y / px, image.width / px, image.height / px), factor, px));
  }

  /// Puts [next] on screen: faded in over what was there, or at once on
  /// e-ink and under reduced motion.
  void _replace(_Layer? next) {
    final instant = Eink.enabled || (MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    final old = _shown;
    _shown = next;
    if (old != null) {
      if (instant || next == null) {
        // Nothing to fade to: the page beneath is already in view.
        old.image.dispose();
      } else {
        _leaving?.image.dispose();
        _leaving = old;
      }
    }
    if (instant || next == null) {
      _fade.value = 1;
      _dropLeaving();
    } else {
      _fade.forward(from: 0);
    }
    if (Eink.enabled) _updateCoverage();
    setState(() {});
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final size = box.biggest;
        if (size != _size) {
          final first = _size.isEmpty;
          _size = size;
          // A new size (a rotation, a resize) makes the copy the wrong one.
          if (!first) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _onSettled() : null);
        }
        final base = PdfPageView(document: widget.document, pageNumber: 1, backgroundColor: Colors.white);
        return Stack(
          fit: StackFit.expand,
          children: [
            if (Eink.enabled)
              ValueListenableBuilder<bool>(
                valueListenable: _baseNeeded,
                child: base,
                builder: (context, needed, base) => Offstage(offstage: !needed, child: base),
              )
            else
              base,
            if (_shown != null || _leaving != null)
              IgnorePointer(
                child: CustomPaint(
                  painter: _LayersPainter(leaving: _leaving, shown: _shown, fade: _fade),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _Layer {
  _Layer(this.image, this.rect, this.factor, this.px);
  final ui.Image image;
  final Rect rect;

  /// Device pixels per logical pixel of the page at fit.
  final double px;

  /// The whole page's sharpness, or 0 for an e-ink tile.
  final int factor;
}

/// The copy leaving at full strength, the one arriving fading in over it:
/// painted with the image's own alpha, so no layer is composited for it.
class _LayersPainter extends CustomPainter {
  _LayersPainter({required this.leaving, required this.shown, required this.fade}) : super(repaint: fade);
  final _Layer? leaving, shown;
  final Animation<double> fade;

  void _draw(Canvas canvas, _Layer layer, double opacity) {
    if (opacity <= 0) return;
    final src = Rect.fromLTWH(0, 0, layer.image.width.toDouble(), layer.image.height.toDouble());
    final paint = Paint()
      ..filterQuality = Eink.enabled ? FilterQuality.none : FilterQuality.medium
      ..color = Color.fromRGBO(0, 0, 0, opacity);
    canvas.drawImageRect(layer.image, src, layer.rect, paint);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (leaving case final l?) _draw(canvas, l, 1);
    if (shown case final s?) _draw(canvas, s, Curves.easeOut.transform(fade.value));
  }

  @override
  bool shouldRepaint(_LayersPainter old) => old.leaving != leaving || old.shown != shown;
}
