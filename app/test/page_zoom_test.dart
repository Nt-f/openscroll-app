import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openscroll/ui/reader/page_views.dart' show DafSteps;
import 'package:openscroll/ui/reader/page_zoom.dart';
import 'package:openscroll/ui/theme.dart';

// A page in a scrolling list, as the reader lays out a traditional page: a
// block above it, the page at 400 × 615, more below. The reading area is
// under a 50-point bar, so the viewer's coordinates are not the screen's.
const _bar = 50.0;
const _above = 120.0;
const _pageW = 400.0, _pageH = 400 / 0.65;

class _Harness {
  _Harness({this.reduceMotion = false, this.neighbours = false});
  final bool reduceMotion;

  /// With an amud after this one, drawn under it in the viewer.
  final bool neighbours;
  final reached = <(int, double, Offset)>[];
  final zoom = PageZoomController();
  final list = ScrollController();
  final taps = <String>[];
  int toggles = 0;
  bool doubleTap = true;

  Widget build() => MaterialApp(
    theme: buildTheme(Paper.light(0), Brightness.light),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
      child: child!,
    ),
    home: Scaffold(
      body: Column(
        children: [
          Semantics(
            label: 'bar',
            child: const SizedBox(height: _bar, width: double.infinity),
          ),
          Expanded(
            child: Semantics(
              container: true,
              child: Overlay.wrap(
                child: ListView(
                  controller: list,
                  padding: EdgeInsets.zero,
                  children: [
                    Semantics(
                      label: 'above',
                      child: const SizedBox(height: _above),
                    ),
                    AspectRatio(
                      aspectRatio: 0.65,
                      child: PageZoom(
                        controller: zoom,
                        doubleTap: () => doubleTap,
                        neighbours: neighbours
                            ? PageNeighbours(
                                after: PageNeighbour(aspect: 0.65, builder: (_) => const ColoredBox(key: ValueKey('next amud'), color: Color(0xffdddddd))),
                                onReach: (delta, scale, offset) => reached.add((delta, scale, offset)),
                              )
                            : null,
                        topEnd: IconButton(tooltip: 'Toggle', onPressed: () => toggles++, icon: const Icon(Icons.notes)),
                        scene: (context, size) => Stack(
                          children: [
                            const Positioned.fill(child: ColoredBox(color: Color(0xffeeeeee))),
                            // A "phrase" 40 × 20 at (200, 300) on the scene.
                            Positioned(
                              left: 200,
                              top: 300,
                              width: 40,
                              height: 20,
                              child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => taps.add('phrase')),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 1500),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

Future<_Harness> _pump(WidgetTester tester, {double height = 800, bool reduceMotion = false, bool neighbours = false}) async {
  tester.view
    ..physicalSize = Size(400, height)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final h = _Harness(reduceMotion: reduceMotion, neighbours: neighbours);
  await tester.pumpWidget(h.build());
  return h;
}

/// Where a scene point is on screen at fit (the list not scrolled).
Offset _atFit(Offset scene) => scene + const Offset(0, _bar + _above);

/// Where a scene point is on screen in the open viewer.
Offset _inViewer(PageZoomController z, Offset scene) => z.offset + scene * z.scale + const Offset(0, _bar);

var _clock = Duration.zero;

/// A tap with real timestamps, which the page's own double-tap counting
/// reads; [gap] after the last.
Future<void> _tap(WidgetTester tester, Offset at, {Duration gap = const Duration(seconds: 2)}) async {
  _clock += gap;
  final g = await tester.createGesture();
  await g.down(at, timeStamp: _clock);
  _clock += const Duration(milliseconds: 60);
  await g.up(timeStamp: _clock);
  await tester.pump();
}

Future<void> _doubleTap(WidgetTester tester, Offset at) async {
  await _tap(tester, at);
  await _tap(tester, at, gap: const Duration(milliseconds: 120));
  await tester.pumpAndSettle();
}

void main() {
  group('the arithmetic', () {
    test('a page smaller than the viewer may lie anywhere inside it; a larger one covers it', () {
      expect(ZoomMath.range(700, 600), (0.0, 100.0));
      expect(ZoomMath.range(700, 1000), (-300.0, 0.0));
      expect(ZoomMath.clamp(const Offset(50, 50), 2, const Size(400, 600), const Size(400, 700)), const Offset(0, 0));
      expect(ZoomMath.clamp(const Offset(-900, -900), 2, const Size(400, 600), const Size(400, 700)), const Offset(-400, -500));
    });

    test('the pages above and below add to where the page may be moved', () {
      // 600 tall at 2x in a 700 viewer: its top from -500 to 0 alone; with
      // 300 above and 100 below, from -700 to 600.
      expect(ZoomMath.clamp(const Offset(0, 900), 2, const Size(400, 600), const Size(400, 700), above: 300, below: 100), const Offset(0, 600));
      expect(ZoomMath.clamp(const Offset(0, -900), 2, const Size(400, 600), const Size(400, 700), above: 300, below: 100), const Offset(0, -700));
    });

    test('a phrase is brought into view by the least move, never a zoom', () {
      // A phone's viewer, clear of its buttons.
      const room = Rect.fromLTRB(16, 52, 374, 780);
      // On screen with room for its tooltip over it: nothing moves.
      expect(ZoomMath.leastPan(const Rect.fromLTWH(100, 300, 120, 30), room, above: 90), Offset.zero);
      // Its tooltip would run off the top: down just that far, not centred.
      expect(ZoomMath.leastPan(const Rect.fromLTWH(100, 100, 120, 30), room, above: 90), const Offset(0, 42));
      // Off the right edge: in just that far.
      expect(ZoomMath.leastPan(const Rect.fromLTWH(300, 300, 120, 30), room), const Offset(-46, 0));
      // At 3x, a line of the Gemara as wide as its column (525 wide on a
      // 390 screen): its start (the right-hand end) shown, nothing zoomed.
      expect(ZoomMath.leastPan(const Rect.fromLTWH(-200, 300, 525, 30), room), const Offset(49, 0));
      // Below the foot: up just that far.
      expect(ZoomMath.leastPan(const Rect.fromLTWH(100, 800, 120, 30), room, above: 90), const Offset(0, -50));
    });

    test('a focal zoom keeps the point under the fingers', () {
      const t = Offset(-30, -40), f = Offset(120, 200);
      final scene = (f - t) / 1.5;
      final t2 = ZoomMath.focalZoom(t, 1.5, 3, f);
      expect(t2 + scene * 3, offsetMoreOrLessEquals(f));
    });

    test('the rubber band gives less the further it is pulled, never more than the viewer', () {
      final a = ZoomMath.rubber(50, 400), b = ZoomMath.rubber(100, 400), c = ZoomMath.rubber(10000, 400);
      expect(a, greaterThan(0));
      expect(a, lessThan(50));
      expect(b - a, lessThan(a));
      expect(c, lessThan(400));
      expect(ZoomMath.rubber(-50, 400), -a);
      expect(ZoomMath.rubber(0, 400), 0);
    });
  });

  group('the page zooms like a map', () {
    testWidgets('a double-tap opens the viewer at 2.5× about the tap; another fits it back, the list where it was', (tester) async {
      final h = await _pump(tester);
      const scene = Offset(200, 260);
      await _doubleTap(tester, _atFit(scene));
      expect(h.zoom.viewing, isTrue);
      expect(h.zoom.scale, closeTo(PageZoom.doubleTapScale, 1e-6));
      // The point tapped is still under the finger.
      expect(_inViewer(h.zoom, scene), offsetMoreOrLessEquals(_atFit(scene), epsilon: 0.5));

      await _doubleTap(tester, _atFit(scene));
      expect(h.zoom.viewing, isFalse);
      expect(h.zoom.scale, 1);
      expect(h.list.offset, 0);
      expect(find.byType(PageZoom), findsOneWidget);
    });

    testWidgets('no double-tap zoom while reader mode takes double-taps', (tester) async {
      final h = await _pump(tester)
        ..doubleTap = false;
      await _doubleTap(tester, _atFit(const Offset(200, 260)));
      expect(h.zoom.viewing, isFalse);
    });

    testWidgets('one finger moves the zoomed page every way, and the list does not scroll', (tester) async {
      final h = await _pump(tester);
      await _doubleTap(tester, _atFit(const Offset(200, 260)));
      final before = h.zoom.offset;

      final g = await tester.startGesture(const Offset(200, 400));
      for (var i = 0; i < 20; i++) {
        await g.moveBy(const Offset(-4, -6));
        await tester.pump();
      }
      final moved = h.zoom.offset - before;
      // The slop before a drag is taken off the start of it.
      expect(moved.dx, inInclusiveRange(-80, -50));
      expect(moved.dy, inInclusiveRange(-120, -80));
      await g.up();
      await tester.pumpAndSettle();
      expect(h.list.offset, 0);
      expect(h.zoom.viewing, isTrue);
    });

    testWidgets('a fling carries on after the finger lifts, and stops inside the page', (tester) async {
      final h = await _pump(tester);
      await _doubleTap(tester, _atFit(const Offset(200, 260)));
      await tester.flingFrom(const Offset(200, 500), const Offset(-30, -120), 1500);
      final released = h.zoom.offset;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(h.zoom.offset.dy, lessThan(released.dy - 5));
      await tester.pumpAndSettle();
      final z = h.zoom;
      final settled = ZoomMath.clamp(z.offset, z.scale, const Size(_pageW, _pageH), z.viewport);
      expect(z.offset, offsetMoreOrLessEquals(settled, epsilon: 0.6));
      expect(h.list.offset, 0);
    });

    testWidgets('dragged past the edge, the page gives like a rubber band and springs back', (tester) async {
      final h = await _pump(tester);
      await _doubleTap(tester, _atFit(const Offset(100, 100)));
      final g = await tester.startGesture(const Offset(200, 400));
      for (var i = 0; i < 30; i++) {
        await g.moveBy(const Offset(20, 0));
        await tester.pump();
      }
      // Pulled 600 to the right from wherever it was: past the left edge (0),
      // but by much less than the pull.
      expect(h.zoom.offset.dx, greaterThan(0));
      expect(h.zoom.offset.dx, lessThan(300));
      await g.up();
      await tester.pumpAndSettle();
      expect(h.zoom.offset.dx, closeTo(0, 0.6));
    });

    testWidgets('a pinch begun in the list opens the viewer and goes on in it, about its focal point', (tester) async {
      final h = await _pump(tester);
      const mid = Offset(200, 260);
      final focal = _atFit(mid);
      final a = await tester.startGesture(focal - const Offset(40, 0), pointer: 1);
      final b = await tester.startGesture(focal + const Offset(40, 0), pointer: 2);
      for (var i = 0; i < 10; i++) {
        await a.moveBy(const Offset(-6, 0));
        await b.moveBy(const Offset(6, 0));
        await tester.pump();
      }
      expect(h.zoom.viewing, isTrue);
      // Spread from 80 to 200 apart: 2.5×, give or take the first step that
      // opened the viewer.
      expect(h.zoom.scale, inInclusiveRange(2.0, 2.6));
      // The point between the fingers stays between them, within what the
      // test's one-finger-at-a-time moves throw it off by.
      expect(_inViewer(h.zoom, mid), offsetMoreOrLessEquals(focal, epsilon: 8));
      // Both fingers moving together pan as they pinch.
      for (var i = 0; i < 5; i++) {
        await a.moveBy(const Offset(0, -10));
        await b.moveBy(const Offset(0, -10));
        await tester.pump();
      }
      expect(_inViewer(h.zoom, mid).dy, closeTo(focal.dy - 50, 3));
      await a.up();
      await b.up();
      await tester.pumpAndSettle();
      expect(h.zoom.viewing, isTrue);
      expect(h.list.offset, 0);
    });

    testWidgets('a finger lifted from a pinch does not fling the page under the other', (tester) async {
      final h = await _pump(tester);
      final focal = _atFit(const Offset(200, 260));
      var t = const Duration(seconds: 30);
      final a = await tester.createGesture(pointer: 1);
      final b = await tester.createGesture(pointer: 2);
      await a.down(focal - const Offset(40, 0), timeStamp: t);
      await b.down(focal + const Offset(40, 0), timeStamp: t);
      // A quick spread that also sweeps upwards: a fast focal point.
      for (var i = 0; i < 10; i++) {
        t += const Duration(milliseconds: 16);
        await a.moveBy(const Offset(-8, -12), timeStamp: t);
        await b.moveBy(const Offset(8, -12), timeStamp: t);
        await tester.pump();
      }
      expect(h.zoom.viewing, isTrue);
      t += const Duration(milliseconds: 16);
      await a.up(timeStamp: t);
      await tester.pump();
      final held = h.zoom.offset;
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      expect(h.zoom.offset, offsetMoreOrLessEquals(held, epsilon: 1));
      await b.up(timeStamp: t + const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(h.zoom.viewing, isTrue);
    });

    testWidgets('with reduced motion, a double-tap jumps in and out without gliding', (tester) async {
      final h = await _pump(tester, reduceMotion: true);
      await _tap(tester, _atFit(const Offset(200, 260)));
      await _tap(tester, _atFit(const Offset(200, 260)), gap: const Duration(milliseconds: 120));
      // No frames pumped beyond the tap's own: already there.
      expect(h.zoom.scale, closeTo(PageZoom.doubleTapScale, 1e-6));
      await _tap(tester, _atFit(const Offset(200, 260)));
      await _tap(tester, _atFit(const Offset(200, 260)), gap: const Duration(milliseconds: 120));
      expect(h.zoom.viewing, isFalse);
    });

    testWidgets('pinched back to fit, the page returns to the list', (tester) async {
      final h = await _pump(tester);
      await _doubleTap(tester, _atFit(const Offset(200, 260)));
      final a = await tester.startGesture(const Offset(100, 400), pointer: 1);
      final b = await tester.startGesture(const Offset(300, 400), pointer: 2);
      for (var i = 0; i < 10; i++) {
        await a.moveBy(const Offset(9, 0));
        await b.moveBy(const Offset(-9, 0));
        await tester.pump();
      }
      await a.up();
      await b.up();
      await tester.pumpAndSettle();
      expect(h.zoom.viewing, isFalse);
      expect(h.list.offset, 0);
    });

    testWidgets('a tap on a phrase finds it under the zoom, and not where it was at fit', (tester) async {
      final h = await _pump(tester);
      const phrase = Offset(220, 310);
      await _doubleTap(tester, _atFit(const Offset(200, 260)));
      // Where the phrase was in the list: another part of the page now.
      await _tap(tester, _atFit(phrase));
      expect(h.taps, isEmpty);
      await _tap(tester, _inViewer(h.zoom, phrase));
      expect(h.taps, ['phrase']);
    });

    testWidgets('ctrl + wheel zooms at the cursor; the plain wheel then pans', (tester) async {
      final h = await _pump(tester);
      final at = _atFit(const Offset(200, 260));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      for (var i = 0; i < 10; i++) {
        tester.binding.handlePointerEvent(PointerScrollEvent(position: at, scrollDelta: const Offset(0, -20)));
        await tester.pump();
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(h.zoom.viewing, isTrue);
      expect(h.zoom.scale, closeTo(1.4, 1e-6));
      // Under the cursor across; up and down as far as the page's edges
      // allow (it starts below a block of the list, and may not leave a gap
      // over itself once larger than the viewer).
      expect(_inViewer(h.zoom, const Offset(200, 260)).dx, closeTo(at.dx, 0.5));
      expect(h.zoom.offset, ZoomMath.clamp(h.zoom.offset, h.zoom.scale, const Size(_pageW, _pageH), h.zoom.viewport));
      expect(_inViewer(h.zoom, const Offset(200, 260)).dy, lessThan(at.dy));

      final before = h.zoom.offset;
      tester.binding.handlePointerEvent(PointerScrollEvent(position: at, scrollDelta: const Offset(10, 40)));
      await tester.pump();
      expect(h.zoom.offset, offsetMoreOrLessEquals(before - const Offset(10, 40)));
      expect(h.list.offset, 0);
    });

    testWidgets('the controls zoom in and out in steps and fit', (tester) async {
      final h = await _pump(tester);
      await tester.tap(find.byTooltip('Zoom in'));
      await tester.pumpAndSettle();
      expect(h.zoom.viewing, isTrue);
      expect(h.zoom.scale, closeTo(2.5, 1e-6));
      await tester.tap(find.byTooltip('Zoom in').last);
      await tester.pumpAndSettle();
      expect(h.zoom.scale, closeTo(3, 1e-6));
      await tester.tap(find.byTooltip('Zoom out'));
      await tester.pumpAndSettle();
      expect(h.zoom.scale, closeTo(2.5, 1e-6));
      await tester.tap(find.byTooltip('Fit the page'));
      await tester.pumpAndSettle();
      expect(h.zoom.viewing, isFalse);
      expect(h.list.offset, 0);
    });

    testWidgets('never past 5×', (tester) async {
      final h = await _pump(tester);
      for (var i = 0; i < 12; i++) {
        h.zoom.zoomBy(0.5);
        await tester.pump(const Duration(milliseconds: 30));
      }
      await tester.pumpAndSettle();
      expect(h.zoom.scale, 5);
    });

    testWidgets('reveal pans the open viewer to a rectangle of the page', (tester) async {
      final h = await _pump(tester);
      expect(h.zoom.reveal(const Rect.fromLTWH(10, 500, 40, 20)), isFalse);
      await _doubleTap(tester, _atFit(const Offset(300, 60)));
      const target = Rect.fromLTWH(10, 500, 40, 20);
      expect(h.zoom.reveal(target), isTrue);
      await tester.pumpAndSettle();
      final shown = h.zoom.place(target);
      expect(shown.left, greaterThanOrEqualTo(0));
      expect(shown.bottom, lessThanOrEqualTo(h.zoom.viewport.height));
      expect(h.list.offset, 0);
    });

    testWidgets('fit after moving far down a page brings that part of it up in the list', (tester) async {
      // A page taller than the reading area, as on a wide screen.
      final h = await _pump(tester, height: 500);
      await _doubleTap(tester, _atFit(const Offset(200, 100)));
      // To the foot of the page.
      h.zoom.reveal(const Rect.fromLTWH(180, 600, 40, 10));
      await tester.pumpAndSettle();
      h.zoom.fit();
      await tester.pumpAndSettle();
      expect(h.zoom.viewing, isFalse);
      expect(h.list.offset, greaterThan(0));
    });

    testWidgets('while the viewer is open the list beneath is not read, the bar still is', (tester) async {
      final semantics = tester.ensureSemantics();
      await _pump(tester);
      expect(find.semantics.byLabel('above'), findsOne);
      await _doubleTap(tester, _atFit(const Offset(200, 260)));
      expect(find.semantics.byLabel('above'), findsNothing);
      expect(find.semantics.byLabel('bar'), findsOne);
      expect(find.byTooltip('Fit the page'), findsOne);
      semantics.dispose();
    });

    testWidgets('touched during the flight back to fit, the page still goes back to the list', (tester) async {
      final h = await _pump(tester);
      await _doubleTap(tester, _atFit(const Offset(200, 260)));
      h.zoom.fit();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(h.zoom.viewing, isTrue);
      // A finger lands on the page as it shrinks, and drags.
      final g = await tester.startGesture(const Offset(200, 400));
      for (var i = 0; i < 6; i++) {
        await g.moveBy(const Offset(0, -10));
        await tester.pump();
      }
      await g.up();
      await tester.pumpAndSettle();
      expect(h.zoom.viewing, isFalse);
      expect(h.zoom.scale, 1);
    });

    testWidgets('a double-click on the zoom-in button zooms in once, and does not fly back', (tester) async {
      final h = await _pump(tester);
      final button = tester.getCenter(find.byTooltip('Zoom in'));
      await _tap(tester, button);
      // The zoom under way when the second click comes.
      await tester.pump(const Duration(milliseconds: 120));
      await _tap(tester, button, gap: const Duration(milliseconds: 120));
      await tester.pumpAndSettle();
      expect(h.zoom.viewing, isTrue);
      expect(h.zoom.scale, closeTo(PageZoom.doubleTapScale, 1e-6));
    });

    testWidgets('a double-click on a control over the page does not zoom', (tester) async {
      final h = await _pump(tester);
      final button = tester.getCenter(find.byTooltip('Toggle'));
      await _tap(tester, button);
      await _tap(tester, button, gap: const Duration(milliseconds: 120));
      await tester.pumpAndSettle();
      expect(h.toggles, 2);
      expect(h.zoom.viewing, isFalse);
    });

    testWidgets('a finger lifted from a pinch gone below fit leaves the viewer open under the other', (tester) async {
      final h = await _pump(tester);
      await _doubleTap(tester, _atFit(const Offset(200, 260)));
      final a = await tester.startGesture(const Offset(80, 400), pointer: 11);
      final b = await tester.startGesture(const Offset(320, 400), pointer: 12);
      // From 240 apart to 40: far below fit.
      for (var i = 0; i < 10; i++) {
        await a.moveBy(const Offset(10, 0));
        await b.moveBy(const Offset(-10, 0));
        await tester.pump();
      }
      expect(h.zoom.scale, lessThan(1));
      await a.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 600));
      expect(h.zoom.viewing, isTrue);
      await b.up();
      await tester.pumpAndSettle();
      expect(h.zoom.viewing, isFalse);
    });

    testWidgets('zoomed, the page runs on into the next amud, and at rest there moves on to it', (tester) async {
      final h = await _pump(tester, neighbours: true);
      await _doubleTap(tester, _atFit(const Offset(200, 260)));
      expect(find.byKey(const ValueKey('next amud')), findsOneWidget);
      final s = h.zoom.scale;
      // Further down than the page alone would go: into the next amud.
      await tester.dragFrom(const Offset(200, 700), const Offset(0, -600));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 300));
      final (lo, _) = ZoomMath.range(750, _pageH * s);
      expect(h.zoom.offset.dy, lessThan(lo));
      // At rest with much of this page still in view: not yet.
      expect(h.reached, isEmpty);
      for (var i = 0; i < 2; i++) {
        await tester.dragFrom(const Offset(200, 700), const Offset(0, -600));
        await tester.pumpAndSettle();
      }
      expect(h.zoom.offset.dy + _pageH * s, lessThan(750 * PageZoom.reachShare));
      // Once at rest.
      await tester.pump(const Duration(milliseconds: 300));
      expect(h.reached, hasLength(1));
      final (delta, scale, offset) = h.reached.single;
      expect(delta, 1);
      expect(scale, s);
      // Its top-left corner where it is drawn under this page now.
      expect(offset, offsetMoreOrLessEquals(h.zoom.offset + Offset(0, (_pageH + _pageW * 0.025) * s)));
      expect(tester.getTopLeft(find.byKey(const ValueKey('next amud'))), offsetMoreOrLessEquals(offset + const Offset(0, _bar), epsilon: 0.5));
    });

    testWidgets('a double-tap on the next amud, zoomed, fits the page back', (tester) async {
      final h = await _pump(tester, neighbours: true);
      await _doubleTap(tester, _atFit(const Offset(200, 260)));
      await tester.dragFrom(const Offset(200, 700), const Offset(0, -600));
      await tester.pumpAndSettle();
      await tester.dragFrom(const Offset(200, 700), const Offset(0, -300));
      await tester.pumpAndSettle();
      final picture = tester.getRect(find.byKey(const ValueKey('next amud')));
      expect(picture.top, lessThan(600));
      await _doubleTap(tester, Offset(200, math.max(picture.top + 20, 100)));
      expect(h.zoom.viewing, isFalse);
    });

    testWidgets('moved on to the next amud: its viewer opens where its picture was, in the frame the first closes', (tester) async {
      tester.view
        ..physicalSize = const Size(400, 800)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final a = PageZoomController(), b = PageZoomController();
      final steps = DafSteps();
      addTearDown(steps.dispose);
      // As the amud's own page takes it up (DafPageView._takeCarry).
      steps.addListener(() {
        WidgetsBinding.instance.addPostFrameCallback((_) => steps.takeHandOff('b', b));
        WidgetsBinding.instance.scheduleFrame();
      });
      Widget page(PageZoomController z, Key key, {PageNeighbours? n}) => AspectRatio(
        aspectRatio: 0.65,
        child: PageZoom(controller: z, neighbours: n, scene: (context, size) => ColoredBox(key: key, color: const Color(0xffeeeeee))),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(Paper.light(0), Brightness.light),
          home: Scaffold(
            body: Overlay.wrap(
              child: ListView(
                padding: EdgeInsets.zero,
                children: [
                  page(
                    a,
                    const ValueKey('a'),
                    n: PageNeighbours(
                      after: PageNeighbour(aspect: 0.65, builder: (_) => const ColoredBox(key: ValueKey('b picture'), color: Color(0xffdddddd))),
                      onReach: (delta, scale, offset) => steps.handOff('b', scale, offset),
                    ),
                  ),
                  page(b, const ValueKey('b')),
                  const SizedBox(height: 1500),
                ],
              ),
            ),
          ),
        ),
      );
      await _doubleTap(tester, const Offset(200, 260));
      expect(a.viewing, isTrue);
      steps.viewer = a;
      for (var i = 0; i < 3; i++) {
        await tester.dragFrom(const Offset(200, 700), const Offset(0, -600));
        await tester.pumpAndSettle();
      }
      final picture = tester.getTopLeft(find.byKey(const ValueKey('b picture')));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 60));
        expect(a.viewing || b.viewing, isTrue, reason: 'a frame with neither open');
      }
      expect(b.viewing, isTrue);
      expect(a.viewing, isFalse);
      expect(b.scale, closeTo(PageZoom.doubleTapScale, 1e-6));
      expect(tester.getTopLeft(find.byKey(const ValueKey('b'))), offsetMoreOrLessEquals(picture, epsilon: 0.5));
      // The fallback that would have closed the first viewer does nothing now.
      await tester.pump(const Duration(seconds: 3));
      expect(b.viewing, isTrue);
    });

    testWidgets('without a next amud, the page stops at its foot as before', (tester) async {
      final h = await _pump(tester);
      await _doubleTap(tester, _atFit(const Offset(200, 260)));
      for (var i = 0; i < 3; i++) {
        await tester.dragFrom(const Offset(200, 700), const Offset(0, -600));
        await tester.pumpAndSettle();
      }
      final (lo, _) = ZoomMath.range(750, _pageH * h.zoom.scale);
      expect(h.zoom.offset.dy, closeTo(lo, 0.5));
    });

    testWidgets('moved on to the next amud, the viewer stays open until that one opens, and opens exactly there', (tester) async {
      final h = await _pump(tester);
      await _doubleTap(tester, _atFit(const Offset(200, 260)));
      final steps = DafSteps()..viewer = h.zoom;
      addTearDown(steps.dispose);
      steps.handOff('next.xml', 2.5, const Offset(-100, -300));
      expect(h.zoom.viewing, isTrue, reason: 'nothing flashes between the two');
      expect(steps.carry?.exact, isTrue);
      expect(steps.carry?.offset, const Offset(-100, -300));
      expect(steps.carry?.from, h.zoom);
      // However long the next amud takes to come (its files still being
      // fetched), the page being looked at is not taken away meanwhile.
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(h.zoom.viewing, isTrue);
    });

    testWidgets('a viewer opened exactly where the one before drew it', (tester) async {
      final h = await _pump(tester);
      h.zoom.open(2.5, exact: const Offset(-100, -300));
      await tester.pump();
      expect(h.zoom.scale, 2.5);
      expect(h.zoom.offset, const Offset(-100, -300));
    });

    testWidgets('no zoom is carried to the next amud from a page at fit, and none opens there at fit', (tester) async {
      final h = await _pump(tester);
      final steps = DafSteps()..viewer = h.zoom;
      addTearDown(steps.dispose);
      // At (or flying back to) fit: the page is only closed.
      expect(steps.carryTo('next.xml'), isTrue);
      expect(steps.carry, isNull);
      h.zoom.open(1.02);
      await tester.pump();
      expect(h.zoom.viewing, isFalse);
      h.zoom.open(2);
      await tester.pump();
      expect(h.zoom.viewing, isTrue);
    });
  });
}
