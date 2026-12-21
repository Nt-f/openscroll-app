// ignore_for_file: avoid_print
// Prints how the renderer lays out a file: `dart run tool/render_smoke.dart <file.xml> [mode] [blocks]`.
import 'dart:io';
import 'package:openscroll/render/model.dart';
import 'package:openscroll/render/xml_renderer.dart';

void main(List<String> args) {
  final src = File(args[0]).readAsStringSync();
  final mode = args.length > 1 ? args[1] : 'interlinear';
  final doc = renderSection('x.xml', src, RenderOptions(mode: mode));
  print('type=${doc.docType} blocks=${doc.blocks.length} notes=${doc.notes.length} refs=${doc.refs.length} pairs=${doc.pairs.length} phrases=${doc.phraseOrder.length}');
  for (final b in doc.blocks.take(int.parse(args.length > 2 ? args[2] : '14'))) {
    if (b.kind == BlockKind.parallel) {
      print('[parallel ${b.unitId}] HE: ${b.hebrew.map((x) => x.plainText).join(' / ').substring(0, 60)}\n     EN: ${b.english.map((x) => x.plainText).join(' / ').substring(0, 80)}');
      continue;
    }
    final t = b.plainText;
    print('[${b.kind.name} ${b.dir.name} ids=${b.ids.take(3).join(',')} unit=${b.unitId}] ${t.length > 220 ? '${t.substring(0, 220)}…' : t}');
    if (b.kind == BlockKind.inlineNotes) print('   notes: ${b.notes.map((n) => n.label).join(',')}');
  }
  if (doc.notes.isNotEmpty) print('NOTE ${doc.notes.first.label}: ${doc.notes.first.paragraphs.map((p) => p.map((r) => r.text).join()).join(' ¶ ')}');
}
