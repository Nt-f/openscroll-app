import 'package:flutter_test/flutter_test.dart';
import 'package:openscroll/core/references.dart';
import 'package:openscroll/render/model.dart';
import 'package:openscroll/render/xml_renderer.dart';

// Hand-written: the shape of a siman with a summary of its se'ifim.
const _siman = '''<?xml version="1.0" encoding="UTF-8"?>
<page type="halacha"><talmud>
<section sec-type="translation" id="s">
<statement-index><statement-nbr>§1</statement-nbr><statement-title> First topic / </statement-title><statement-nbr>§2-3</statement-nbr><statement-title> Second topic </statement-title></statement-index>
<statement id="x-st-1"><statement-nbr>§1 </statement-nbr><statement-para id="x-p-1"><phrase id="x-ph-1"><translation>One.</translation></phrase></statement-para></statement>
<statement id="x-st-2"><statement-nbr>§2 </statement-nbr><statement-para id="x-p-2"><phrase id="x-ph-2"><translation>Two.</translation></phrase></statement-para></statement>
</section></talmud></page>''';

void main() {
  test("a siman's summary links each entry to its se'if", () {
    final doc = renderSection('x-001.xml', _siman, const RenderOptions(mode: 'translation'));
    final local = doc.refs.where((r) => r.kind == ReferenceKind.local).toList();
    expect(local.map((r) => r.ids.single), ['x-st-1', 'x-st-2']);
    expect(local.every((r) => r.file == 'x-001.xml'), isTrue);
    final toc = doc.blocks.firstWhere((b) => b.kind == BlockKind.toc);
    final linked = toc.runs.where((r) => r.refIndex != null).map((r) => r.text.trim()).where((t) => t.isNotEmpty).toList();
    expect(linked.join('|'), contains('§1'));
    expect(linked.join('|'), contains('Second topic'));
  });
}
