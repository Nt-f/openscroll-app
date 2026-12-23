import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../core/app_release_key.dart';
import '../core/signed_download.dart';

/// Updates for the apps downloaded from the site: Windows, macOS, Linux and
/// Android. A copy from a store is the store's to update, and is built
/// without this ([channel]).
///
/// - **Where:** each release on GitHub carries `latest.json`, naming its build
///   and each platform's file. The newest release's is always at one address.
/// - **Trust:** the manifest is signed with the release key, over the build
///   and every file's checksum ([statement]). GitHub is trusted for
///   availability only, and an older release cannot be passed off as newer.
/// - **Applying:** never under the reader. On the desktop an update downloads
///   quietly and waits for Restart; on a phone, where that may be on mobile
///   data and Android asks its own question, it is fetched when asked for.
enum AppUpdateState { idle, checking, upToDate, available, downloading, ready, failed }

/// This platform's file in a release.
typedef ReleaseFile = ({String name, int size, String sha256});

class AppUpdate extends ChangeNotifier {
  AppUpdate({
    required this.currentBuild,
    required this.currentVersion,
    required this.platform,
    required this.installer,
    required this.directory,
    this.automatic = true,
    http.Client? client,
    DateTime Function()? clock,
    BigInt? keyModulus,
    BigInt? keyExponent,
  })  : _http = client ?? http.Client(),
        _now = clock ?? DateTime.now,
        _modulus = keyModulus ?? BigInt.parse(appReleaseModulus, radix: 16),
        _exponent = keyExponent ?? BigInt.from(appReleaseExponent);

  /// `direct` in the builds the release workflow makes for the site; empty in
  /// every other (the stores', the web's, a developer's), which never look.
  static const channel = String.fromEnvironment('OPENSCROLL_CHANNEL');
  static const _version = String.fromEnvironment('OPENSCROLL_VERSION');
  static const _build = int.fromEnvironment('OPENSCROLL_BUILD');

  static const releases = 'https://github.com/Nt-f/openscroll-app/releases';
  static final latest = Uri.parse('$releases/latest/download/latest.json');

  /// Where a new copy is had by hand, when this one cannot replace itself.
  static const page = 'https://openscroll.ink/#download';

  static const every = Duration(hours: 6);

  /// This copy's updater, or null for one that is not updated this way.
  static Future<AppUpdate?> fromEnvironment() async {
    if (kIsWeb || channel != 'direct' || _build == 0) return null;
    final platform = platformOf(Platform.version);
    final installer = AppInstaller.forPlatform();
    if (platform == null || installer == null) return null;
    final directory = Directory('${(await getApplicationSupportDirectory()).path}/update');
    return AppUpdate(
      currentBuild: _build,
      currentVersion: _version,
      platform: platform,
      installer: installer,
      directory: directory,
      automatic: !Platform.isAndroid,
    );
  }

  /// The name a release gives this machine's file, from what Dart was built
  /// for, which ends its version: `… on "android_arm64"`. (dart:ffi names it
  /// better, but cannot be imported in a file the web build compiles.)
  @visibleForTesting
  static String? platformOf(String dartVersion) => switch (RegExp(r'"(\w+)"\s*$').firstMatch(dartVersion)?.group(1)) {
        'windows_x64' || 'windows_arm64' => 'windows',
        'linux_x64' => 'linux',
        // One app for both kinds of Mac.
        'macos_arm64' || 'macos_x64' => 'macos',
        'android_arm64' => 'android-arm64',
        'android_arm' => 'android-arm',
        _ => null,
      };

  final int currentBuild;
  final String currentVersion;
  final String platform;
  final AppInstaller installer;

  /// Where the download is kept until it is used.
  final Directory directory;

  /// Whether an update is fetched as soon as it is found.
  final bool automatic;

  final http.Client _http;
  final DateTime Function() _now;
  final BigInt _modulus, _exponent;

  AppUpdateState state = AppUpdateState.idle;
  String availableVersion = '';
  double progress = 0;
  String error = '';
  DateTime? lastCheck;

  /// Later was tapped: the banner stays away until the next start, and the
  /// update waits in Settings.
  bool laterTapped = false;

  int? _availableBuild;
  ReleaseFile? _file;
  Timer? _timer;
  AppLifecycleListener? _lifecycle;
  bool _disposed = false;

  bool get busy => state == AppUpdateState.checking || state == AppUpdateState.downloading;
  bool get showBanner => !laterTapped && (state == AppUpdateState.ready || state == AppUpdateState.available);

  void _to(AppUpdateState next) {
    state = next;
    if (!_disposed) notifyListeners();
  }

  /// A first check a little after start, then every few hours and on coming
  /// back to the app.
  void start() {
    _timer = Timer(const Duration(seconds: 20), () {
      check();
      _timer = Timer.periodic(const Duration(hours: 1), (_) => _checkIfDue());
    });
    _lifecycle = AppLifecycleListener(onResume: _checkIfDue);
  }

