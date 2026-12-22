/// Core ML and the microphone for OpenScroll's read-along (iOS and macOS).
/// The Swift side is darwin/readalong_coreml/Sources/readalong_coreml/ReadAlongCoreMLPlugin.swift.
library;

import 'dart:typed_data';

import 'package:flutter/services.dart';

class CoreMlRun {
  CoreMlRun(this.logp, this.frames, this.classes, this.ms, [this.stageMs = const []]);
  final Float32List logp;
  final int frames, classes;
  final double ms;

  /// Each stage's time, of a chain.
  final List<double> stageMs;
}

abstract final class ReadAlongCoreML {
  static const _ch = MethodChannel('openscroll/readalong');
  static const _mic = EventChannel('openscroll/readalong/mic');

  /// Core ML can run the model here (iOS 17, macOS 14). False where the
  /// plugin is missing (other platforms).
  static Future<bool> available() async {
    try {
      return await _ch.invokeMethod<bool>('available') ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Compiles [package] (an .mlpackage) once; returns the .mlmodelc path and
  /// the time it took (0 when it was already compiled).
  static Future<(String, double)> compile(String package) async {
    final r = (await _ch.invokeMapMethod<String, Object?>('compile', {'path': package}))!;
    return (r['path']! as String, (r['ms']! as num).toDouble());
  }

  /// Loads a compiled model on [units]: "ane" (CPU + Neural Engine), "cpu", "gpu" or "all".
  static Future<(int, double)> load(String compiled, String units) async {
    final r = (await _ch.invokeMapMethod<String, Object?>('load', {'path': compiled, 'units': units}))!;
    return (r['id']! as int, (r['ms']! as num).toDouble());
  }

  static Future<CoreMlRun> run(int id, Float32List audio) async {
    final r = (await _ch.invokeMapMethod<String, Object?>('run', {'id': id, 'audio': audio}))!;
    return CoreMlRun(r['logp']! as Float32List, r['frames']! as int, r['classes']! as int, (r['ms']! as num).toDouble());
  }

  /// Runs [audio] (48000 samples) through the loaded stages [ids] in order:
  /// each one's output is the next one's input. The first takes the audio
  /// folded into rows, starting at [rowStarts]; the last gives logits, which
  /// come back as log-probs.
  static Future<CoreMlRun> runChain(List<int> ids, Float32List audio, List<int> rowStarts) async {
    final r = (await _ch.invokeMapMethod<String, Object?>('runChain', {'ids': ids, 'audio': audio, 'rowStarts': rowStarts}))!;
    return CoreMlRun(r['logp']! as Float32List, r['frames']! as int, r['classes']! as int, (r['ms']! as num).toDouble(),
        [for (final m in r['stageMs']! as List) (m as num).toDouble()]);
  }

  /// The device's model name and system, for the report; empty if unknown.
  static Future<String> device() async {
    try {
      return await _ch.invokeMethod<String>('device') ?? '';
    } catch (_) {
      return '';
    }
  }

  /// Where each op of the model would run on [units] (iOS 17.4 / macOS 14.4):
  /// {ops, byDevice: {ane, gpu, cpu, none}, cost: {...}, offAne: [...]}, or {unavailable: why}.
  static Future<Map<String, Object?>> plan(String compiled, String units) async =>
      (await _ch.invokeMapMethod<String, Object?>('plan', {'path': compiled, 'units': units})) ?? const {};

  /// One run on zeros of the model's own input shape: milliseconds and the
  /// output shapes: a loaded model's first run, which prepares it.
  static Future<(double, String)> runZeros(int id) async {
    final r = (await _ch.invokeMapMethod<String, Object?>('runZeros', {'id': id}))!;
    return ((r['ms']! as num).toDouble(), '${r['outputs']}');
  }

  /// The native watchdog: the most the main thread and a background thread
  /// have been late, in seconds, the thermal state (0 nominal to 3 critical)
  /// and, on iOS, the memory left to the app in MB. Empty where unsupported.
  static Future<Map<String, Object?>> health() async {
    try {
      return await _ch.invokeMapMethod<String, Object?>('health') ?? const {};
    } on MissingPluginException {
      return const {};
    } on PlatformException {
      return const {};
    }
  }

  /// Keeps the screen from locking (iOS) while [on]: reading aloud leaves
  /// it untouched, and a locked phone stops the app.
  static Future<void> keepAwake(bool on) async {
    try {
      await _ch.invokeMethod('keepAwake', {'on': on});
    } on MissingPluginException {
      // not on this platform
    } on PlatformException {
      // nor here
    }
  }

  static Future<void> unload(int id) => _ch.invokeMethod('unload', {'id': id});

  static Future<bool> micPermission() async => await _ch.invokeMethod<bool>('micPermission') ?? false;

  /// 16 kHz mono audio while listened to.
  static Stream<Float32List> microphone() => _mic.receiveBroadcastStream().map((e) => e as Float32List);
}
