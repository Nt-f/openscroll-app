import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openscroll/state/app_update.dart';
import 'package:pointycastle/export.dart';

class _Installer implements AppInstaller {
  File? given;
  Object? fails;
  @override
  Future<void> install(File update) async {
    if (fails case final e?) throw e;
    given = update;
  }
}

/// A throwaway key, made for the test.
AsymmetricKeyPair<RSAPublicKey, RSAPrivateKey> _keys() {
  final random = FortunaRandom()..seed(KeyParameter(Uint8List.fromList(List.generate(32, (i) => Random(i + 7).nextInt(256)))));
  final gen = RSAKeyGenerator()..init(ParametersWithRandom(RSAKeyGeneratorParameters(BigInt.from(65537), 1024, 64), random));
  final pair = gen.generateKeyPair();
  return AsymmetricKeyPair(pair.publicKey, pair.privateKey);
}

void main() {
  final keys = _keys();
  final app = Uint8List.fromList(List.generate(50000, (i) => i % 251));
  final sha = crypto.sha256.convert(app).toString();
  late Directory dir;
  late _Installer installer;
  late List<Uri> asked;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('app_update_test');
    installer = _Installer();
    asked = [];
  });
  tearDown(() => dir.delete(recursive: true));

  Map<String, Object> manifest({int build = 6, String name = 'OpenScroll-x86_64.AppImage', String platform = 'linux'}) {
    final m = <String, dynamic>{
      'build': build,
      'version': '0.3.0',
      'files': {
        platform: {'name': name, 'size': app.length, 'sha256': sha},
      },
    };
    final signer = RSASigner(SHA256Digest(), '0609608648016503040201')..init(true, PrivateKeyParameter<RSAPrivateKey>(keys.privateKey));
    String statement;
    try {
      statement = AppUpdate.statement(build, '0.3.0', AppUpdate.filesOf(m));
    } on FormatException {
      statement = '';
    }
    return {...m, 'signature': base64Encode(signer.generateSignature(Uint8List.fromList(utf8.encode(statement))).bytes)};
  }

  AppUpdate updater(Map<String, Object> m, {Uint8List? body, bool automatic = true}) => AppUpdate(
        currentBuild: 5,
        currentVersion: '0.2.0',
        platform: 'linux',
        installer: installer,
        directory: Directory('${dir.path}/update'),
        automatic: automatic,
        keyModulus: keys.publicKey.modulus,
        keyExponent: keys.publicKey.publicExponent,
        client: MockClient((r) async {
          asked.add(r.url);
          if (r.url == AppUpdate.latest) return http.Response(jsonEncode(m), 200);
          return http.Response.bytes(body ?? app, 200);
        }),
      );

  test('a newer release is fetched by its version, verified, and installed when asked', () async {
    final u = updater(manifest());
    await u.check();
    expect(u.state, AppUpdateState.ready);
    expect(u.availableVersion, '0.3.0');
    expect(u.showBanner, isTrue);
    expect(asked.last.toString(), 'https://github.com/Nt-f/openscroll-app/releases/download/v0.3.0/OpenScroll-x86_64.AppImage');
    expect(installer.given, isNull, reason: 'never under the reader');
    await u.install();
    expect(await installer.given!.readAsBytes(), app);
    u.dispose();
  });

  test('on a phone nothing is fetched until it is asked for', () async {
    final u = updater(manifest(), automatic: false);
    await u.check();
    expect(u.state, AppUpdateState.available);
    expect(asked, [AppUpdate.latest]);
    await u.install();
    expect(installer.given, isNotNull);
    u.dispose();
  });

  test('this build, or an older one, is no update; nor is a release without this platform', () async {
    for (final m in [manifest(build: 5), manifest(build: 4), manifest(platform: 'windows')]) {
      final u = updater(m);
      await u.check();
      expect(u.state, AppUpdateState.upToDate);
      u.dispose();
    }
  });

  test('a manifest changed after it was signed is refused, whatever was changed', () async {
    final good = manifest();
    for (final bad in <Map<String, Object>>[
      {...good, 'build': 7},
      {...good, 'version': '0.4.0'},
      {...good, 'signature': 'AAAA'},
      {
        ...good,
        'files': {
          'linux': {'name': 'OpenScroll-x86_64.AppImage', 'size': app.length, 'sha256': '0' * 64},
        },
      },
      manifest(name: '../../evil'),
    ]) {
      final u = updater(bad);
      await u.check(manual: true);
      expect(u.state, AppUpdateState.failed);
      expect(asked.where((a) => a != AppUpdate.latest), isEmpty, reason: 'nothing fetched on its word');
      u.dispose();
    }
  });

  test('a file that is not the one signed for is not kept, nor one changed as it waited', () async {
    var u = updater(manifest(), body: Uint8List.fromList([1, 2, 3]));
    await u.check(manual: true);
    expect(u.state, AppUpdateState.failed);
    expect(Directory('${dir.path}/update').listSync(), isEmpty);
    u.dispose();

    u = updater(manifest());
    await u.check();
    File(Directory('${dir.path}/update').listSync().single.path).writeAsBytesSync([9]);
    await u.install();
    expect(installer.given, isNull);
    expect(u.state, AppUpdateState.failed);
    u.dispose();
  });

  test('a copy that cannot replace itself says why; Later keeps the banner away', () async {
    final u = updater(manifest());
    await u.check();
    u.later();
    expect(u.showBanner, isFalse);
    installer.fails = const InstallError('Move it.');
    await u.install();
    expect(u.state, AppUpdateState.failed);
    expect(u.error, 'Move it.');
    u.dispose();
  });

  test('the platform, from what Dart says of itself', () {
    expect(AppUpdate.platformOf('3.14.0 (stable) (Tue Nov 3) on "linux_x64"'), 'linux');
    expect(AppUpdate.platformOf('3.14.0 (stable) (Tue Nov 3) on "android_arm64"'), 'android-arm64');
    expect(AppUpdate.platformOf('3.14.0 (stable) (Tue Nov 3) on "macos_arm64"'), 'macos');
    expect(AppUpdate.platformOf('3.14.0 (stable) (Tue Nov 3) on "linux_arm"'), isNull);
    if (Platform.isLinux && Platform.version.contains('x64')) expect(AppUpdate.platformOf(Platform.version), 'linux');
  });

  test('the release script signs what the app checks', () async {
    final files = Directory('${dir.path}/files')..createSync();
    for (final n in ['OpenScroll-armv7.apk', 'OpenScroll-arm64.apk', 'OpenScroll-x86_64.AppImage', 'OpenScroll-macOS.zip', 'OpenScroll-Setup.exe']) {
      File('${files.path}/$n').writeAsBytesSync(app);
    }
    final pem = '${dir.path}/key.pem';
    await Process.run('openssl', ['genrsa', '-out', pem, '2048']);
    final modulus = '${(await Process.run('openssl', ['rsa', '-in', pem, '-noout', '-modulus'])).stdout}'.trim().split('=').last;
    final r = await Process.run('python3', ['../.github/release_manifest.py', files.path, '0.3.0', '6', pem]);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    final m = (jsonDecode(File('${files.path}/latest.json').readAsStringSync()) as Map).cast<String, Object>();
    final u = AppUpdate(
      currentBuild: 5,
      currentVersion: '0.2.0',
      platform: 'linux',
      installer: installer,
      directory: Directory('${dir.path}/update'),
      keyModulus: BigInt.parse(modulus, radix: 16),
      client: MockClient((r) async => r.url == AppUpdate.latest ? http.Response(jsonEncode(m), 200) : http.Response.bytes(app, 200)),
    );
    await u.check(manual: true);
    expect(u.state, AppUpdateState.ready, reason: u.error);
    u.dispose();
  }, skip: Platform.isWindows);

  test('an AppImage is replaced whole, and can be run', () async {
    final image = File('${dir.path}/OpenScroll.AppImage')..writeAsStringSync('old');
    final update = File('${dir.path}/new')..writeAsStringSync('new');
    await AppImageInstaller(image).replace(update);
    expect(image.readAsStringSync(), 'new');
    expect(image.statSync().mode & 0x49, 0x49);
    expect(dir.listSync().map((e) => e.path).where((p) => p.endsWith('.new')), isEmpty);
  }, skip: Platform.isWindows);
}
