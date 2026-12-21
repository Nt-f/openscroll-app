// ignore_for_file: avoid_print
// Measures Learn mode's request path on real text, where synthetic tests
// cannot reach: what the client would send for a sample of a local corpus,
// and whether the server's rules would take it.
//
//   dart run tool/learn_corpus_check.dart <corpus-dir> [--every 50]
//
// Per sampled file it renders the section as Learn mode does (the Hebrew
// view), builds the segments (core/learn_segments.dart), and reports:
//   - tokens the server would refuse, and how many phrases that would have
//     cost without the client's masking;
//   - phrases skipped as mostly not Hebrew; shelves with nothing to send;
//   - posts per section at the server's caps;
//   - the longest phrase (what a single model call must answer);
//   - whether the cache key depends on reader settings (introductions,
//     footnotes): it must not;
//   - how often a drawn word finds its place in the analysis (alignTokens).
// For Vilna pages (tal-bav-vil-*.xml) it reports the same for dafSegments.
// Prints numbers only; nothing of the text.
import 'dart:io';

import 'package:openscroll/core/learn_client.dart';
import 'package:openscroll/core/learn_segments.dart';
import 'package:openscroll/core/learn_text.dart';
import 'package:openscroll/render/model.dart';
import 'package:openscroll/render/tzuras_hadaf.dart';
import 'package:openscroll/render/xml_renderer.dart';

void main(List<String> args) {
  if (args.isEmpty) {
    print('usage: dart run tool/learn_corpus_check.dart <corpus-dir> [--every N]');
    exit(64);
  }
  final every = args.contains('--every') ? int.parse(args[args.indexOf('--every') + 1]) : 50;
  final all = Directory(args.first).listSync().whereType<File>().where((f) => f.path.endsWith('.xml')).toList()..sort((a, b) => a.path.compareTo(b.path));
  final sample = [for (var i = 0; i < all.length; i += every) all[i]];

  var sections = 0, empty = 0, tokens = 0, refused = 0, phrases = 0, phrasesWithRefused = 0, skipped = 0;
  var posts = 0, maxPosts = 0, longest = 0, settingsDiffer = 0, drawn = 0, placed = 0;
  final emptyByShelf = <String, int>{};
  final refusedChars = <String, int>{};
  var vilnaPages = 0, vilnaTokens = 0, vilnaRefused = 0, vilnaPhrases = 0, vilnaPhrasesWithRefused = 0;

  for (final file in sample) {
    final name = file.uri.pathSegments.last;
    final String xml;
    try {
      xml = file.readAsStringSync();
    } catch (_) {
      continue;
    }
    if (name.startsWith('tal-bav-vil-') || name.startsWith('tal-yer-vil-')) {
      final layout = parseDafLayout(xml);
      final segs = dafSegments(layout, const {});
      vilnaPages++;
      for (final s in segs) {
        vilnaPhrases++;
        final bad = s.tokens.where((t) => !LearnLimits.serverToken.hasMatch(t)).length;
        vilnaTokens += s.tokens.length;
        vilnaRefused += bad;
        if (bad > 0) vilnaPhrasesWithRefused++;
      }
      continue;
    }
    if (name.startsWith('mis-org-')) continue;
    SectionDoc doc;
    try {
      doc = renderSection(name, xml, const RenderOptions(mode: 'hebrew'));
    } catch (_) {
      continue;
    }
    sections++;
    final segs = sectionSegments(doc);
    if (segs.isEmpty) {
      empty++;
      final shelf = name.split('-').take(2).join('-');
      emptyByShelf[shelf] = (emptyByShelf[shelf] ?? 0) + 1;
      continue;
    }

    // The same file under other reader settings must give the same request.
    final other = sectionSegments(renderSection(name, xml, const RenderOptions(mode: 'hebrew', showIntros: false, footnotes: false, inlineNotes: false)));
    final key = learnDigest([for (final s in segs) (s.id, s.tokens, s.english)]);
    if (key != learnDigest([for (final s in other) (s.id, s.tokens, s.english)])) settingsDiffer++;

    var sectionPieces = 0;
    for (final s in segs) {
      phrases++;
      tokens += s.tokens.length;
      if (s.tokens.length > longest) longest = s.tokens.length;
      final bad = [for (final t in s.tokens) if (!LearnLimits.serverToken.hasMatch(t)) t];
      refused += bad.length;
      for (final t in bad) {
        for (final c in t.runes) {
          final ch = String.fromCharCode(c);
          if (!LearnLimits.serverToken.hasMatch(ch) && wordForm(ch).isEmpty) {
            final label = 'U+${c.toRadixString(16).toUpperCase().padLeft(4, '0')}';
            refusedChars[label] = (refusedChars[label] ?? 0) + 1;
          }
        }
      }
      if (bad.isNotEmpty) phrasesWithRefused++;
      final letters = s.tokens.where((t) => LearnLimits.serverToken.hasMatch(t) && wordForm(t).isNotEmpty).length;
      if (letters * 2 < s.tokens.length) skipped++;
      sectionPieces += (s.tokens.length / LearnLimits.tokensPerSegment).ceil();
    }
    final p = (sectionPieces / LearnLimits.segmentsPerRequest).ceil();
    posts += p;
    if (p > maxPosts) maxPosts = p;

    // Each Learn paragraph's words, matched to its phrase's tokens.
    final byId = {for (final s in segs) s.id: mergeWords(s.tokens, const [])};
    for (final block in doc.blocks.where(learnable)) {
      final groups = <(String, String)>[];
      for (final r in block.runs) {
        if (r.style & RunStyle.marker != 0 || r.isWidget || r.phraseId == null) continue;
        if (groups.isNotEmpty && groups.last.$1 == r.phraseId) {
          groups[groups.length - 1] = (r.phraseId!, groups.last.$2 + r.text);
        } else {
          groups.add((r.phraseId!, r.text));
        }
      }
      for (final (id, text) in groups) {
        final words = byId[id];
        final t = tokenize(text).where((t) => wordForm(t).isNotEmpty).toList();
        drawn += t.length;
        if (words == null) continue;
        placed += alignTokens(t, words).where((i) => i >= 0).length;
      }
    }
  }

  String pct(int a, int b) => b == 0 ? '-' : '${(a / b * 100).toStringAsFixed(2)}%';
  print('sampled ${sample.length} files (every $every): $sections sections, $vilnaPages Vilna pages');
  print('sections with nothing to send: $empty  ${emptyByShelf.entries.map((e) => '${e.key}:${e.value}').join(' ')}');
  print('phrases $phrases, tokens $tokens; longest phrase $longest tokens');
  print('tokens the server refuses: $refused (${pct(refused, tokens)}); phrases that would have been lost unmasked: '
      '$phrasesWithRefused (${pct(phrasesWithRefused, phrases)}); skipped as not Hebrew: $skipped');
  print('refused characters: ${(refusedChars.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).take(12).map((e) => '${e.key}×${e.value}').join(', ')}');
  print('posts per section: mean ${(posts / (sections - empty)).toStringAsFixed(2)}, max $maxPosts');
  print('cache key differs with reader settings: $settingsDiffer of ${sections - empty}');
  print('drawn words placed in their phrase: $placed of $drawn (${pct(placed, drawn)})');
  print('Vilna: $vilnaPhrases phrases, tokens refused $vilnaRefused of $vilnaTokens (${pct(vilnaRefused, vilnaTokens)}), '
      'phrases affected $vilnaPhrasesWithRefused');
}
