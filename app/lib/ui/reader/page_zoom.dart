import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart' show HardwareKeyboard;
import 'package:material_ui/material_ui.dart';

import '../../eink/eink.dart';
import '../../l10n/strings.dart';
import '../theme.dart';

/// The arithmetic of a zoomed page, apart from any widget so it can be
/// checked on its own.
///
/// A point of the page at fit (the scene) is drawn at `offset + point *
/// scale` in the viewer.
abstract final class ZoomMath {
  /// Where the page may be on one axis: wholly inside the viewer when it is
  /// smaller (anywhere, not centred, so a page entered from the list does not
  /// jump), and covering it when larger.
  static (double, double) range(double viewport, double length) {
    final d = viewport - length;
    return (math.min(0.0, d), math.max(0.0, d));
  }

  ///
  /// [above] and [below] are more of the scene beyond the page's top and
  /// foot (the pages before and after it), in scene units: the page may be
  /// moved that much further to bring them into view.
  static Offset clamp(Offset t, double scale, Size page, Size viewport, {double above = 0, double below = 0}) {
    final (xl, xh) = range(viewport.width, page.width * scale);
    final (yl, yh) = yRange(scale, page, viewport, above: above, below: below);
    return Offset(t.dx.clamp(xl, xh), t.dy.clamp(yl, yh));
  }

  /// Where the page's top may be, with [above] and [below] of scene beyond it.
  static (double, double) yRange(double scale, Size page, Size viewport, {double above = 0, double below = 0}) {
    final (lo, hi) = range(viewport.height, (above + page.height + below) * scale);
    return (lo + above * scale, hi + above * scale);
  }

  /// The offset that keeps the scene point under [focal] there as the scale
  /// goes from [from] to [to].
  static Offset focalZoom(Offset t, double from, double to, Offset focal) => focal - (focal - t) * (to / from);

  /// The least the page must move for [words] (on screen) and [above]
  /// pixels over them (their tooltip) to be inside [room]: nothing when they
  /// are; else only as far as it takes, never re-centred, and never a change
  /// of zoom. Words wider than the room show their start, the right-hand end
  /// of a Hebrew line; words and tooltip taller than it show the words.
  static Offset leastPan(Rect words, Rect room, {double above = 0}) {
    double dx = 0, dy = 0;
    if (words.width > room.width) {
      dx = room.right - words.right;
    } else if (words.left < room.left) {
      dx = room.left - words.left;
    } else if (words.right > room.right) {
      dx = room.right - words.right;
    }
    final top = words.height + above <= room.height ? words.top - above : words.top;
    if (top < room.top) {
      dy = room.top - top;
    } else if (words.bottom > room.bottom) {
      dy = room.bottom - words.bottom;
    }
    return Offset(dx, dy);
  }

  /// A drag past the edge moves the page less and less: the further out,
  /// the stiffer (the curve photo viewers use), never more than [dimension].
  static double rubber(double overshoot, double dimension) {
    if (overshoot == 0 || dimension <= 0) return 0;
    final x = overshoot.abs();
    return overshoot.sign * (1 - 1 / (x * 0.55 / dimension + 1)) * dimension;
  }

  /// [t] clamped, with what lies past the edge given back as a rubber band.
  static Offset rubberClamp(Offset t, double scale, Size page, Size viewport, {double above = 0, double below = 0}) {
    final c = clamp(t, scale, page, viewport, above: above, below: below);
    return Offset(c.dx + rubber(t.dx - c.dx, viewport.width), c.dy + rubber(t.dy - c.dy, viewport.height));
  }
}

/// Drives a [PageZoom] from outside it: the keyboard, the reader stepping
/// through phrases, the whole-amud panel.
///
/// Notifies on every frame of a move, for the few things that ride on the
/// transform (the tooltip); [settled] changes only once a move has come to
/// rest, for what is costly to redo (the page's raster, the glosses).
class PageZoomController extends ChangeNotifier {
  PageZoomController({this.maxScale = 5});
  final double maxScale;

  double _scale = 1;
  Offset _offset = Offset.zero;
  bool _viewing = false;
  _PageZoomState? _host;

  /// Told each time the page comes to rest, after a pan as well as a zoom.
  VoidCallback? onRest;

  /// The scale at rest: 1 at fit.
  final settled = ValueNotifier<double>(1);

  double get scale => _scale;
  Offset get offset => _offset;

  /// Whether the page is open in the full-viewport viewer.
  bool get viewing => _viewing;

  /// Whether the open viewer is at rest: no finger on it, nothing moving.
  bool get atRest => _host?._atRest ?? true;

  /// Which neighbour (-1 or 1) fills the open viewer, this page being all
  /// but gone from it; 0 while this page is what is being looked at.
  int get reached => _host?._reached() ?? 0;

  /// The viewer's size, while it is open.
  Size get viewport => _host?._viewport ?? Size.zero;

