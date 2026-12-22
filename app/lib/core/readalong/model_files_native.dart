import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'model_files.dart';

Future<Directory> _root([String folder = 'readalong']) async => Directory('${(await getApplicationSupportDirectory()).path}/$folder');

Future<Directory> _dir(String name) async => Directory('${(await _root()).path}/$name');

Future<bool> modelFilesPresent(String name) async => File('${(await _dir(name)).path}/.complete').exists();

Future<void> deleteModelFiles() async {
  for (final r in [await _root(), await _root('readalong-probe'), await _root('readalong-ane')]) {
    if (await r.exists()) await r.delete(recursive: true);
  }
}

Future<ModelFiles> ensureModelFiles(String name, String url, {void Function(int done, int total)? progress}) async {
  final dir = await _fetch(await _root(), name, url, progress);
  return ModelFiles(
    '${dir.path}/$name.mlpackage',
    await File('${dir.path}/check.pcm').readAsBytes(),
    await File('${dir.path}/check.json').readAsString(),
  );
}

/// The Neural Engine pack, unpacked in a folder of its own (so it never
/// displaces the model): its folder.
Future<String> ensureAneFiles(String name, String url, {void Function(int done, int total)? progress}) async {
  // an earlier version's test pack
  final old = await _root('readalong-probe');
  if (await old.exists()) await old.delete(recursive: true);
  return (await _fetch(await _root('readalong-ane'), name, url, progress)).path;
}

Future<String> readAneFile(String path) => File(path).readAsString();

Future<File> _standing() async => File('${(await getApplicationSupportDirectory()).path}/readalong-ane.json');

Future<String?> readAneStanding() async {
  final f = await _standing();
  return await f.exists() ? f.readAsString() : null;
}

Future<void> writeAneStanding(String json) async => (await _standing()).writeAsString(json, flush: true);

/// [name] downloaded from [url] and unpacked into [root]/[name], once. Only
/// one is kept in a root: an older one goes.
Future<Directory> _fetch(Directory root, String name, String url, void Function(int done, int total)? progress) async {
  final dir = Directory('${root.path}/$name');
  if (!await File('${dir.path}/.complete').exists()) {
    if (await root.exists()) await root.delete(recursive: true);
    await dir.create(recursive: true);
    final zip = File('${root.path}/$name.zip.part');
    final client = http.Client();
    try {
      final res = await client.send(http.Request('GET', Uri.parse(url)));
      if (res.statusCode != 200) throw HttpException('model download failed: ${res.statusCode}', uri: Uri.parse(url));
      final total = res.contentLength ?? 0;
      final sink = zip.openWrite();
      var done = 0, last = 0;
      await for (final chunk in res.stream) {
        sink.add(chunk);
        done += chunk.length;
        if (done - last > 1 << 20) {
          last = done;
          progress?.call(done, total);
        }
      }
      await sink.close();
      progress?.call(done, total);
    } finally {
      client.close();
    }
    await extractFileToDisk(zip.path, dir.path);
    await zip.delete();
    await File('${dir.path}/.complete').writeAsString(DateTime.now().toIso8601String());
  }
  return dir;
}