  void _checkIfDue() {
    final last = lastCheck;
    if (last == null || _now().difference(last) > every) check();
  }

  /// Looks for a newer release. Quiet unless [manual]: a background check
  /// that fails says nothing, and is made again later.
  Future<void> check({bool manual = false}) async {
    if (busy || state == AppUpdateState.ready) return;
    _to(AppUpdateState.checking);
    error = '';
    try {
      final r = await _http.get(latest).timeout(const Duration(seconds: 30));
      if (r.statusCode != 200) throw HttpException('HTTP ${r.statusCode}');
      final manifest = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
      final build = (manifest['build'] as num).toInt();
      final version = '${manifest['version']}';
      final files = filesOf(manifest);
      if (!signedBy(statement(build, version, files), '${manifest['signature']}', modulus: _modulus, exponent: _exponent)) {
        throw const FormatException('the update is not signed with the release key');
      }
      lastCheck = _now();
      final file = files[platform];
      if (build <= currentBuild || file == null) {
        _to(AppUpdateState.upToDate);
        await _clear();
        return;
      }
      _availableBuild = build;
      availableVersion = version;
      _file = file;
      _to(AppUpdateState.available);
    } catch (e) {
      _failed(e, quiet: !manual);
      return;
    }
    if (automatic) await download(quiet: !manual);
  }

  /// Fetches the update found, and has it ready to use.
  Future<void> download({bool quiet = false}) async {
    final file = _file;
    if (file == null || busy || state == AppUpdateState.ready) return;
    _to(AppUpdateState.downloading);
    progress = 0;
    try {
      await directory.create(recursive: true);
      await _clear(except: _nameOf(file));
      await downloadVerified(
        _http,
        // By its version, not "latest": a release made meanwhile would answer
        // with another file.
        Uri.parse('$releases/download/v$availableVersion/${file.name}'),
        File('${directory.path}/${_nameOf(file)}'),
        sha: file.sha256,
        size: file.size,
        onProgress: (p) {
          progress = p;
          _to(AppUpdateState.downloading);
        },
      );
      laterTapped = false;
      _to(AppUpdateState.ready);
    } catch (e) {
      _failed(e, quiet: quiet);
    }
  }

  /// The banner's and Settings' one button: fetches the update, where that
  /// waits to be asked for, and puts it in this copy's place. On the desktop
  /// the app closes and the new one opens; Android asks first.
  Future<void> install() async {
    if (state == AppUpdateState.available || state == AppUpdateState.failed) await download();
    final file = _file;
    if (file == null || state != AppUpdateState.ready) return;
    try {
      final held = File('${directory.path}/${_nameOf(file)}');
      // Again, as it is about to be run: it may have lain here for days.
      if (!await held.exists() || await sha256Of(held) != file.sha256) throw const FormatException('the download was changed');
      await installer.install(held);
    } catch (e) {
      _failed(e, quiet: false);
    }
  }

  void later() {
    laterTapped = true;
    notifyListeners();
  }

  void _failed(Object e, {required bool quiet}) {
    debugPrint('OpenScroll: update failed ($e)');
    error = e is InstallError ? e.message : '$e';
    _to(quiet ? AppUpdateState.idle : AppUpdateState.failed);
  }

  /// Kept under its build, so one release's file is never taken for another's.
  String _nameOf(ReleaseFile file) => '${_availableBuild}_${file.name}';

  /// Removes what was downloaded for updates since used or passed over.
  Future<void> _clear({String? except}) async {
    try {
      if (!await directory.exists()) return;
      await for (final e in directory.list()) {
        if (e is File && !e.path.endsWith('/$except') && !e.path.endsWith('\\$except')) await e.delete();
      }
    } catch (_) {
      // In use, or gone already: another time.
    }
  }

  /// A manifest's files, by platform. A name is a bare file name: it becomes
  /// part of a path here.
  @visibleForTesting
  static Map<String, ReleaseFile> filesOf(Map<String, dynamic> manifest) => {
        for (final MapEntry(:key, :value) in (manifest['files'] as Map<String, dynamic>).entries)
          key: switch (value) {
            {'name': final String name, 'size': final int size, 'sha256': final String sha} when RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*$').hasMatch(name) => (name: name, size: size, sha256: sha),
            _ => throw const FormatException('a release that cannot be read'),
          },
      };

  /// What the release key signs (.github/release_manifest.py writes the same).
  @visibleForTesting
  static String statement(int build, String version, Map<String, ReleaseFile> files) =>
      ['openscroll-app', '$build', version, for (final k in files.keys.toList()..sort()) '$k ${files[k]!.name} ${files[k]!.size} ${files[k]!.sha256}', ''].join('\n');

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _lifecycle?.dispose();
    _http.close();
    super.dispose();
  }
}

/// This copy cannot replace itself, and why, in words for the reader.
class InstallError implements Exception {
  const InstallError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Puts a downloaded release in the running copy's place.
abstract class AppInstaller {
  /// Returns only if the app is to go on running.
  Future<void> install(File update);

