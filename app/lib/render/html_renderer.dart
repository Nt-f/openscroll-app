import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import 'model.dart';

/// Renders the XHTML some volumes ship (front matter, ebooks) into the same
/// block model as the XML, so it reads in the same column with the same type.
SectionDoc renderHtmlSection(String file, String source) {
  final document = html_parser.parse(source);
  final body = document.body ?? document.documentElement;
  final blocks = <Block>[];
  Block? current;

  void flush() {
    final b = current;
    current = null;
    if (b == null) return;
    for (final r in b.runs) {
      if (!r.isWidget) r.text = r.text.replaceAll(RegExp(r'\s+'), ' ');
    }
    if (b.runs.isNotEmpty && !b.runs.first.isWidget) b.runs.first.text = b.runs.first.text.trimLeft();
    if (b.runs.isNotEmpty && !b.runs.last.isWidget) b.runs.last.text = b.runs.last.text.trimRight();
    b.runs.removeWhere((r) => !r.isWidget && r.text.isEmpty);
    if (!b.isEmpty) blocks.add(b);
  }

  Dir dirOf(dom.Element el) {
    final dir = el.attributes['dir'];
    if (dir == 'rtl') return Dir.rtl;
    if (dir == 'ltr') return Dir.ltr;
    return Dir.auto;
  }

  void begin(BlockKind kind, dom.Element el) {
    flush();
    current = Block(kind, dir: dirOf(el));
    final id = el.id;
    if (id.isNotEmpty) current!.ids.add(id);
  }

  void add(String text, int style) {
    final b = current ??= Block(BlockKind.paragraph);
    if (b.runs.isNotEmpty && b.runs.last.style == style && !b.runs.last.isWidget) {
      b.runs.last.text += text;
    } else {
      b.runs.add(Run(text, style: style));
    }
  }

  void walk(dom.Node node, int style) {
    if (node is dom.Text) {
      add(node.text, style);
      return;
    }
    if (node is! dom.Element) return;
    final tag = node.localName ?? '';
    switch (tag) {
      case 'script' || 'style' || 'head':
        return;
      case 'h1' || 'h2':
        begin(BlockKind.chapterTitle, node);
        for (final c in node.nodes) {
          walk(c, style);
        }
        flush();
        return;
      case 'h3' || 'h4' || 'h5' || 'h6':
        begin(BlockKind.subtitle, node);
        for (final c in node.nodes) {
          walk(c, style);
        }
        flush();
        return;
      case 'p' || 'div' || 'li' || 'blockquote' || 'tr' || 'section' || 'article':
        final holdsBlocks = node.children.any((c) => const {'p', 'div', 'li', 'h1', 'h2', 'h3', 'h4', 'ul', 'ol', 'table', 'blockquote'}.contains(c.localName));
        if (holdsBlocks) {
          flush();
          for (final c in node.nodes) {
            walk(c, style);
          }
          flush();
          return;
        }
        begin(tag == 'blockquote' ? BlockKind.introduction : BlockKind.paragraph, node);
        if (tag == 'li') add('•  ', style);
        for (final c in node.nodes) {
          walk(c, style);
        }
        flush();
        return;
      case 'br':
        flush();
        return;
      case 'b' || 'strong':
        style |= RunStyle.bold;
      case 'i' || 'em':
        style |= RunStyle.italic;
      case 'small':
        style |= RunStyle.smaller;
      case 'img':
        final src = node.attributes['src'] ?? '';
        if (src.isNotEmpty) {
          flush();
          blocks.add(Block(BlockKind.figure)..runs.add(Run('', image: src.split('/').last)));
        }
        return;
    }
    for (final c in node.nodes) {
      walk(c, style);
    }
  }

  if (body != null) {
    for (final c in body.nodes) {
      walk(c, 0);
    }
  }
  flush();
  return SectionDoc(file: file, docType: 'html', subType: '', blocks: blocks, notes: const [], refs: const [], pairs: const {});
}
