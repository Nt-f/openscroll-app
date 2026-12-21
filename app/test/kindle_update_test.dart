import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openscroll/eink/kindle_update.dart';
import 'package:pointycastle/export.dart';

/// A throwaway release key, made for the test (the real one never leaves the
/// machine that publishes).
AsymmetricKeyPair<RSAPublicKey, RSAPrivateKey> _keys() {
  final random = FortunaRandom()..seed(KeyParameter(Uint8List.fromList(List.generate(32, (i) => Random(i).nextInt(256)))));
  final gen = RSAKeyGenerator()..init(ParametersWithRandom(RSAKeyGeneratorParameters(BigInt.from(65537), 1024, 64), random));
  final pair = gen.generateKeyPair();
  return AsymmetricKeyPair(pair.publicKey, pair.privateKey);
}

String _sign(RSAPrivateKey key, int build, String sha) {
  final signer = RSASigner(SHA256Digest(), '0609608648016503040201')..init(true, PrivateKeyParameter<RSAPrivateKey>(key));
  return base64Encode(signer.generateSignature(Uint8List.fromList(utf8.encode(KindleUpdate.statement(build, sha)))).bytes);
}

void main() {
  final keys = _keys();
  late Directory root;
  final package = Uint8List.fromList(List.generate(50000, (i) => i % 251));
  final sha = crypto.sha256.convert(package).toString();
  const file = 'openscroll_0.3.0_b6_kindlehf.kpkg';

  setUp(() async {
    root = await Directory.systemTemp.createTemp('kindle_update_test');
    await Directory('${root.path}/app/data').create(recursive: true);
    await File('${root.path}/app/data/build.json').writeAsString('{"build": 5, "version": "0.2.0"}');
  });
  tearDown(() => root.delete(recursive: true));

  Map<String, Object> manifest({int build = 6, String? signature, String file = file}) => {
        'build': build,
        'version': '0.3.0',
        'file': file,
        'size': package.length,
        'sha256': sha,
        'signature': signature ?? _sign(keys.privateKey, build, sha),
      };

  KindleUpdate updater(Map<String, Object> m, {Uint8List? body, bool firstSourceDown = false}) => KindleUpdate(
        root: root.path,
        sources: [Uri.parse('https://a.example/kindle/'), Uri.parse('https://b.example/kindle/')],
        keyModulus: keys.publicKey.modulus,
        keyExponent: keys.publicKey.publicExponent,
        client: MockClient((r) async {
          if (firstSourceDown && r.url.host == 'a.example') throw const SocketException('down');
          if (r.url.path.endsWith('latest.json')) return http.Response(jsonEncode(m), 200);
          if (r.url.path.endsWith(file)) return http.Response.bytes(body ?? package, 200);
          return http.Response('nf', 404);
        }),
      );

  test('a newer signed build is downloaded, checked and left ready for the launcher', () async {
    final u = updater(manifest(), firstSourceDown: true);
    await u.load();
    expect(u.currentBuild, 5);
    await u.check(manual: true);
    expect(u.state, KindleUpdateState.ready, reason: u.error);
    expect(u.showBanner, isTrue);
    expect(await File('${root.path}/data/update/ready').readAsString(), '6 $file\n');
    expect(crypto.sha256.convert(await File('${root.path}/data/update/$file').readAsBytes()).toString(), sha);
    u.later();
    expect(u.showBanner, isFalse);
    // Another start finds it waiting, and offers it again.
    final again = updater(manifest());
    await again.load();
    expect(again.state, KindleUpdateState.ready);
    expect(again.showBanner, isTrue);
  });

  test('a package that is not what was signed is refused', () async {
    final tampered = Uint8List.fromList(package)..[100] ^= 1;
    final u = updater(manifest(), body: tampered);
    await u.load();
    await u.check(manual: true);
    expect(u.state, KindleUpdateState.failed);
    expect(File('${root.path}/data/update/ready').existsSync(), isFalse);
    expect(File('${root.path}/data/update/$file').existsSync(), isFalse);
  });

  test('a signature by another key, or for another build, is refused', () async {
    final stranger = updater(manifest(signature: _sign(_otherKey(), 6, sha)));
    await stranger.load();
    await stranger.check(manual: true);
    expect(stranger.state, KindleUpdateState.failed);
    // Build 3's signed statement offered as build 6: the build is signed too.
    final replay = updater(manifest(signature: _sign(keys.privateKey, 3, sha)));
    await replay.load();
    await replay.check(manual: true);
    expect(replay.state, KindleUpdateState.failed);
  });

  test('nothing newer, or only a build that failed here before: up to date', () async {
    final same = updater(manifest(build: 5));
    await same.load();
    await same.check(manual: true);
    expect(same.state, KindleUpdateState.upToDate);
    await Directory('${root.path}/data/update').create(recursive: true);
    await File('${root.path}/data/update/bad-builds').writeAsString('6\n');
    final bad = updater(manifest());
    await bad.load();
    await bad.check(manual: true);
    expect(bad.state, KindleUpdateState.upToDate);
  });

  test('a file name the launcher would not expect is never fetched', () async {
    final u = updater(manifest(file: '../../app/openscroll'));
    await u.load();
    await u.check(manual: true);
    expect(u.state, KindleUpdateState.upToDate);
  });
}

RSAPrivateKey _otherKey() {
  final random = FortunaRandom()..seed(KeyParameter(Uint8List.fromList(List.generate(32, (i) => 255 - i))));
  final gen = RSAKeyGenerator()..init(ParametersWithRandom(RSAKeyGeneratorParameters(BigInt.from(65537), 1024, 64), random));
  return gen.generateKeyPair().privateKey;
}
