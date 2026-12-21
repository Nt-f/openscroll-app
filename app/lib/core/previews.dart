import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:http/http.dart' as http;

import '../render/model.dart';
import '../render/xml_renderer.dart';
import '../state/session.dart';
import 'references.dart';
import 'storage.dart';
import 'xml_utils.dart';

/// A Sefaria passage's preview: the stored copy when there is one, else
/// fetched with [fetch] — and then kept, when the reader keeps what they
/// read, so it opens offline next time too. A fetch that fails throws, so
/// the card says the passage could not be fetched.
Future<String> sefariaPreview(ContentStore store, String ref, {required Future<Uint8List?> Function(String ref) fetch}) async {
  final body = await sefariaPassage(store, ref, fetch: fetch);
  return body == null ? '' : formatSefaria(body);
}

/// The Sefaria answer [sefariaPreview] reads: stored, else fetched and kept.
Future<Uint8List?> sefariaPassage(ContentStore store, String ref, {required Future<Uint8List?> Function(String ref) fetch}) async {
  final stored = await store.sefaria(ref);
  if (stored != null && formatSefaria(stored).isNotEmpty) return stored;
  final body = await fetch(ref);
  if (body == null || formatSefaria(body).isEmpty) return null;
  if (store.keepReading) await store.keepSefaria(ref, body);
  return body;
}

// ── The card's paragraphs ───────────────────────────────────────────────────

/// One paragraph of a preview card: its words with their bold and italics,
/// and which way it reads. Each is set on its own, so the Hebrew of a
/// passage reads right to left and its English left to right.
class PreviewPara {
  const PreviewPara(this.runs, {required this.rtl});
  final List<Run> runs;
  final bool rtl;
  String get text => runs.map((r) => r.text).join();
}

/// The cited passage, for a reference's preview card, in paragraphs with
/// their emphasis. Empty when there is nothing to show.
///
/// ArtScroll targets are read from the offline cache when downloaded and
/// fetched otherwise. Sefaria targets leave the app, so they have their own
/// setting; a passage stored beside a downloaded volume is read first.
Future<List<PreviewPara>> previewParas(Session session, Reference reference, {required bool hebrewView, required bool fetchSefaria}) async {
  switch (reference.kind) {
    case ReferenceKind.artscroll || ReferenceKind.scripture || ReferenceKind.local:
      final file = reference.file;
      if (file == null || reference.ids.isEmpty) return const [];
      final bytes = await session.file(file);
      final xml = utf8.decode(bytes, allowMalformed: true);
      final ids = preferredIds(reference.ids, hebrew: hebrewView);
      return compute(_artscrollParas, (file, xml, ids, hebrewView));
    case ReferenceKind.sefaria:
      if (!fetchSefaria || reference.sefariaRef == null || reference.sefariaRef!.isEmpty) return const [];
      final body = await sefariaPassage(session.store, reference.sefariaRef!, fetch: fetchSefariaPassage);
      return body == null ? const [] : sefariaParas(body);
    case ReferenceKind.pdf || ReferenceKind.unknown:
      return const [];
  }
}

List<PreviewPara> _artscrollParas((String, String, List<String>, bool) a) => artscrollParas(a.$1, a.$2, a.$3, hebrew: a.$4);

