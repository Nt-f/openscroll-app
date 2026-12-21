/// The acoustic model on Core ML (Apple Neural Engine), as the tracker's
/// [AcousticModel].
///
/// The model takes exactly 3 s (48000 samples), already normalised: one fixed
/// shape keeps the whole graph on the Neural Engine. [modelWindow] makes any
/// window fit: normalise over the real samples, pad on the left by whole
/// frames (so frame k still means samples 320k…), and drop the padding's
/// frames from the output. Scored in Python on the owner's readings, the
/// fixed window with padding tracks exactly as the free-length model does.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:readalong_coreml/readalong_coreml.dart';

import 'tracker.dart';

const modelSamples = 48000;

class ModelWindow {
  ModelWindow(this.input, this.dropFrames, this.frames);

  /// What the model gets: [modelSamples] samples.
  final Float32List input;

  /// Output frames to skip (the padding's), then frames to keep.
  final int dropFrames, frames;
}

/// Frames the model gives for [n] samples (wav2vec2's conv stack: 400-sample
/// receptive field, 320-sample stride).
int framesFor(int n) => n < 400 ? 0 : (n - 400) ~/ frameSamples + 1;

ModelWindow modelWindow(Float32List x) {
  final n = math.min(x.length, modelSamples);
  final input = Float32List(modelSamples);
  final pad = x.length >= modelSamples ? 0 : ((modelSamples - n) ~/ frameSamples) * frameSamples;
  var mean = 0.0;
  for (var i = 0; i < n; i++) {
    mean += x[i];
  }
  mean = n == 0 ? 0 : mean / n;
  var v = 0.0;
  for (var i = 0; i < n; i++) {
    final d = x[i] - mean;
    v += d * d;
  }
  final scale = 1 / math.sqrt((n == 0 ? 0 : v / n) + 1e-5);
  for (var i = 0; i < n; i++) {
    input[pad + i] = (x[i] - mean) * scale;
  }
  return ModelWindow(input, pad ~/ frameSamples, framesFor(n));
}

class CoreMlAcousticModel implements AcousticModel {
  CoreMlAcousticModel(this.id, {this.units = 'ane'});

  /// The loaded model (ReadAlongCoreML.load) and the units it runs on.
  final int id;
  final String units;

  @override
  int get blank => 0;

  /// The last run's own time on Core ML (prediction only), in ms.
  double lastMs = 0;

  @override
  Future<Emissions> run(Float32List audio, int start) async {
    final w = modelWindow(audio);
    final r = await ReadAlongCoreML.run(id, w.input);
    lastMs = r.ms;
    final frames = math.max(0, math.min(w.frames, r.frames - w.dropFrames));
    return Emissions(
      Float32List.sublistView(r.logp, w.dropFrames * r.classes, (w.dropFrames + frames) * r.classes),
      frames,
      r.classes,
    );
  }
}
