import 'model_files.dart';

Future<ModelFiles> ensureModelFiles(String name, String url, {void Function(int done, int total)? progress}) =>
    throw UnsupportedError('Read-along runs in the iOS and macOS apps');

Future<bool> modelFilesPresent(String name) async => false;

Future<void> deleteModelFiles() async {}

Future<String> ensureProbeFiles(String name, String url, {void Function(int done, int total)? progress}) =>
    throw UnsupportedError('Read-along runs in the iOS and macOS apps');

Future<String> readProbeFile(String path) => throw UnsupportedError('Read-along runs in the iOS and macOS apps');

Future<String?> aneFailed(String name) async => null;

Future<void> setAneFailed(String name, String? why) async {}

Future<void> setAneWorked(String name) async {}

const aneOff = 'off unless asked for';
