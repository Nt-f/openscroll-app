import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:http/http.dart' as http;
import 'package:pointycastle/export.dart';

import 'kindle_release_key.dart';

/// Updates for the Kindle build, the way the web build takes them: found and
/// downloaded in the background, offered with a banner, applied only when
/// the reader taps Restart, never under them.
///
/// - **Where:** `latest.json` from the site (deploy/cloudflare/src/kindle),
///   naming a package and signed with the release key.
/// - **Trust:** the signature covers `openscroll-kindle\n<build>\n<sha256>\n`,
///   so the package downloaded must hash to what was signed, and no older
///   signed package can be offered as a newer build. The site is trusted for
///   availability only.
/// - **Applying:** the package is left in `data/update/` with a `ready`
///   note; Restart exits with [restartCode], and the launcher
///   (app/kindle/kpm/launch.sh, apply-update.sh) installs it and starts the
///   new build. A build that fails at its first start is rolled back and
///   noted in `data/update/bad-builds`, never offered again.
///
/// Present only under the Kindle launcher, which sets OPENSCROLL_KINDLE_ROOT.
enum KindleUpdateState { idle, checking, upToDate, downloading, ready, failed }

class KindleUpdate extends ChangeNotifier {
  KindleUpdate({required this.root, http.Client? client, List<Uri>? sources, DateTime Function()? clock, this.keyModulus, this.keyExponent})
      : _http = client ?? http.Client(),
        sources = sources ?? defaultSources,
        _now = clock ?? DateTime.now;

  /// The installation: app/, data/, launch.sh (/mnt/us/openscroll).
  final String root;
  final http.Client _http;
  final List<Uri> sources;
  final DateTime Function() _now;

  /// Another key than the release key: for tests only.
  final BigInt? keyModulus, keyExponent;

  /// openscroll.ink first; the project's own address while that domain is
  /// new (or should it ever lapse).
  static final defaultSources = [
    Uri.parse('https://openscroll.ink/kindle/'),
    Uri.parse('https://openscroll-5mk.pages.dev/kindle/'),
  ];

  /// The exit code that asks the launcher to apply the update and start again.
  static const restartCode = 75;

  static const every = Duration(hours: 6);

  /// Under the Kindle launcher only.
  static KindleUpdate? fromEnvironment() {
    if (kIsWeb) return null;
    final root = Platform.environment['OPENSCROLL_KINDLE_ROOT'];
    if (root == null || root.isEmpty) return null;
    return KindleUpdate(root: root);
  }

  KindleUpdateState state = KindleUpdateState.idle;
  int? currentBuild;
  String currentVersion = '';
  int? availableBuild;
  String availableVersion = '';
  double progress = 0;
  String error = '';
  DateTime? lastCheck;

  /// Later was tapped on the banner for this build: it stays away until the
  /// next start, and the update waits in Settings.
  bool laterTapped = false;

  Timer? _timer;
  AppLifecycleListener? _lifecycle;

  String get _updateDir => '$root/data/update';

  bool get showBanner => state == KindleUpdateState.ready && !laterTapped;

  /// Reads which build this is, and whether an update already waits.
  Future<void> load() async {
    try {
      final info = jsonDecode(await File('$root/app/data/build.json').readAsString()) as Map<String, dynamic>;
      currentBuild = (info['build'] as num?)?.toInt();
      currentVersion = '${info['version'] ?? ''}';
    } catch (_) {
      currentBuild = null;
    }
    final ready = File('$_updateDir/ready');
    if (await ready.exists()) {
      final parts = (await ready.readAsString()).trim().split(RegExp(r'\s+'));
      final build = parts.isEmpty ? null : int.tryParse(parts.first);
      if (build != null && (currentBuild == null || build > currentBuild!) && await File('$_updateDir/${parts.last}').exists()) {
        availableBuild = build;
        state = KindleUpdateState.ready;
      } else {
        await ready.delete();
      }
    }
    notifyListeners();
  }

  /// A first check a little after start, then every few hours and on
  /// coming back to the app.
  void start() {
    _timer = Timer(const Duration(seconds: 30), () {
      check();
      _timer = Timer.periodic(const Duration(hours: 1), (_) => _checkIfDue());
    });
    _lifecycle = AppLifecycleListener(onResume: _checkIfDue);
  }

  void _checkIfDue() {
    final last = lastCheck;
    if (last == null || _now().difference(last) > every) check();
  }

  Future<Set<int>> _badBuilds() async {
    try {
      return {for (final l in await File('$_updateDir/bad-builds').readAsLines()) ?int.tryParse(l.trim())};
    } catch (_) {
      return {};
    }
  }