/// The passage [ids] point at in an ArtScroll file, rendered as the reader
/// renders it (the view's language, without markers or citations): the
/// phrases themselves when the ids are phrases, else the paragraphs from
/// the first one named. Falls back to the plain text of the elements.
List<PreviewPara> artscrollParas(String file, String xml, List<String> ids, {required bool hebrew, int limit = 600}) {
  final out = <PreviewPara>[];
  var length = 0;
  void add(Block b, Iterable<Run> runs) {
    final kept = <Run>[];
    for (final r in runs) {
      if (r.isWidget || r.style & RunStyle.marker != 0 || r.text.isEmpty) continue;
      // Phrases picked out of a paragraph lose the spaces between them.
      if (kept.isNotEmpty && !kept.last.text.endsWith(' ') && !r.text.startsWith(' ')) kept.last.text += ' ';
      kept.add(Run(r.text, style: r.style));
    }
    if (kept.isNotEmpty) {
      kept.first.text = kept.first.text.trimLeft();
      kept.last.text = kept.last.text.trimRight();
      kept.removeWhere((r) => r.text.isEmpty);
    }
    if (kept.isEmpty || length >= limit) return;
    final para = PreviewPara(kept, rtl: b.dir == Dir.rtl || (b.dir == Dir.auto && _startsHebrew(kept.map((r) => r.text).join())));
    if (para.text.trim().isEmpty) return;
    out.add(para);
    length += para.text.length;
  }

  try {
    final doc = renderSection(file, xml, RenderOptions(mode: hebrew ? 'hebrew' : 'translation', footnotes: false, inlineNotes: false, sourceLinks: false, translationSeparator: false));
    final wanted = ids.toSet();
    final blocks = [for (final b in doc.blocks) ...(b.kind == BlockKind.parallel ? (hebrew ? b.hebrew : b.english) : [b])];
    if (blocks.any((b) => b.runs.any((r) => wanted.contains(r.phraseId)))) {
      for (final b in blocks) {
        final runs = b.runs.where((r) => wanted.contains(r.phraseId));
        if (runs.isNotEmpty) add(b, runs);
      }
    } else {
      // Paragraphs only when the cited element is where one begins, and only
      // as far as the element itself goes: a verse in the middle of a
      // paragraph is read plain (below) rather than from the paragraph's top.
      final first = blocks.indexWhere((b) => b.ids.isNotEmpty && wanted.contains(b.ids.first));
      final exact = previewFromXml(xml, ids, limit: limit).length;
      if (first >= 0) {
        for (final b in blocks.skip(first)) {
          if (b.kind == BlockKind.inlineNotes || b.kind == BlockKind.chapterBreak) continue;
          add(b, b.runs);
          if (length >= exact) break;
        }
      }
    }
  } catch (_) {
    out.clear();
  }
  if (out.isEmpty) {
    final plain = previewFromXml(xml, ids);
    if (plain.isNotEmpty) out.add(PreviewPara([Run(plain)], rtl: _startsHebrew(plain)));
  }
  return _cut(out, limit);
}

/// A Sefaria answer as paragraphs: the Hebrew, then the English, with the
/// bold and italics of its markup and without its footnotes.
List<PreviewPara> sefariaParas(Uint8List body, {int limit = 700}) {
  try {
    final json = jsonDecode(utf8.decode(body, allowMalformed: true));
    if (json is! Map) return const [];
    String flatten(dynamic v) => v is List ? v.map(flatten).join(' ') : '${v ?? ''}';
    final out = [
      for (final (key, rtl) in [('he', true), ('text', false)])
        if (_htmlRuns(flatten(json[key])) case final runs when runs.isNotEmpty) PreviewPara(runs, rtl: rtl),
    ];
    return _cut(out, limit);
  } catch (_) {
    return const [];
  }
}

bool _startsHebrew(String text) {
  for (final c in text.runes) {
    if (c >= 0x0590 && c <= 0x05FF) return true;
    if ((c | 0x20) >= 0x61 && (c | 0x20) <= 0x7A) return false;
  }
  return false;
}

/// [paras] cut to about [limit] characters, at a space, with an ellipsis.
List<PreviewPara> _cut(List<PreviewPara> paras, int limit) {
  final out = <PreviewPara>[];
  var left = limit;
  for (final p in paras) {
    if (left <= 0) break;
    final runs = <Run>[];
    for (final r in p.runs) {
      if (left <= 0) break;
      if (r.text.length <= left) {
        runs.add(r);
        left -= r.text.length;
        continue;
      }
      final cut = r.text.substring(0, left);
      final space = cut.lastIndexOf(' ');
      runs.add(Run('${space > left * 0.6 ? cut.substring(0, space) : cut}…', style: r.style));
      left = 0;
    }
    if (runs.isNotEmpty) out.add(PreviewPara(runs, rtl: p.rtl));
  }
  return out;
}

final _reTag = RegExp(r'<(/?)([a-zA-Z][a-zA-Z0-9]*)([^>]*)>');
final _reEntity = RegExp(r'&(#x[0-9a-fA-F]+|#\d+|[a-zA-Z]+);');
const _entities = {'nbsp': ' ', 'thinsp': ' ', 'ensp': ' ', 'emsp': ' ', 'amp': '&', 'lt': '<', 'gt': '>', 'quot': '"', 'apos': "'", 'mdash': '—', 'ndash': '–', 'hellip': '…', 'rsquo': '’', 'lsquo': '‘', 'rdquo': '”', 'ldquo': '“'};

