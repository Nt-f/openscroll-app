// Read-along's startup against a fake Core ML plugin: a Neural Engine that
// never answers must not leave it "getting ready" for ever; it settles on the
// CPU once the wait runs out, and an engine that answers in time is used.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openscroll/core/readalong/coreml_model.dart';
import 'package:openscroll/core/readalong/model_files.dart';
import 'package:openscroll/core/readalong/words.dart';
import 'package:openscroll/state/read_along.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory support;
  // the reference the fake model answers with: a full 3 s window, 28 classes
  final frames = framesFor(modelSamples);
  final argmax = [for (var t = 0; t < frames; t++) t % 3 == 0 ? 0 : 1 + t % 27];
  final logp = [
    for (var t = 0; t < frames; t++) [for (var c = 0; c < 28; c++) c == argmax[t] ? -0.01 : -9.0],
  ];
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() async {
    support = await Directory.systemTemp.createTemp('readalong');
    final dir = Directory('${support.path}/readalong/$readAlongModel')..createSync(recursive: true);
    File('${dir.path}/check.pcm').writeAsBytesSync(Uint8List(modelSamples * 2));
    File('${dir.path}/check.json').writeAsStringSync(jsonEncode({'argmax': argmax, 'logp': logp}));
    File('${dir.path}/.complete').writeAsStringSync('x');
    messenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (c) async => support.path);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    ReadAlong.forgetAneLoad();
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(const MethodChannel('openscroll/readalong'), null);
    support.deleteSync(recursive: true);
  });

  Future<List<String>> fakePlugin({required bool aneAnswers, Set<String> hangs = const {}}) async {
    final calls = <String>[];
    final units = <int, String>{};
    var next = 1;
    final flat = Float32List.fromList([for (final row in logp) ...row]);
    messenger.setMockMethodCallHandler(const MethodChannel('openscroll/readalong'), (c) async {
      final a = (c.arguments as Map?) ?? const {};
      calls.add('${c.method}${a['units'] != null ? ' ${a['units']}' : ''}');
      switch (c.method) {
        case 'available':
        case 'micPermission':
          return true;
        case 'compile':
          return {'path': '${a['path']}c', 'ms': 1.0};
        case 'load':
          if (a['units'] == 'ane' && (!aneAnswers || hangs.any((h) => '${a['path']}'.contains(h)))) return Completer<Object?>().future; // the hang
          final id = next++;
          units[id] = a['units'] as String;
          return {'id': id, 'ms': 5.0};
        case 'run':
          return {'logp': flat, 'frames': frames, 'classes': 28, 'ms': units[a['id']] == 'ane' ? 20.0 : 150.0};
        case 'plan':
          return {'byDevice': {'ane': 10}};
        case 'unload':
          return null;
        case 'runZeros':
          return {'ms': 3.0, 'outputs': 'out [1, 149, 512]'};
      }
      return null;
    });
    return calls;
  }

  test('a Neural Engine that never loads: the CPU after the wait', () async {
    ReadAlong.aneTimeout = const Duration(milliseconds: 300);
    await setAneFailed(null); // asked for
    final calls = await fakePlugin(aneAnswers: false);
    final e = ReadAlong();
    final ok = await e.prepare().timeout(const Duration(seconds: 10));
    expect(ok, isTrue, reason: e.report());
    expect(e.units, 'cpu');
    expect(e.phase, ReadAlongPhase.idle);
    expect(e.stage, isNull);
    expect(calls.take(5), ['available', 'micPermission', 'compile', 'load cpu', 'run']);
    expect(e.report(), contains('Neural Engine: no answer'));
  });

  test('the Neural Engine is not tried until asked for; once it works, it is kept', () async {
    ReadAlong.aneTimeout = const Duration(seconds: 5);
    final calls = await fakePlugin(aneAnswers: true);
    final e = ReadAlong();
    expect(await e.prepare(), isTrue);
    expect(e.units, 'cpu');
    expect(calls, isNot(contains('load ane')));
    expect(e.aneSkipped, aneOffReason);
    expect(e.report(), contains('Neural Engine not tried: off unless asked for'));

    await e.retryAne();
    calls.clear();
    expect(await e.prepare(), isTrue);
    expect(e.units, 'ane');
    // it worked: the next start goes straight to it
    final again = ReadAlong();
    calls.clear();
    expect(await again.prepare(), isTrue);
    expect(again.units, 'ane');
    expect(calls, contains('load ane'));
  });

  test('a Neural Engine that answers: used, the CPU model let go', () async {
    ReadAlong.aneTimeout = const Duration(seconds: 5);
    await setAneFailed(null); // asked for
    final calls = await fakePlugin(aneAnswers: true);
    final e = ReadAlong();
    expect(await e.prepare(), isTrue, reason: e.report());
    expect(e.units, 'ane');
    expect(e.runMs, 20);
    expect(calls, contains('unload'));
    expect([for (final c in e.checks) c.units], ['cpu', 'ane']);
    expect(e.checks.every((c) => c.sane), isTrue);
  });

  test('a Neural Engine that timed out is not tried again until asked', () async {
    ReadAlong.aneTimeout = const Duration(milliseconds: 200);
    await setAneFailed(null); // asked for
    final calls = await fakePlugin(aneAnswers: false);
    expect(await ReadAlong().prepare(), isTrue);
    expect(await aneFailed(), startsWith('no answer in 0 s'));

    calls.clear();
    final again = ReadAlong();
    expect(await again.prepare(), isTrue);
    expect(calls, isNot(contains('load ane')), reason: 'skipped: it would only cost the wait again');
    expect(again.aneSkipped, isNotNull);
    expect(again.report(), contains('Neural Engine not tried'));

    await again.retryAne();
    expect(await aneFailed(), isNull);
    expect(again.aneSkipped, isNull);
    calls.clear();
    expect(await again.prepare(), isTrue);
    expect(calls, contains('load ane'), reason: 'asked for: tried again');
  });

  test('a session is recorded: the audio as heard, every step, the taps', () async {
    ReadAlong.aneTimeout = const Duration(seconds: 5);
    await fakePlugin(aneAnswers: true);
    // a microphone that sends 2 s of a tone in 0.1 s chunks
    final mic = StreamController<Float32List>();
    messenger.setMockStreamHandler(
      const EventChannel('openscroll/readalong/mic'),
      MockStreamHandler.inline(onListen: (_, sink) {
        mic.stream.listen(sink.success);
      }),
    );
    final e = ReadAlong();
    final words = readWords('אֵימָתַי קוֹרִין אֶת שְׁמַע');
    await e.start([for (final w in words) w.slots], texts: [for (final w in words) w.text]);
    expect(e.hasRecording, isFalse);
    for (var i = 0; i < 20; i++) {
      mic.add(Float32List.fromList([for (var j = 0; j < 1600; j++) 0.3 * ((j ~/ 20).isEven ? 1 : -1)]));
      await pumpEventQueue();
    }
    e.resync(2);
    await e.stop();
    expect(e.hasRecording, isTrue, reason: 'kept after stopping, to share');
    final zip = ZipDecoder().decodeBytes(e.recording()!);
    final wav = zip.findFile('session.wav')!.content;
    expect(wav.length, 44 + 2 * 32000, reason: '2 s of 16-bit mono');
    expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
    final json = jsonDecode(utf8.decode(zip.findFile('session.json')!.content)) as Map<String, dynamic>;
    expect(json['words'], [for (final w in words) w.text]);
    expect(json['seconds'], 2.0);
    expect((json['events'] as List), isNotEmpty, reason: 'a step every 0.3 s');
    expect(json['taps'], [
      [2.0, 2],
    ]);
    expect((json['params'] as Map)['hop'], e.hop);
    await mic.close();
  });

  test('the Neural Engine probe: each cut of the model, a hung load included', () async {
    final probe = Directory('${support.path}/readalong-probe/$aneProbe')..createSync(recursive: true);
    File('${probe.path}/.complete').writeAsStringSync('x');
    File('${probe.path}/manifest.json').writeAsStringSync(jsonEncode({
      'variants': [
        {'name': 'front3s', 'shape': [1, 48000], 'int8': true, 'mb': 4.3, 'bigOps': 2},
        {'name': 'trans1', 'shape': [1, 149, 512], 'int8': true, 'mb': 21.6, 'bigOps': 0},
      ],
    }));
    ReadAlong.probeLoadTimeout = const Duration(milliseconds: 300);
    final calls = await fakePlugin(aneAnswers: true, hangs: {'front3s'});
    final e = ReadAlong();
    await e.probeAne().timeout(const Duration(seconds: 10));
    final report = e.report();
    expect(report, contains('probe: front3s ANE load: no answer in 0 s'));
    expect(report, contains('probe: trans1: ANE load 5 ms, run 3 ms (out [1, 149, 512])'));
    expect(report, contains('probe: trans1 plan: {ane: 10}'));
    expect(report, contains('probe: done'));
    expect(calls.where((c) => c == 'load ane'), hasLength(2));
    // the cut within the Neural Engine's limits first, whatever the manifest's order
    expect(report.indexOf('probe: trans1 ('), lessThan(report.indexOf('probe: front3s (')));
    expect(e.probing, isFalse);
  });

  test('a Neural Engine that answers nothing at all: the probe stops at once and says to restart', () async {
    final probe = Directory('${support.path}/readalong-probe/$aneProbe')..createSync(recursive: true);
    File('${probe.path}/.complete').writeAsStringSync('x');
    File('${probe.path}/manifest.json').writeAsStringSync(jsonEncode({
      'variants': [
        {'name': 'front1s', 'shape': [1, 16000], 'int8': true, 'mb': 4.3, 'bigOps': 0},
        {'name': 'posconv', 'shape': [1, 149, 512], 'int8': true, 'mb': 8.9, 'bigOps': 0},
      ],
    }));
    final calls = await fakePlugin(aneAnswers: false);
    messenger.setMockMethodCallHandler(const MethodChannel('openscroll/readalong'), (c) async {
      calls.add(c.method);
      if (c.method == 'compile') return {'path': '${(c.arguments as Map)['path']}c', 'ms': 1.0};
      return Completer<Object?>().future; // a stuck service: nothing answers
    });
    ReadAlong.probePlanTimeout = const Duration(milliseconds: 200);
    ReadAlong.probeLoadTimeout = const Duration(milliseconds: 200);
    final e = ReadAlong();
    await e.probeAne().timeout(const Duration(seconds: 5));
    expect(e.report(), contains('probe: stopped: the Neural Engine did not answer the first question'));
    expect(calls.where((c) => c == 'plan'), hasLength(1));
    expect(e.report(), isNot(contains('posconv (')));
  });

  test('the probe waits for no full-model load: it says to start afresh', () async {
    ReadAlong.aneTimeout = const Duration(milliseconds: 200);
    await setAneFailed(null); // asked for
    await fakePlugin(aneAnswers: false);
    final e = ReadAlong();
    expect(await e.prepare().timeout(const Duration(seconds: 10)), isTrue);
    await e.probeAne().timeout(const Duration(seconds: 5));
    expect(e.report(), contains('probe: not run: the full model has been loading on the Neural Engine'));
    expect(e.report(), isNot(contains('downloading the probe pack')));
  });
}
