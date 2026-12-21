// ignore_for_file: avoid_print
// Reports how the renderer copes with a corpus of ArtScroll files.
//
//   dart run tool/corpus_report.dart <corpus-dir> [--out report.md]
//
// For every .xml file under the directory: document type, size, how long a
// parse + render takes in each view mode (median of 3), how many blocks it
// made, and every tag the renderer has no rule for — with a count and an
// example of where it sits — so missing structures are found by a list, not
// by noticing them while reading.
import 'dart:io';

import 'package:openscroll/core/xml_utils.dart';
import 'package:openscroll/render/model.dart';
import 'package:openscroll/render/xml_renderer.dart';
import 'package:xml/xml.dart';

void main(List<String> args) {
  if (args.isEmpty) {
    print('usage: dart run tool/corpus_report.dart <corpus-dir> [--out report.md]');
    exit(64);
  }
  final root = Directory(args.first);
  final outIndex = args.indexOf('--out');
  final files = root.listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.xml'))
      // Vilna companions are read by the Tzuras HaDaf view, and the typeset
      // Mishnah page's files by lib/render/mishnah_page.dart, not this renderer.
      .where((f) => !RegExp(r'^(tal-(bav|yer)-vil-|mis-org-)').hasMatch(f.uri.pathSegments.last))
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));

  final unknown = <String, ({int count, Set<String> files, String example})>{};
  final rows = <String>[];
  const modes = ['hebrew', 'translation', 'interlinear', 'both'];

  for (final file in files) {
    final rel = file.path.substring(root.path.length).replaceFirst(RegExp(r'^/'), '');
    final source = file.readAsStringSync();
    final doc = tryParseXml(source);
    if (doc == null) {
      rows.add('| $rel | unparseable | | | |');
      continue;
    }
    for (final el in doc.descendants.whereType<XmlElement>()) {
      final tag = el.tag;
      if (isHandledTag(tag)) continue;
      final path = <String>[];
      XmlElement? n = el;
      while (n != null && path.length < 4) {
        path.insert(0, n.tag);
        n = n.parentElementOrNull;
      }
      final text = collapse(el.innerText);
      final held = unknown[tag];
      unknown[tag] = (
        count: (held?.count ?? 0) + 1,
        files: {...?held?.files, rel},
        example: held?.example ?? '$rel — ${path.join(' > ')}: “${text.length > 70 ? '${text.substring(0, 70)}…' : text}”',
      );
    }
    final times = <String>[];
    var blocks = 0;
    for (final mode in modes) {
      final samples = <int>[];
      SectionDoc? rendered;
      for (var i = 0; i < 3; i++) {
        final watch = Stopwatch()..start();
        rendered = renderSection(rel, source, RenderOptions(mode: mode));
        samples.add(watch.elapsedMicroseconds);
      }
      samples.sort();
      times.add((samples[1] / 1000).toStringAsFixed(1));
      if (mode == 'interlinear') blocks = rendered!.blocks.length;
    }
    final type = doc.rootElement.getAttribute('type') ?? '';
    final sub = doc.rootElement.getAttribute('substylesheet') ?? doc.rootElement.getAttribute('stylesheet') ?? '';
    rows.add('| $rel | $type/$sub | ${(source.length / 1024).toStringAsFixed(0)} KB | $blocks | ${times.join(' / ')} |');
  }

  final out = StringBuffer()
    ..writeln('# Corpus report')
    ..writeln()
    ..writeln('${files.length} files under `${root.path}`.')
    ..writeln()
    ..writeln('## Files')
    ..writeln()
    ..writeln('| File | type/style | Size | Blocks | ms: hebrew / translation / interlinear / both |')
    ..writeln('| --- | --- | --- | --- | --- |');
  rows.forEach(out.writeln);
  out
    ..writeln()
    ..writeln('## Tags with no rendering rule (${unknown.length})')
    ..writeln()
    ..writeln('| Tag | Count | Files | Example |')
    ..writeln('| --- | --- | --- | --- |');
  final sorted = unknown.entries.toList()..sort((a, b) => b.value.count.compareTo(a.value.count));
  for (final e in sorted) {
    out.writeln('| `${e.key}` | ${e.value.count} | ${e.value.files.length} | ${e.value.example.replaceAll('|', '\\|')} |');
  }
  if (outIndex != -1 && outIndex + 1 < args.length) {
    File(args[outIndex + 1]).writeAsStringSync(out.toString());
    print('wrote ${args[outIndex + 1]}');
  } else {
    print(out);
  }
}