  /// A rectangle of the scene where it is drawn: in the viewer while that is
  /// open, else on the page in the list, where the scene is drawn as is.
  Rect place(Rect scene) => _viewing ? Rect.fromLTWH(_offset.dx + scene.left * _scale, _offset.dy + scene.top * _scale, scene.width * _scale, scene.height * _scale) : scene;

  /// Zooms by a fixed step (linear, so every press moves as far), about
  /// [focal] in the viewer or the middle; down to fit closes the viewer.
  void zoomBy(double delta, [Offset? focal]) => _host?._zoomBy(delta, focal);

  /// Back to fit and out of the viewer.
  void fit() => _host?._fit();

  /// Pans the open viewer by [delta] (the page moves that way).
  void panBy(Offset delta) => _host?._panBy(delta);

  /// Brings [scene] into view in the open viewer; false when it is not open.
  ///
  /// [above] is room wanted over it on screen, in pixels: for its tooltip,
  /// which keeps one size at any zoom.
  bool reveal(Rect scene, {double above = 0}) => _host?._reveal(scene, above: above) ?? false;

  /// Opens the viewer at once at [scale], showing [show] (a rectangle of the
  /// scene) or else the page's [corner].
  ///
  /// [at], the offset of the viewer this one carries on from, keeps the page
  /// where it was on screen (the same column, the same height), moved only
  /// as far as [show] needs, with [above] pixels over it for its tooltip.
  void open(double scale, {Rect? show, Alignment corner = Alignment.topRight, Offset? at, Offset? exact, double above = 0}) => _host?._openAt(scale, show, corner, at: at, exact: exact, above: above);

  /// Shuts the viewer at once, without the flight back to the list.
  void close() => _host?._close();

  void _set(double scale, Offset offset) {
    _scale = scale;
    _offset = offset;
    notifyListeners();
  }

  @override
  void dispose() {
    settled.dispose();
    super.dispose();
  }
}

/// A page drawn beside the zoomed one: its proportions (width over height)
/// and a picture of it, at fit size, which the viewer scales with the page.
class PageNeighbour {
  const PageNeighbour({required this.aspect, required this.builder});
  final double aspect;
  final WidgetBuilder builder;
}

/// The pages above and below the zoomed one, and what to do once the
/// reader has moved onto one: when the page comes to rest with the
/// middle of the viewer on a neighbour, [onReach] is told which ([delta]
/// -1 or 1), at what scale, and where that neighbour's top-left corner is
/// drawn now, for its own viewer to open exactly there.
class PageNeighbours {
  const PageNeighbours({this.before, this.after, required this.onReach});
  final PageNeighbour? before, after;
  final void Function(int delta, double scale, Offset offset) onReach;
}

/// Recognises a pinch the moment a second finger lands, before the reader's
/// list can take the first finger's movement for a scroll; one finger alone
/// is left to the list.
class _EagerPinchRecognizer extends ScaleGestureRecognizer {
  _EagerPinchRecognizer({super.debugOwner});
  int _touches = 0;
  bool _won = false;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    _touches++;
    if (_touches >= 2 && !_won) {
      _won = true;
      resolve(GestureDisposition.accepted);
    }
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerUpEvent || event is PointerCancelEvent) _touches = math.max(0, _touches - 1);
    super.handleEvent(event);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _touches = 0;
    _won = false;
    super.didStopTrackingLastPointer(pointer);
  }

  @override
  void rejectGesture(int pointer) {
    _won = false;
    super.rejectGesture(pointer);
  }
}

/// One movement of the page: a glide between two states or a fling.
abstract class _Motion {
  /// The state [seconds] in, and whether the motion is over.
  (double, Offset, bool) at(double seconds);
}

class _Glide extends _Motion {
  _Glide(this.sA, this.tA, this.sB, this.tB, this.focal, this.duration);
  final double sA, sB, duration;
  final Offset tA, tB, focal;

  @override
  (double, Offset, bool) at(double seconds) {
    final done = seconds >= duration;
    final k = Curves.easeOutCubic.transform(done ? 1 : seconds / duration);
    final s = sA + (sB - sA) * k;
    // The focal point held still as the scale changes, plus a straight
    // correction for whatever the clamp at the end takes off: a zoom in the
    // open middle of the page stays exactly under the pointer.
    final unclamped = ZoomMath.focalZoom(tA, sA, sB, focal);
    final t = ZoomMath.focalZoom(tA, sA, s, focal) + (tB - unclamped) * k;
    return (s, t, done);
  }
}

class _Fling extends _Motion {
  _Fling(this.scale, this.x, this.y);
  final double scale;
  final Simulation x, y;

  @override
  (double, Offset, bool) at(double seconds) => (scale, Offset(-x.x(seconds), -y.x(seconds)), x.isDone(seconds) && y.isDone(seconds));
}

