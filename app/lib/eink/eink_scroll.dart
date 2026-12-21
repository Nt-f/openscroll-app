import 'dart:ui' show PointerDeviceKind;

import 'package:material_ui/material_ui.dart';

/// Scrolling for e-ink: no glow or stretch at the ends, no scrollbar fading
/// in and out, and no momentum. The content follows the finger and stops
/// where the finger lifts: a fling is a dozen panel refreshes of blur.
class EinkScrollBehavior extends MaterialScrollBehavior {
  const EinkScrollBehavior();

  @override
  Widget buildOverscrollIndicator(BuildContext context, Widget child, ScrollableDetails details) => child;

  @override
  Widget buildScrollbar(BuildContext context, Widget child, ScrollableDetails details) => child;

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) => const EinkScrollPhysics();

  // A mouse drags too: the desktop preview of the Kindle has no touch.
  @override
  Set<PointerDeviceKind> get dragDevices => PointerDeviceKind.values.toSet();
}

/// Clamped at the ends, and no ballistic run-on after a drag.
class EinkScrollPhysics extends ClampingScrollPhysics {
  const EinkScrollPhysics({super.parent});

  @override
  EinkScrollPhysics applyTo(ScrollPhysics? ancestor) => EinkScrollPhysics(parent: buildParent(ancestor));

  @override
  Simulation? createBallisticSimulation(ScrollMetrics position, double velocity) {
    // Out of range (content shrank under it): settle back, without a fling.
    if (position.outOfRange) return super.createBallisticSimulation(position, 0);
    return null;
  }
}

/// The scroll position of the first scrollable under [context]: for
/// widgets (scrollable_positioned_list) that keep theirs to themselves.
ScrollPosition? firstScrollPositionUnder(BuildContext context) {
  ScrollPosition? found;
  void visit(Element e) {
    if (found != null) return;
    if (e is StatefulElement && e.state is ScrollableState) {
      found = (e.state as ScrollableState).position;
      return;
    }
    e.visitChildElements(visit);
  }

  context.visitChildElements(visit);
  return found;
}

/// Where a page turn of [direction] (1 forward, -1 back) lands: a screen
/// on, less [overlap] so the last lines stay in view, within the content.
double pageTurnTarget({
  required double pixels,
  required double viewport,
  required double min,
  required double max,
  required int direction,
  double overlap = 56,
}) {
  final step = (viewport - overlap).clamp(viewport * 0.5, viewport);
  return (pixels + step * direction).clamp(min, max);
}