String _decode(String s) => s.replaceAllMapped(_reEntity, (m) {
  final e = m[1]!;
  if (e.startsWith('#x')) return String.fromCharCode(int.parse(e.substring(2), radix: 16));
  if (e.startsWith('#')) return String.fromCharCode(int.parse(e.substring(1)));
  return _entities[e] ?? m[0]!;
});

/// Sefaria's inline HTML as runs: <b>/<strong> bold, <i>/<em> italic; its
/// footnotes (a marker <sup> and the note in an <i class="footnote">) and
/// any other tag dropped, entities decoded, white space collapsed.
List<Run> _htmlRuns(String html) {
  final runs = <Run>[];
  var bold = 0, italic = 0, skip = 0;
  final stack = <(String, bool)>[]; // tag, whether it opened a skip
  void put(String text) {
    if (skip > 0 || text.isEmpty) return;
    final style = (bold > 0 ? RunStyle.bold : 0) | (italic > 0 ? RunStyle.italic : 0);
    if (runs.isNotEmpty && runs.last.style == style) {
      runs.last.text += text;
    } else {
      runs.add(Run(text, style: style));
    }
  }

  var at = 0;
  for (final m in _reTag.allMatches(html)) {
    put(_decode(html.substring(at, m.start)));
    at = m.end;
    final closing = m[1] == '/';
    final tag = m[2]!.toLowerCase();
    final attrs = m[3] ?? '';
    if (tag == 'br') {
      put(' ');
      continue;
    }
    if (attrs.trimRight().endsWith('/')) continue;
    if (!closing) {
      final skips = (tag == 'sup' && attrs.contains('footnote')) || (tag == 'i' && attrs.contains('footnote'));
      stack.add((tag, skips));
      if (skips) skip++;
      if (!skips && (tag == 'b' || tag == 'strong')) bold++;
      if (!skips && (tag == 'i' || tag == 'em')) italic++;
    } else {
      final i = stack.lastIndexWhere((e) => e.$1 == tag);
      if (i < 0) continue;
      final (_, skips) = stack[i];
      stack.removeRange(i, stack.length);
      if (skips) {
        skip--;
      } else if (tag == 'b' || tag == 'strong') {
        bold--;
      } else if (tag == 'i' || tag == 'em') {
        italic--;
      }
    }
  }
  put(_decode(html.substring(at)));
  for (final r in runs) {
    r.text = r.text.replaceAll(RegExp(r'\s+'), ' ');
  }
  if (runs.isNotEmpty) runs.first.text = runs.first.text.trimLeft();
  if (runs.isNotEmpty) runs.last.text = runs.last.text.trimRight();
  runs.removeWhere((r) => r.text.isEmpty);
  return runs;
}

/// Sefaria's texts API for one passage, as it answers. Null when it answers
/// with no passage; throws when it cannot be reached, or is overloaded (a
/// 429 or 5xx), which callers take as a reason to stop asking. Never marks
/// the store offline: Sefaria being unreachable says nothing of ArtScroll.
Future<Uint8List?> fetchSefariaPassage(String ref, {http.Client? client}) async {
  final uri = Uri.parse('https://www.sefaria.org/api/texts/$ref?context=0&commentary=0');
  final response = await (client?.get(uri) ?? http.get(uri)).timeout(const Duration(seconds: 15));
  if (response.statusCode == 429 || response.statusCode >= 500) {
    throw http.ClientException('Sefaria answered ${response.statusCode}', uri);
  }
  if (response.statusCode != 200 || response.bodyBytes.isEmpty) return null;
  // Stored only if it reads as a passage: an error page kept would show as
  // a blank card forever.
  return formatSefaria(response.bodyBytes).isEmpty ? null : response.bodyBytes;
}

/// The readable text of a Sefaria texts-API answer: Hebrew, then English,
/// without markup, cut to a card's length. Empty when it is not one.
String formatSefaria(Uint8List body) {
  try {
    final json = jsonDecode(utf8.decode(body, allowMalformed: true));
    if (json is! Map) return '';
    String flatten(dynamic v) => v is List ? v.map(flatten).join(' ') : '${v ?? ''}';
    final he = collapse(flatten(json['he']).replaceAll(RegExp('<[^>]+>'), ''));
    final en = collapse(flatten(json['text']).replaceAll(RegExp('<[^>]+>'), ''));
    final text = [he, en].where((s) => s.isNotEmpty).join('\n\n');
    return text.length > 700 ? '${text.substring(0, 700)}…' : text;
  } catch (_) {
    return '';
  }
}
