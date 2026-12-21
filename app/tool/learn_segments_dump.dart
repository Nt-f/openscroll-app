// ignore_for_file: avoid_print
// Writes the segments Learn mode would send for some files of a local
// corpus, as JSON, for deploy/cloudflare/scripts/bench-learn.ts --segments.
//
//   dart run tool/learn_segments_dump.dart <out.json> <file.xml>…
//
// The same rendering and segmenting as the app (core/learn_segments.dart),
// so the benchmark measures what readers would really send. The output holds
// the publisher's text: write it outside the repository, and keep it there.
import 'dart:convert';
import 'dart:io';

import 'package:openscroll/core/learn_segments.dart';
import 'package:openscroll/render/model.dart';
import 'package:openscroll/render/xml_renderer.dart';

void main(List<String> args) {
  if (args.length < 2) {
    print('usage: dart run tool/learn_segments_dump.dart <out.json> <file.xml>…');
    exit(64);
  }
  final out = <Map<String, Object>>[];
  for (final path in args.skip(1)) {
    final name = path.split('/').last;
    final doc = renderSection(name, File(path).readAsStringSync(), const RenderOptions(mode: 'hebrew'));
    for (final s in sectionSegments(doc)) {
      out.add({'id': '$name#${s.id}', 'tokens': s.tokens, 'english': s.english});
    }
    print('$name: ${sectionSegments(doc).length} segments');
  }
  File(args.first).writeAsStringSync(jsonEncode(out));
  print('${out.length} segments, ${out.fold<int>(0, (n, s) => n + (s['tokens'] as List).length)} tokens');
}
