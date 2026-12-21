import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// Lays out and paints widgets away from the screen, to photograph them for
/// a printout: a render tree of its own, outside the app's, so nothing shows
/// and nothing on screen is disturbed.
///
/// Fonts are the app's (they are loaded engine-wide), and the widgets get
/// whatever [wrap] gives them: theme, providers, localizations.
class Offscreen {
  Offscreen(this.view, {required this.wrap});
  final ui.FlutterView view;
  final Widget Function(Widget child) wrap;

  /// [child] laid out [width] wide (and [height] high, when given; else as
  /// high as it takes), photographed at [pixelRatio] pixels a unit.
  ///
  /// Waits for what the widgets fetch or decode as they build (a figure) to
  /// settle, up to [patience], before taking the picture.
  Future<({ui.Image image, Size size})> capture(
    Widget child, {
    required double width,
    double? height,
    required double pixelRatio,
    Duration patience = const Duration(milliseconds: 1500),
  }) async {
    var dirty = false;
    final boundary = RenderRepaintBoundary();
    final renderView = RenderView(
      view: view,
      configuration: ViewConfiguration(
        logicalConstraints: BoxConstraints.tight(Size(width, height ?? 60000)),
        physicalConstraints: BoxConstraints.tight(Size(width, height ?? 60000)),
      ),
      child: RenderPositionedBox(alignment: Alignment.topLeft, child: boundary),
    );
    final pipeline = PipelineOwner(onNeedVisualUpdate: () => dirty = true)..rootNode = renderView;
    renderView.prepareInitialFrame();
    final focus = FocusManager();
    final build = BuildOwner(focusManager: focus, onBuildScheduled: () => dirty = true);
    // With no height given, the child is laid out with no limit to its
    // height, so it takes what it needs: under a mere maximum, anything that
    // fills its space (an Align, a Center) took the whole stage.
    final tree = wrap(
      SizedBox(
        width: width,
        height: height,
        child: height != null
            ? child
            : Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [child]),
      ),
    );
    var element = RenderObjectToWidgetAdapter<RenderBox>(container: boundary, child: tree).attachToRenderTree(build);

    void flush() {
      build.buildScope(element);
      build.finalizeTree();
      pipeline.flushLayout();
      pipeline.flushCompositingBits();
      pipeline.flushPaint();
    }

    try {
      flush();
      // Settled once a few looks in a row find nothing left to do.
      final until = DateTime.now().add(patience);
      var quiet = 0;
      while (quiet < 3 && DateTime.now().isBefore(until)) {
        await Future<void>.delayed(const Duration(milliseconds: 16));
        if (dirty) {
          dirty = false;
          quiet = 0;
          flush();
        } else {
          quiet++;
        }
      }
      final size = boundary.size;
      final image = await boundary.toImage(pixelRatio: pixelRatio);
      return (image: image, size: size);
    } finally {
      // Let the widgets go (their states disposed, their futures let be).
      element = RenderObjectToWidgetAdapter<RenderBox>(container: boundary, child: const SizedBox.shrink()).attachToRenderTree(build, element);
      build.buildScope(element);
      build.finalizeTree();
      focus.dispose();
    }
  }
}

/// [image]'s pixels as grey, one byte each, and lets the image go.
Future<Uint8List> greyPixels(ui.Image image) async {
  final data = await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
  image.dispose();
  final rgba = data!.buffer.asUint8List();
  final grey = Uint8List(rgba.length ~/ 4);
  for (var i = 0, j = 0; j < grey.length; i += 4, j++) {
    // Over white: what is transparent prints as paper.
    final a = rgba[i + 3];
    final g = (rgba[i] * 77 + rgba[i + 1] * 150 + rgba[i + 2] * 29) >> 8;
    grey[j] = a == 255 ? g : 255 - (((255 - g) * a) ~/ 255);
  }
  return grey;
}