  /// Looks for a newer build and, if there is one, downloads and verifies
  /// it. Quiet unless [manual]: a failed background check leaves no error.
  Future<void> check({bool manual = false}) async {
    if (state == KindleUpdateState.checking || state == KindleUpdateState.downloading || state == KindleUpdateState.ready) return;
    if (currentBuild == null) return;
    state = KindleUpdateState.checking;
    error = '';
    notifyListeners();
    try {
      final (base, manifest) = await _manifest();
      lastCheck = _now();
      final build = (manifest['build'] as num).toInt();
      final file = '${manifest['file']}';
      if (build <= currentBuild! || (await _badBuilds()).contains(build) || !RegExp(r'^openscroll_[0-9][0-9.]*_b[0-9]+_kindlehf\.kpkg$').hasMatch(file)) {
        state = KindleUpdateState.upToDate;
        notifyListeners();
        return;
      }
      final sha = '${manifest['sha256']}'.toLowerCase();
      if (!verifyStatement(build, sha, '${manifest['signature']}', modulus: keyModulus, exponent: keyExponent)) throw const FormatException('the update is not signed with the release key');
      availableBuild = build;
      availableVersion = '${manifest['version'] ?? ''}';
      await _download(base.resolve(file), file, sha, (manifest['size'] as num?)?.toInt());
      await File('$_updateDir/ready').writeAsString('$build $file\n', flush: true);
      state = KindleUpdateState.ready;
      laterTapped = false;
    } catch (e) {
      debugPrint('OpenScroll: update check failed ($e)');
      state = manual ? KindleUpdateState.failed : KindleUpdateState.idle;
      error = '$e';
    }
    notifyListeners();
  }

  Future<(Uri, Map<String, dynamic>)> _manifest() async {
    Object? last;
    for (final base in sources) {
      try {
        final r = await _http.get(base.resolve('latest.json')).timeout(const Duration(seconds: 30));
        if (r.statusCode != 200) throw HttpException('HTTP ${r.statusCode}');
        return (base, jsonDecode(r.body) as Map<String, dynamic>);
      } catch (e) {
        last = e;
      }
    }
    throw last ?? const HttpException('no update source');
  }

  Future<void> _download(Uri url, String file, String sha, int? size) async {
    await Directory(_updateDir).create(recursive: true);
    // Only one package is kept: a newer one replaces an older one waiting.
    await for (final e in Directory(_updateDir).list()) {
      if (e is File && e.path.endsWith('.kpkg') && !e.path.endsWith('/$file')) await e.delete();
    }
    final target = File('$_updateDir/$file');
    if (await target.exists() && await _sha256Of(target) == sha) return;
    state = KindleUpdateState.downloading;
    progress = 0;
    notifyListeners();
    final part = File('${target.path}.part');
    final response = await _http.send(http.Request('GET', url)).timeout(const Duration(seconds: 60));
    if (response.statusCode != 200) throw HttpException('HTTP ${response.statusCode}');
    final total = size ?? response.contentLength ?? 0;
    final out = part.openWrite();
    final digest = _DigestSink();
    final hashing = crypto.sha256.startChunkedConversion(digest);
    var got = 0;
    try {
      await for (final chunk in response.stream.timeout(const Duration(seconds: 60))) {
        out.add(chunk);
        hashing.add(chunk);
        got += chunk.length;
        if (total > 0) {
          final p = got / total;
          // Every 5%: each notice is a redraw, and on e-ink a redraw is slow.
          if ((p * 20).floor() != (progress * 20).floor()) {
            progress = p;
            notifyListeners();
          }
        }
      }
    } finally {
      await out.close();
      hashing.close();
    }
    if (digest.value.toString() != sha) {
      await part.delete();
      throw const FormatException('the download does not match its signed checksum');
    }
    await part.rename(target.path);
  }

  static Future<String> _sha256Of(File f) async => (await crypto.sha256.bind(f.openRead()).first).toString();

  /// Whether [signature] (base64) is the release key's over this build and
  /// checksum.
  @visibleForTesting
  static bool verifyStatement(int build, String sha256Hex, String signature, {BigInt? modulus, BigInt? exponent}) {
    try {
      final key = RSAPublicKey(modulus ?? BigInt.parse(kindleReleaseModulus, radix: 16), exponent ?? BigInt.from(kindleReleaseExponent));
      final signer = RSASigner(SHA256Digest(), '0609608648016503040201')..init(false, PublicKeyParameter<RSAPublicKey>(key));
      return signer.verifySignature(Uint8List.fromList(utf8.encode(statement(build, sha256Hex))), RSASignature(base64Decode(signature)));
    } catch (_) {
      return false;
    }
  }

  /// What the release key signs (app/kindle/publish.sh writes the same).
  static String statement(int build, String sha256Hex) => 'openscroll-kindle\n$build\n$sha256Hex\n';

  /// Restart into the update: the launcher applies it and starts again.
  Never restart() => exit(restartCode);

  void later() {
    laterTapped = true;
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _lifecycle?.dispose();
    _http.close();
    super.dispose();
  }
}

class _DigestSink implements Sink<crypto.Digest> {
  late crypto.Digest value;
  @override
  void add(crypto.Digest data) => value = data;
  @override
  void close() {}
}