/// A page that reads at fit as an item of a scrolling list, and zooms like a
/// map: pinch, double-tap or ctrl+wheel opens it in a viewer over the whole
/// reading area, where one finger moves it every way with momentum, two
/// pinch and move together, and back at fit it returns to the list.
///
/// Why a viewer over the list rather than a page grown taller inside it: in
/// the list, up and down belonged to the list's scroll and only sideways to
/// the page, the pinch fought the scroll for the fingers, and moving about
/// the page meant switching between the two. In the viewer every movement
/// is the page's. The list underneath is left as it was, so the reader's
/// place in it is kept; the one exception is coming back to fit after
/// moving far down a page taller than the screen, when the list is scrolled
/// within that page to the part being looked at (see [_PageZoomState._fit]).
///
/// The scene is built at the page's fit size and drawn in exactly one place:
/// in the list at fit, in the viewer (under the transform) when zoomed; its
/// own taps, keyed rectangles and semantics come along unchanged.
class PageZoom extends StatefulWidget {
  const PageZoom({super.key, required this.controller, required this.scene, this.foreground, this.topEnd, this.onPrevious, this.onNext, this.neighbours, this.doubleTap, this.hint});

  final PageZoomController controller;

  /// The page at the given fit size.
  final Widget Function(BuildContext context, Size size) scene;

  /// Drawn over the page wherever it is (the tooltip), placing itself with
  /// [PageZoomController.place].
  final Widget Function(BuildContext context)? foreground;

  /// A control kept at the page's top corner in either place.
  final Widget? topEnd;

  /// The amud before and after, from the open viewer.
  final VoidCallback? onPrevious, onNext;

  /// The pages before and after, drawn above and below this one in the
  /// viewer, so moving the zoomed page runs on into them (see
  /// [PageNeighbours]).
  final PageNeighbours? neighbours;

  /// How much of the viewer the page left behind may still take for the
  /// viewer to move on to the neighbour that fills the rest.
  static const reachShare = 0.15;

  /// Whether a double-tap zooms now (reader mode takes double-taps itself).
  final bool Function()? doubleTap;

  /// A first-time hint shown over the page in the list.
  final String? hint;

  static const doubleTapScale = 2.5;

  @override
  State<PageZoom> createState() => _PageZoomState();
}

class _PageZoomState extends State<PageZoom> with SingleTickerProviderStateMixin {
  /// The viewer, while it is open: an entry of the overlay's own, not a
  /// portal's child. The list this page is in may be made anew under the open
  /// viewer (the reader moving on through the dafim), the page carried into
  /// the new one; the viewer is no part of the list, and stays as it is.
  OverlayEntry? _entry;
  late final Ticker _ticker = createTicker(_tick);
  _Motion? _motion;
  VoidCallback? _afterMotion;
  Timer? _settle;

  Size _page = Size.zero;
  Size _viewport = Size.zero;

  PageZoomController get _c => widget.controller;
  bool get _reduceMotion => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  @override
  void initState() {
    super.initState();
    _c._host = this;
  }

