// Read-along's startup against a fake Core ML plugin: always ready on the CPU
// at once; the Neural Engine, unless turned off, taken stage by stage behind it,
// never queueing behind a load that hangs.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openscroll/core/readalong/ane_chain.dart';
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
    final ane = Directory('${support.path}/readalong-ane/$aneModel')..createSync(recursive: true);
    File('${ane.path}/.complete').writeAsStringSync('x');
    File('${ane.path}/manifest.json').writeAsStringSync(jsonEncode({
      'rowStarts': [0, 16000, 31680],
      'stages': [for (final n in ['front', 'pos', 'enc0', 'enc1']) {'name': n}],
    }));
    AneLoader.pending = null;
    AneLoader.controlTimeout = AneLoader.stageTimeout = const Duration(milliseconds: 480);
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(const MethodChannel('openscroll/readalong'), null);
    support.deleteSync(recursive: true);
  });

  /// [hangs]: stages whose Neural Engine load never answers. [quietCpu]:
  /// stages Core ML puts on the CPU without saying so.
  Future<List<String>> fakePlugin({Set<String> hangs = const {}, Set<String> refuses = const {}, Set<String> quietCpu = const {}, bool wrong = false, bool Function()? chainFails}) async {
    final calls = <String>[];
    var next = 1;
    final flat = Float32List.fromList([for (final row in logp) ...row]);
    messenger.setMockMethodCallHandler(const MethodChannel('openscroll/readalong'), (c) async {
      final a = (c.arguments as Map?) ?? const {};
      final name = '${a['path'] ?? ''}'.split('/').last.split('.').first;
      calls.add([c.method, if (a['units'] != null) a['units'], if (c.method == 'load') name].join(' '));
      switch (c.method) {
        case 'available':
        case 'micPermission':
          return true;
        case 'compile':
          return {'path': '${a['path']}c', 'ms': 1.0};
        case 'load':
          if (a['units'] == 'ane' && hangs.contains(name)) return Completer<Object?>().future;
          if (a['units'] == 'ane' && refuses.contains(name)) throw PlatformException(code: 'coreml', message: 'no');
          return {'id': next++, 'ms': 5.0};
        case 'run':
          return {'logp': flat, 'frames': frames, 'classes': 28, 'ms': 150.0};
        case 'runChain':
          if (chainFails?.call() ?? false) throw PlatformException(code: 'coreml', message: 'lost');
          expect(a['ids'], hasLength(4));
          expect(a['rowStarts'], [0, 16000, 31680]);
          return {
            'logp': wrong ? Float32List(flat.length) : flat,
            'frames': frames, 'classes': 28, 'ms': 20.0, 'stageMs': [5.0, 5.0, 5.0, 5.0],
          };
        case 'plan':
          return {'byDevice': quietCpu.contains(name) ? {'ane': 0, 'cpu': 10} : {'ane': 10}};
        case 'runZeros':
          return {'ms': 3.0, 'outputs': 'out'};
      }
      return null;
    });
    return calls;
  }

  List<String> aneLoads(List<String> calls) => [for (final c in calls) if (c.startsWith('load ane ')) c.substring(9)];
  Future<Map<String, String>> standing() async => (await AneStanding.read()).stages;

  test('the Neural Engine by default, behind the CPU, until turned off', () async {
    final calls = await fakePlugin();
    final e = ReadAlong();
    expect(await e.prepare(), isTrue);
    expect(e.units, 'cpu', reason: 'ready to listen at once');
    await e.raiseAne(); // the one the start began
    expect(e.units, 'ane', reason: e.report());
    expect(e.runMs, 20);
    expect(aneLoads(calls), ['control', 'enc1', 'enc0', 'pos', 'front']);
    expect([for (final c in e.checks) c.units], ['cpu', 'ane']);

    final again = ReadAlong();
    expect(await again.prepare(), isTrue);
    expect(again.units, 'cpu', reason: 'ready to listen at once');
    await again.raiseAne();
    expect(again.units, 'ane');

    await again.dropAne();
    expect(again.units, 'cpu');
    calls.clear();
    final off = ReadAlong();
    expect(await off.prepare(), isTrue);
    await pumpEventQueue();
    expect(off.aneBusy, isFalse);
    expect(aneLoads(calls), isEmpty);
    await off.tryAne();
    expect(off.units, 'ane');
    expect((await AneStanding.read()).wanted, isTrue);
  });

  test('a stage that hangs goes on the CPU, the others stay, and it is not sent again', () async {
    final calls = await fakePlugin(hangs: {'front'});
    final e = ReadAlong();
    await e.tryAne().timeout(const Duration(seconds: 10));
    expect(e.units, 'ane', reason: e.report());
    expect(calls, contains('load cpu front'));
    expect(e.report(), contains('front cpu 5.0 ms, pos ane 5.0 ms'));
    expect((await standing())['front'], startsWith('no answer in'));

    // the next start, in a new process
    AneLoader.pending = null;
    calls.clear();
    final again = ReadAlong();
    expect(await again.prepare(), isTrue);
    await again.raiseAne();
    expect(again.units, 'ane');
    expect(aneLoads(calls), ['control', 'enc1', 'enc0', 'pos']);
  });

  test('after a load that hangs nothing more is asked of the Neural Engine', () async {
    final calls = await fakePlugin(hangs: {'enc1'});
    final e = ReadAlong();
    await e.tryAne().timeout(const Duration(seconds: 10));
    expect(aneLoads(calls), ['control', 'enc1']);
    expect(e.units, 'cpu');
    expect(await standing(), hasLength(1), reason: 'the stages never tried are not held to have failed');
    calls.clear();
    await e.tryAne();
    expect(aneLoads(calls), isEmpty, reason: 'still pending in this process');
    expect(e.report(), contains('still busy with "enc1"'));
  });

  test('a stage that hung: later starts leave the Neural Engine alone', () async {
    final calls = await fakePlugin(hangs: {'enc1'});
    final e = ReadAlong();
    expect(await e.prepare(), isTrue);
    await e.raiseAne().timeout(const Duration(seconds: 10));
    AneLoader.pending = null; // a new process
    calls.clear();
    final again = ReadAlong();
    expect(await again.prepare(), isTrue);
    await again.raiseAne();
    expect(again.units, 'cpu');
    expect(aneLoads(calls), isEmpty);
    expect(again.report(), contains('not tried'));
  });

  test('a stuck service: only the one-layer model is tried, and nothing held against the stages', () async {
    final calls = await fakePlugin(hangs: {'control'});
    final e = ReadAlong();
    await e.tryAne().timeout(const Duration(seconds: 10));
    expect(aneLoads(calls), ['control']);
    expect(e.units, 'cpu');
    expect(e.report(), contains('Restart the phone'));
    expect(await standing(), isEmpty);

    // the next start lets it be; a day later it is tried again
    AneLoader.pending = null;
    await fakePlugin();
    final again = ReadAlong();
    expect(await again.prepare(), isTrue);
    await again.raiseAne();
    expect(again.units, 'cpu');
    final s = await AneStanding.read();
    s.stuckAt = DateTime.now().subtract(const Duration(days: 2));
    await s.save();
    await again.raiseAne();
    expect(again.units, 'ane');
    expect((await AneStanding.read()).stuckAt, isNull);
  });

  test('the app closed during a load: once is forgiven, twice is not until asked', () async {
    await AneStanding(stages: {'enc1': 'ane', 'enc0': 'trying'}).save();
    final calls = await fakePlugin();
    final once = ReadAlong();
    expect(await once.prepare(), isTrue);
    await once.raiseAne();
    expect(aneLoads(calls), ['control', 'enc1', 'enc0', 'pos', 'front']);
    expect(await standing(), {'enc1': 'ane', 'enc0': 'ane', 'pos': 'ane', 'front': 'ane'});

    calls.clear();
    await AneStanding(stages: {'enc1': 'ane', 'enc0': 'ane', 'pos': 'trying again'}).save();
    final e = ReadAlong();
    expect(await e.prepare(), isTrue);
    await e.raiseAne();
    expect(aneLoads(calls), ['control', 'enc1', 'enc0'], reason: 'nor one never tried, after it');
    calls.clear();
    await e.tryAne();
    expect(aneLoads(calls), ['control', 'enc1', 'enc0', 'pos', 'front']);
  });

  test('refused, wrong, or quietly on the CPU: not called the Neural Engine', () async {
    const all = {'front', 'pos', 'enc0', 'enc1'};
    await fakePlugin(refuses: all);
    var e = ReadAlong();
    await e.tryAne();
    expect(e.units, 'cpu');
    expect(e.report(), contains('it took none of the stages'));

    await fakePlugin(quietCpu: all);
    e = ReadAlong();
    await e.tryAne();
    expect(e.units, 'cpu');

    await fakePlugin(wrong: true);
    e = ReadAlong();
    await e.tryAne();
    expect(e.units, 'cpu');
    expect(e.report(), contains('wrong answers'));
    final calls = await fakePlugin(wrong: true);
    final again = ReadAlong();
    expect(await again.prepare(), isTrue);
    await again.raiseAne();
    expect(aneLoads(calls), isEmpty, reason: 'not loaded at every start for nothing');
  });

  test('a run that fails on the Neural Engine: the CPU answers it, and stays', () async {
    var fail = false;
    await fakePlugin(chainFails: () => fail);
    final e = ReadAlong();
    await e.tryAne();
    expect(e.units, 'ane');
    fail = true;
    final em = await e.acousticModel!.run(Float32List(modelSamples), 0);
    expect(em.frames, frames);
    expect(e.units, 'cpu');
    expect(e.report(), contains('a run failed, back to the CPU'));
  });

  test('a session is recorded: the audio as heard, every step, the taps', () async {
    await fakePlugin();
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
}
