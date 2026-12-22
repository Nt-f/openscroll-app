import 'model_files.dart';

Future<ModelFiles> ensureModelFiles(String name, String url, {void Function(int done, int total)? progress}) =>
    throw UnsupportedError('Read-along runs in the iOS and macOS apps');

Future<bool> modelFilesPresent(String name) async => false;

Future<void> deleteModelFiles() async {}

Future<String> ensureAneFiles(String name, String url, {void Function(int done, int total)? progress}) =>
    throw UnsupportedError('Read-along runs in the iOS and macOS apps');

Future<String> readAneFile(String path) => throw UnsupportedError('Read-along runs in the iOS and macOS apps');

Future<String?> readAneStanding() async => null;

Future<void> writeAneStanding(String json) async {}