  @override
  void didUpdateWidget(PageZoom old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      if (old.controller._host == this) old.controller._host = null;
      widget.controller._host = this;
    }
    _refresh();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _refresh();
  }

  /// The viewer draws what this page is given: drawn again after the frame
  /// that changed it, as the overlay cannot be while the list is building.
  void _refresh() {
    if (_entry == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _entry?.markNeedsBuild());
  }

  void _dropEntry() {
    final entry = _entry;
    _entry = null;
    entry
      ?..remove()
      ..dispose();
  }

  @override
  void dispose() {
    if (_c._host == this) _c._host = null;
    _dropEntry();
    _ticker.dispose();
    _settle?.cancel();
    super.dispose();
  }

  // ── Geometry ──────────────────────────────────────────────────────────────

  RenderBox? get _overlayBox {
    final box = Overlay.maybeOf(context)?.context.findRenderObject();
    return box is RenderBox && box.hasSize ? box : null;
  }

  /// A global point in the viewer's coordinates.
  Offset _local(Offset global) => _overlayBox?.globalToLocal(global) ?? global;

  /// Where the page sits in the list, in the viewer's coordinates.
  Offset _slotOrigin() {
    final slot = context.findRenderObject();
    if (slot is! RenderBox || !slot.attached) return Offset.zero;
    return _local(slot.localToGlobal(Offset.zero));
  }

  Offset _clamp(Offset t, double s) => ZoomMath.clamp(t, s, _page, _viewport, above: _above, below: _below);

  // ── Neighbours ────────────────────────────────────────────────────────────

  /// The space between the page and its neighbour, in scene units.
  double get _gap => _page.width * 0.025;
  double _heightOf(PageNeighbour n) => _page.width / n.aspect;
  double get _above => switch (widget.neighbours?.before) {
    final n? => _heightOf(n) + _gap,
    _ => 0,
  };
  double get _below => switch (widget.neighbours?.after) {
    final n? => _heightOf(n) + _gap,
    _ => 0,
  };

  /// At rest with this page all but gone from the viewer, a neighbour
  /// filling it: over to that one. Not sooner: until then the viewer it
  /// moves to would show this page as a neighbour, softer than it is here;
  /// and moved over, that one does not move back until this page is
  /// as nearly gone from it in turn.
  void _maybeReach() {
    final n = widget.neighbours;
    if (n == null || !_atRest) return;
    final s = _c.scale, t = _c.offset;
    switch (_reached()) {
      case -1:
        n.onReach(-1, s, Offset(t.dx, t.dy - (_heightOf(n.before!) + _gap) * s));
      case 1:
        n.onReach(1, s, Offset(t.dx, t.dy + (_page.height + _gap) * s));
    }
  }

  bool get _atRest => _base == null && _downs.isEmpty && _motion == null;

  int _reached() {
    final n = widget.neighbours;
    if (n == null || !_c.viewing || _c.scale <= 1.05) return 0;
    final edge = _viewport.height * PageZoom.reachShare;
    if (n.before != null && _c.offset.dy > _viewport.height - edge) return -1;
    if (n.after != null && _c.offset.dy + _page.height * _c.scale < edge) return 1;
    return 0;
  }

  // ── State ─────────────────────────────────────────────────────────────────

  void _set(double s, Offset t) {
    _c._set(s, t);
    _settle?.cancel();
    _settle = Timer(const Duration(milliseconds: 220), () {
      if (!mounted || _motion != null) return;
      _c.settled.value = _c.viewing ? _c.scale : 1;
      if (_atRest) _c.onRest?.call();
      _maybeReach();
    });
  }

  /// Opens the viewer exactly over the page as the list shows it, so nothing
  /// moves until the zoom does.
  bool _enter() {
    if (_c.viewing) return true;
    final overlay = _overlayBox;
    final into = Overlay.maybeOf(context);
    if (overlay == null || into == null || _page.isEmpty) return false;
    _viewport = overlay.size;
    // The taps counted in the list are not the viewer's.
    _lastTap = null;
    _c._viewing = true;
    _set(1, _slotOrigin());
    into.insert(_entry = OverlayEntry(builder: (context) => mounted && _c.viewing ? _viewer(context) : const SizedBox.shrink()));
    setState(() {});
    return true;
  }

  void _close() {
    _ticker.stop();
    _motion = null;
    _afterMotion = null;
    if (!_c.viewing) return;
    _c._viewing = false;
    _lastTap = null;
    _set(1, Offset.zero);
    _c.settled.value = 1;
    _dropEntry();
    if (mounted) setState(() {});
  }

  // ── Motion ────────────────────────────────────────────────────────────────

  void _run(_Motion motion, [VoidCallback? then]) {
    _ticker.stop();
    _motion = motion;
    _afterMotion = then;
    if (_reduceMotion) {
      // Reduced motion: straight to where the motion ends.
      final (s, t, _) = motion.at(motion is _Glide ? motion.duration : 60);
      _finish(s, t);
      return;
    }
    _ticker.start();
  }

  void _tick(Duration elapsed) {
    final motion = _motion;
    if (motion == null) return;
    final (s, t, done) = motion.at(elapsed.inMicroseconds / 1e6);
    if (done) {
      _ticker.stop();
      _finish(s, t);
    } else {
      _set(s, t);
    }
  }

  void _finish(double s, Offset t) {
    final then = _afterMotion;
    _motion = null;
    _afterMotion = null;
    _set(s, t);
    then?.call();
  }

  /// Stops the page where it is. A motion that was taking the page out of
  /// the viewer (the flight back to fit, or a zoom that would end at fit)
  /// is not simply dropped: interrupted, that left the viewer open at about
  /// fit over the list, with every drag then moving the page inside it.
  /// The flight back is finished at once instead, and a zoom stopped at
  /// about fit leaves too.
  void _stop() {
    final then = _afterMotion;
    _ticker.stop();
    _motion = null;
    _afterMotion = null;
    if (!_c.viewing) return;
    if (identical(then, _closeAfterFit) || (identical(then, _settleOrExitTearOff) && _c.scale <= 1.05)) _close();
  }

  // The continuations, kept as single objects so [_stop] can tell them.
  late final VoidCallback _closeAfterFit = _close;
  late final VoidCallback _settleOrExitTearOff = _settleOrExit;

  /// To scale [s] about [focal], wherever the clamp then lets the page lie.
  ///
  /// Out of the viewer after, if it ends at fit, unless [exit] is false.
  void _glideTo(double s, Offset focal, {double duration = 0.22, bool exit = true}) {
    if (!_c.viewing && !_enter()) return;
    final target = s.clamp(1.0, _c.maxScale);
    final t = _clamp(ZoomMath.focalZoom(_c.offset, _c.scale, target, focal), target);
    _run(_Glide(_c.scale, _c.offset, target, t, focal, duration), exit ? _settleOrExitTearOff : null);
  }

  double? _glideTarget;

  void _zoomBy(double delta, Offset? focal) {
    if (!_c.viewing && delta <= 0) return;
    if (!_c.viewing && !_enter()) return;
    final at = focal ?? _viewport.center(Offset.zero);
    // Presses in quick succession add up from where the last was going.
    final from = _motion is _Glide && _glideTarget != null ? _glideTarget! : _c.scale;
    final target = (from + delta).clamp(1.0, _c.maxScale);
    if (target <= 1.0001) {
      _glideTarget = null;
      _fit();
      return;
    }
    _glideTarget = target;
    _glideTo(target, at);
  }

  /// A step of a trackpad pinch or ctrl+wheel: followed directly.
  void _zoomDirect(double target, Offset focal) {
    if (!_c.viewing && target <= 1) return;
    if (!_c.viewing && !_enter()) return;
    _stop();
    final s = target.clamp(1.0, _c.maxScale);
    if (s <= 1) {
      _fit();
      return;
    }
    _set(s, _clamp(ZoomMath.focalZoom(_c.offset, _c.scale, s, focal), s));
  }

  void _panBy(Offset delta) {
    if (!_c.viewing) return;
    _run(_Glide(_c.scale, _c.offset, _c.scale, _clamp(_c.offset + delta, _c.scale), Offset.zero, 0.16));
  }

  /// Brings [scene] (and [above] pixels over it) into view by the least
  /// move there is: nothing when it is on screen already; else the page
  /// slid only as far as it takes, never re-centred; and zoomed out only
  /// when the words and their tooltip cannot fit at this zoom, and only as
  /// far as it takes for them to.
  bool _reveal(Rect scene, {double above = 0}) {
    if (!_c.viewing) return false;
    final delta = ZoomMath.leastPan(_c.place(scene), _room, above: above);
    if (delta == Offset.zero) return true;
    final t = _clamp(_c.offset + delta, _c.scale);
    if (t == _c.offset) return true;
    _run(_Glide(_c.scale, _c.offset, _c.scale, t, Offset.zero, 0.2));
    return true;
  }

  /// Where in the viewer words are kept: clear of the buttons at its top
  /// and foot.
  Rect get _room => Rect.fromLTRB(16, 52, _viewport.width - 16, _viewport.height - 64);

  void _openAt(double scale, Rect? show, Alignment corner, {Offset? at, Offset? exact, double above = 0}) {
    // At about fit there is nothing to open: the list shows the page so.
    if (scale <= 1.05 || !_enter()) return;
    _stop();
    final s = scale.clamp(1.0, _c.maxScale);
    if (exact != null) {
      // Moved on from a neighbour's viewer: where that one drew this page.
      _set(s, _clamp(exact, s));
      return;
    }
    final size = _page * s;
    var t = Offset((_viewport.width - size.width) * (corner.x + 1) / 2, (_viewport.height - size.height) * (corner.y + 1) / 2);
    if (at != null) {
      // Carried on from the amud before: the same place on the page (its
      // column, not the corner's margin), at the top or foot as the corner
      // says, and moved only as far as the words shown need.
      t = Offset(at.dx, t.dy);
      if (show != null) {
        final words = Rect.fromLTWH(t.dx + show.left * s, t.dy + show.top * s, show.width * s, show.height * s);
        t += ZoomMath.leastPan(words, _room, above: above);
      }
      _set(s, _clamp(t, s));
      return;
    }
    if (show != null) {
      final c = Offset(show.center.dx * s, show.center.dy * s);
      t = Offset(_viewport.width / 2, _viewport.height * 0.35) - c;
    }
    _set(s, _clamp(t, s));
  }

  /// Back to fit: the page flies back to where it lies in the list. If the
  /// part of the page being looked at is not on screen there (the reader
  /// moved far down a tall page), the list is first scrolled to it, unseen
  /// under the viewer; otherwise the list is left exactly as it was.
  void _fit() {
    if (!_c.viewing) return;
    final mid = _viewport.height / 2;
    // Looking at a neighbour (not yet moved on to it): the nearest end.
    final sceneY = ((mid - _c.offset.dy) / _c.scale).clamp(0.0, _page.height);
    var slot = _slotOrigin();
    final shownThere = slot.dy + sceneY;
    final position = Scrollable.maybeOf(context)?.position;
    if (position != null && position.hasPixels && (shownThere < _viewport.height * 0.15 || shownThere > _viewport.height * 0.85)) {
      final (lo, hi) = ZoomMath.range(_viewport.height, _page.height);
      final wantTop = (mid - sceneY).clamp(lo, hi);
      final to = (position.pixels - (wantTop - slot.dy)).clamp(position.minScrollExtent, position.maxScrollExtent);
      final moved = to - position.pixels;
      if (moved.abs() > 0.5) {
        position.jumpTo(to);
        slot = Offset(slot.dx, slot.dy - moved);
      }
    }
    _glideTarget = null;
    _run(_Glide(_c.scale, _c.offset, 1, slot, _viewport.center(Offset.zero), 0.24), _closeAfterFit);
  }

  /// After a zoom: out of the viewer if it came back to fit.
  void _settleOrExit() {
    if (_c.viewing && _c.scale <= 1.0001) _fit();
  }

  // ── Gestures ──────────────────────────────────────────────────────────────

  /// The gesture's start: the scale then, the scene point under the fingers
  /// and the pinch's own scale factor at that moment.
  (double, Offset, double)? _base;
  Offset _lastFocal = Offset.zero;

  void _onScaleStart(ScaleStartDetails d) {
    // Nothing is taken over yet: a tap also starts and ends a scale gesture
    // when nothing else claims it, and must not stop a zoom it has set off
    // (a double-tap's). The page is taken up at the first movement.
    _base = null;
  }

  void _onScaleUpdate(ScaleUpdateDetails d) {
    final f = _lastFocal = _local(d.focalPoint);
    if (!_c.viewing) {
      // In the list: one finger is the list's scroll; two that have begun
      // to pinch open the viewer, and the same pinch carries on in it.
      if (d.pointerCount < 2 || (d.scale - 1).abs() < 0.02) return;
      if (!_enter()) return;
    }
    if (_base == null) {
      _stop();
      _glideTarget = null;
      _base = (_c.scale, (f - _c.offset) / _c.scale, d.scale);
    }
    final (s0, scene, k0) = _base!;
    final raw = s0 * d.scale / k0;
    // Past either end the pinch goes on, stiffly, and springs back after.
    final max = _c.maxScale;
    final s = raw < 1 ? 1 - (1 - raw) * 0.4 : (raw > max ? max + (raw - max) * 0.3 : raw);
    final t = f - scene * s;
    _set(s, ZoomMath.rubberClamp(t, s, _page, _viewport, above: _above, below: _below));
  }

  void _onScaleEnd(ScaleEndDetails d) {
    if (!_c.viewing || _base == null) return;
    _base = null;
    final s = _c.scale;
    // A finger lifted from a pinch ends the gesture too, with the other
    // still down: no fling under it and no leaving the viewer yet, only the
    // page put back within bounds (the finger left takes it up again).
    final released = d.pointerCount == 0;
    if (s < 1.05 && released) {
      _fit();
      return;
    }
    if (s < 1 || s > _c.maxScale) {
      // Leaving the viewer is for the last finger's release.
      _glideTo(s.clamp(1.0, _c.maxScale), _lastFocal, exit: released);
      return;
    }
    final (xl, xh) = ZoomMath.range(_viewport.width, _page.width * s);
    final (yl, yh) = ZoomMath.yRange(s, _page, _viewport, above: _above, below: _below);
    final v = _reduceMotion || !released ? Offset.zero : d.velocity.pixelsPerSecond;
    final spring = SpringDescription.withDampingRatio(mass: 0.5, stiffness: 100, ratio: 1.1);
    // Positions as a scroll view counts them, the opposite way to the page.
    Simulation axis(double t, double v, double lo, double hi) =>
        BouncingScrollSimulation(position: -t, velocity: -v, leadingExtent: -hi, trailingExtent: -lo, spring: spring, tolerance: const Tolerance(distance: 0.5, velocity: 5));
    _run(_Fling(s, axis(_c.offset.dx, v.dx, xl, xh), axis(_c.offset.dy, v.dy, yl, yh)));
  }

  // Taps, counted by hand: a double-tap recogniser would hold every single
  // tap on a phrase back until it was sure no second one was coming.
  final _downs = <int, (Offset, Duration)>{};
  int _pointersThisPress = 0;
  bool _movedThisPress = false;
  (Duration, Offset)? _lastTap;

  void _onDown(PointerDownEvent e) {
    // A finger stops a fling, as in any scrolling view; a zoom under way
    // (from a button, say) runs on until a drag takes the page up.
    if (_c.viewing && _motion is _Fling) _stop();
    if (_downs.isEmpty) {
      _pointersThisPress = 0;
      _movedThisPress = false;
    }
    _pointersThisPress++;
    _downs[e.pointer] = (e.position, e.timeStamp);
  }

  void _onMove(PointerMoveEvent e) {
    final down = _downs[e.pointer];
    if (down != null && (e.position - down.$1).distance > kTouchSlop) _movedThisPress = true;
  }

  void _onUp(PointerUpEvent e) {
    final down = _downs.remove(e.pointer);
    if (down == null || _downs.isNotEmpty) return;
    // The last finger up with the page at about fit (a pinch whose fingers
    // came off one by one, which ends no gesture at the last): out.
    if (_c.viewing && _c.scale <= 1.05) {
      if (_motion == null) {
        _fit();
      } else {
        _afterMotion ??= _settleOrExitTearOff;
      }
    }
    final held = e.timeStamp - down.$2;
    if (_pointersThisPress != 1 || _movedThisPress || held > const Duration(milliseconds: 400)) {
      _lastTap = null;
      return;
    }
    final last = _lastTap;
    final window = Duration(milliseconds: e.kind == PointerDeviceKind.mouse ? 400 : 320);
    if (last != null && e.timeStamp - last.$1 < window && (e.position - last.$2).distance < 40) {
      _lastTap = null;
      _onDoubleTap(e.position);
    } else {
      _lastTap = (e.timeStamp, e.position);
    }
  }

  void _onCancel(PointerCancelEvent e) => _downs.remove(e.pointer);

  void _onDoubleTap(Offset global) {
    if (!(widget.doubleTap?.call() ?? true)) return;
    if (_c.viewing && _c.scale > 1.05) {
      _fit();
    } else {
      if (!_enter()) return;
      _glideTo(PageZoom.doubleTapScale, _local(global), duration: 0.28);
    }
  }

  void _onSignal(PointerSignalEvent e) {
    final resolver = GestureBinding.instance.pointerSignalResolver;
    if (e is PointerScaleEvent) {
      resolver.register(e, (ev) => _zoomDirect(_c.scale * (ev as PointerScaleEvent).scale, _local(ev.position)));
    } else if (e is PointerScrollEvent) {
      final keys = HardwareKeyboard.instance;
      if (keys.isControlPressed || keys.isMetaPressed) {
        resolver.register(e, (ev) {
          final dy = (ev as PointerScrollEvent).scrollDelta.dy;
          final at = _local(ev.position);
          // A trackpad pinch arrives as many small ctrl-wheel deltas: follow
          // them directly. A mouse notch is one large delta: a short glide.
          final delta = -dy / 500;
          delta.abs() < 0.06 ? _zoomDirect(_c.scale + delta, at) : _zoomBy(delta, at);
        });
      } else if (_c.viewing) {
        // Zoomed, the wheel and a trackpad's two fingers move the page.
        resolver.register(e, (ev) {
          var d = (ev as PointerScrollEvent).scrollDelta;
          if (keys.isShiftPressed && d.dx == 0) d = Offset(d.dy, 0);
          _stop();
          _set(_c.scale, _clamp(_c.offset - d, _c.scale));
        });
      }
    }
  }

  Widget _gestures({required bool eager, required Widget child}) => Listener(
    // In the viewer, a finger on a neighbour (outside the page, and taking
    // no taps of its own) still stops a fling and counts towards a
    // double-tap.
    behavior: eager ? HitTestBehavior.deferToChild : HitTestBehavior.translucent,
    onPointerDown: _onDown,
    onPointerMove: _onMove,
    onPointerUp: _onUp,
    onPointerCancel: _onCancel,
    onPointerSignal: _onSignal,
    child: RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: {
        if (eager)
          _EagerPinchRecognizer: GestureRecognizerFactoryWithHandlers<_EagerPinchRecognizer>(
            () => _EagerPinchRecognizer(debugOwner: this),
            (r) => r
              ..onStart = _onScaleStart
              ..onUpdate = _onScaleUpdate
              ..onEnd = _onScaleEnd,
          )
        else
          ScaleGestureRecognizer: GestureRecognizerFactoryWithHandlers<ScaleGestureRecognizer>(
            () => ScaleGestureRecognizer(debugOwner: this),
            (r) => r
              ..onStart = _onScaleStart
              ..onUpdate = _onScaleUpdate
              ..onEnd = _onScaleEnd,
          ),
      },
      child: child,
    ),
  );

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    return LayoutBuilder(
        builder: (context, box) {
          // Another size (the phone turned) is another page in the viewer.
          if (box.biggest != _page) _refresh();
          _page = box.biggest;
          final viewing = _c.viewing;
          return Stack(
            children: [
              Positioned.fill(
                child: _gestures(
                  // The slot keeps its recogniser while the viewer is open: a
                  // pinch that began here is still delivered here until it ends.
                  eager: true,
                  child: viewing
                      // Under the viewer; the page itself is up there.
                      ? ColoredBox(color: paper.bg)
                      : Stack(
                          children: [
                            Positioned.fill(child: _sceneAt(context, box.biggest)),
                            if (widget.foreground != null) Positioned.fill(child: widget.foreground!(context)),
                          ],
                        ),
                ),
              ),
              // The controls are outside the page's own pointer handling, so
              // clicks on them are not counted towards a double-tap.
              if (!viewing) ...[
                PositionedDirectional(
                  top: 8,
                  end: 8,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ?widget.topEnd,
                      if (widget.topEnd != null) const SizedBox(height: 6),
                      ZoomButton(icon: Icons.zoom_in, tooltip: context.t.zoomIn, onPressed: () => _zoomBy(PageZoom.doubleTapScale - 1, null)),
                    ],
                  ),
                ),
                // Clear of the controls in the corner.
                if (widget.hint case final hint?) Positioned(top: 10, left: 12, right: 64, child: Center(child: _Hint(hint))),
              ],
            ],
          );
        },
    );
  }

  final _sceneKey = GlobalKey(debugLabel: 'page-zoom-scene');

  /// The scene, the same element in either place.
  Widget _sceneAt(BuildContext context, Size size) => KeyedSubtree(
    key: _sceneKey,
    // Not on e-ink: Flutter would raster-cache the scene as a bitmap at its
    // zoomed size (~58 MB at 3x), more than a Kindle has to spare.
    child: Eink.enabled
        ? SizedBox.fromSize(size: size, child: widget.scene(context, size))
        : RepaintBoundary(
            child: SizedBox.fromSize(size: size, child: widget.scene(context, size)),
          ),
  );

  /// The scene with its neighbours above and below it, beyond its bounds
  /// (they take no taps: the reader moves on to one to use it).
  Widget _withNeighbours(Widget scene) {
    final n = widget.neighbours;
    if (n == null || (n.before == null && n.after == null)) return scene;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        scene,
        if (n.before case final before?)
          Positioned(
            left: 0,
            width: _page.width,
            top: -(_heightOf(before) + _gap),
            height: _heightOf(before),
            child: IgnorePointer(child: ExcludeSemantics(child: RepaintBoundary(child: Builder(builder: before.builder)))),
          ),
        if (n.after case final after?)
          Positioned(
            left: 0,
            width: _page.width,
            top: _page.height + _gap,
            height: _heightOf(after),
            child: IgnorePointer(child: ExcludeSemantics(child: RepaintBoundary(child: Builder(builder: after.builder)))),
          ),
      ],
    );
  }

  Widget _viewer(BuildContext context) {
    final paper = Paper.of(context);
    final t = context.t;
    return Positioned.fill(
      // Only the viewer is read while it is open, not the list beneath it.
      child: BlockSemantics(
        child: LayoutBuilder(
          builder: (context, box) {
            final size = box.biggest;
            if (size != _viewport && _c.viewing) {
              // The reading area changed (a bar, the panel): keep the page
              // within it.
              _viewport = size;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && _c.viewing && _base == null && _motion == null) _set(_c.scale, _clamp(_c.offset, _c.scale));
              });
            }
            final scene = _sceneAt(context, _page);
            return ColoredBox(
              color: paper.bg,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: ClipRect(
                      child: _gestures(
                        eager: false,
                        // The box spans the viewer, the page inside it goes
                        // past its edges: a transform tests taps wherever its
                        // child is, so the whole page takes them.
                        child: OverflowBox(
                          alignment: Alignment.topLeft,
                          minWidth: _page.width,
                          maxWidth: _page.width,
                          minHeight: _page.height,
                          maxHeight: _page.height,
                          child: ListenableBuilder(
                            listenable: _c,
                            builder: (context, child) => Transform(
                              transform: Matrix4.identity()
                                ..translateByDouble(_c.offset.dx, _c.offset.dy, 0, 1)
                                ..scaleByDouble(_c.scale, _c.scale, 1, 1),
                              child: child,
                            ),
                            child: _withNeighbours(scene),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (widget.foreground != null) Positioned.fill(child: widget.foreground!(context)),
                  if (widget.topEnd != null) PositionedDirectional(top: 8, end: 8, child: widget.topEnd!),
                  PositionedDirectional(
                    end: 10,
                    bottom: 14,
                    child: ListenableBuilder(
                      listenable: _c,
                      builder: (context, _) => Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (widget.onPrevious != null) ...[ZoomButton(icon: Icons.keyboard_arrow_up, tooltip: t.previousAmud, onPressed: widget.onPrevious), const SizedBox(height: 6)],
                          if (widget.onNext != null) ...[ZoomButton(icon: Icons.keyboard_arrow_down, tooltip: t.nextAmud, onPressed: widget.onNext), const SizedBox(height: 14)],
                          ZoomButton(icon: Icons.add, tooltip: t.zoomIn, onPressed: _c.scale >= _c.maxScale - 0.001 ? null : () => _zoomBy(0.5, null)),
                          const SizedBox(height: 6),
                          ZoomButton(icon: Icons.remove, tooltip: t.zoomOut, onPressed: () => _zoomBy(-0.5, null)),
                          const SizedBox(height: 6),
                          ZoomButton(icon: Icons.fit_screen_outlined, tooltip: t.fitPage, onPressed: _fit),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// A round control over the page: 44 points, the size a finger finds.
class ZoomButton extends StatelessWidget {
  const ZoomButton({super.key, required this.icon, required this.tooltip, required this.onPressed});
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      iconSize: 21,
      style: IconButton.styleFrom(
        backgroundColor: paper.panel.withValues(alpha: 0.92),
        foregroundColor: paper.fg,
        disabledBackgroundColor: paper.panel.withValues(alpha: 0.6),
        side: BorderSide(color: paper.border),
        fixedSize: const Size(44, 44),
        minimumSize: const Size(44, 44),
      ),
      icon: Icon(icon),
    );
  }
}

/// Says once how the page zooms, then fades.
class _Hint extends StatefulWidget {
  const _Hint(this.text);
  final String text;

  @override
  State<_Hint> createState() => _HintState();
}

class _HintState extends State<_Hint> {
  bool _shown = true;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(seconds: 5), () {
      if (mounted) setState(() => _shown = false);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: _shown ? 1 : 0,
        duration: const Duration(milliseconds: 600),
        child: DecoratedBox(
          decoration: BoxDecoration(color: paper.fg.withValues(alpha: 0.82), borderRadius: BorderRadius.circular(18)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Text(
              widget.text,
              textAlign: TextAlign.center,
              style: TextStyle(color: paper.bg, fontSize: 13.5, fontWeight: FontWeight.w500),
            ),
          ),
        ),
      ),
    );
  }
}