  static AppInstaller? forPlatform() {
    if (Platform.isAndroid) return const AndroidInstaller();
    if (Platform.isWindows) return const WindowsInstaller();
    if (Platform.isMacOS) return MacInstaller.running();
    // Only an AppImage is one file to replace; a copy unpacked or packaged
    // some other way is not ours to change.
    final image = Platform.environment['APPIMAGE'];
    if (Platform.isLinux && image != null && image.isNotEmpty) return AppImageInstaller(File(image));
    return null;
  }
}

class AppImageInstaller implements AppInstaller {
  const AppImageInstaller(this.image);

  /// The AppImage this runs from.
  final File image;

  /// Beside the old one, then over it in one step, so there is always a whole
  /// app there. The one running keeps the file it opened.
  @visibleForTesting
  Future<void> replace(File update) async {
    final next = File('${image.path}.new');
    try {
      await update.copy(next.path);
      final mode = await Process.run('chmod', ['755', next.path]);
      if (mode.exitCode != 0) throw FileSystemException('${mode.stderr}'.trim(), next.path);
      await next.rename(image.path);
    } on FileSystemException {
      if (await next.exists()) await next.delete();
      throw InstallError('OpenScroll cannot write to ${image.parent.path}. Move it to a folder of yours, or download the new version.');
    }
  }

  @override
  Future<void> install(File update) async {
    await replace(update);
    await Process.start(image.path, const [], mode: ProcessStartMode.detached, workingDirectory: Platform.environment['HOME']);
    exit(0);
  }
}

class WindowsInstaller implements AppInstaller {
  const WindowsInstaller();

  /// The release's own setup, silent: it waits for this copy to close, puts
  /// the new one where this one is and opens it (windows/installer.iss).
  @override
  Future<void> install(File update) async {
    await Process.start(update.path, const ['/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/CLOSEAPPLICATIONS'], mode: ProcessStartMode.detached);
    exit(0);
  }
}

class MacInstaller implements AppInstaller {
  const MacInstaller(this.bundle);

  /// The app's bundle ("/Applications/OpenScroll.app").
  final Directory bundle;

  static MacInstaller? running() {
    final at = Platform.resolvedExecutable.indexOf('.app/Contents/MacOS/');
    return at < 0 ? null : MacInstaller(Directory(Platform.resolvedExecutable.substring(0, at + 4)));
  }

  /// Whose signature the new app must carry: this project's Apple team.
  static const requirement = '=anchor apple generic and certificate leaf[subject.OU] = "B4G2GJHQ8Q"';

  /// Swaps the bundles once this process has gone, and opens the new one; the
  /// old one goes back if that fails. $1 this process, $2 the app, $3 the new.
  static const _swap = r'''
while kill -0 "$1" 2>/dev/null; do sleep 0.2; done
old="$2.old"
rm -rf "$old"
if mv "$2" "$old"; then
  if ditto "$3" "$2"; then rm -rf "$old"; else rm -rf "$2"; mv "$old" "$2"; fi
fi
rm -rf "$(dirname "$3")"
open "$2"
''';

  @override
  Future<void> install(File update) async {
    // Opened straight from where it was downloaded, macOS runs a copy of the
    // app from a place that cannot be written to.
    if (bundle.path.contains('/AppTranslocation/') || bundle.path.startsWith('/Volumes/')) {
      throw const InstallError('Move OpenScroll to the Applications folder, open it from there, and update again.');
    }
    final unpacked = await Directory.systemTemp.createTemp('openscroll-update');
    Future<void> run(String command, List<String> args) async {
      final r = await Process.run(command, args);
      if (r.exitCode != 0) throw ProcessException(command, args, '${r.stderr}'.trim(), r.exitCode);
    }

    final next = '${unpacked.path}/OpenScroll.app';
    try {
      // The parent must take a new bundle, or the app would close for nothing.
      final probe = File('${bundle.parent.path}/.openscroll-update');
      try {
        await probe.writeAsString('');
        await probe.delete();
      } on FileSystemException {
        throw InstallError('OpenScroll cannot write to ${bundle.parent.path}. Download the new version and put it there yourself.');
      }
      await run('/usr/bin/ditto', ['-x', '-k', update.path, unpacked.path]);
      await run('/usr/bin/codesign', ['--verify', '--deep', '--strict', '-R', requirement, next]);
    } catch (_) {
      await unpacked.delete(recursive: true);
      rethrow;
    }
    await Process.start('/bin/sh', ['-c', _swap, 'openscroll-update', '$pid', bundle.path, next], mode: ProcessStartMode.detached);
    exit(0);
  }
}

class AndroidInstaller implements AppInstaller {
  const AndroidInstaller();
  static const _channel = MethodChannel('openscroll/update');

  /// Android's own installer, which asks, and replaces the app only with one
  /// signed by the same key.
  @override
  Future<void> install(File update) => _channel.invokeMethod<void>('install', update.path);
}
