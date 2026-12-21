// ignore_for_file: avoid_print
// Builds assets/data/learn_bands.json: Learn mode's word-frequency bands.
//
//   dart run tool/build_learn_bands.dart <corpus-dir>
//
// Counts every Hebrew word of the publisher's own text in a local corpus —
// the pointed `<original>` of the elucidated editions and the `<w>` words of
// the Vilna pages — by the same key the app counts by ([wordForm]: bare
// letters, finals folded; imported, so the two can never drift), ranks the
// forms by frequency and cuts the ranking into bands.
//
// What ships is ONLY the mapping of the commonest bare-letter forms to a
// band number: a frequency list, derived from counts, with no text, no
// order of words, nothing from which a line could be put back together.
// Everything rarer is band 5 by absence. The corpus itself stays where it is
// and must never be copied into the repository.
//
// Surface forms rather than lemmas: lemmas would need the model over the
// whole corpus, and a form-based band is what the app can look up offline
// for any word, analysed or not. A lemma, when the model gives one, is
// looked up in the same table (bandOf), which works because a lemma is
// itself a common form.
import 'dart:convert';
import 'dart:io';

import 'package:openscroll/core/learn_text.dart';

/// Cumulative rank at which each band ends: band 1 is the 150 commonest
/// forms, band 2 the next 450, and so on. Band 5 is everything after 6000.
const bandEnds = [150, 600, 2000, 6000];

final _original = RegExp(r'<original\b[^>]*>([\s\S]*?)</original>');
final _word = RegExp(r'<w\b[^>]*>([\s\S]*?)</w>');
final _tag = RegExp(r'<[^>]+>');
final _entity = RegExp(r'&[a-zA-Z#0-9]+;');

void main(List<String> args) {
  if (args.isEmpty) {
    print('usage: dart run tool/build_learn_bands.dart <corpus-dir>');
    exit(64);
  }
  final files = Directory(args.first).listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.xml')).toList();
  final counts = <String, int>{};
  var tokens = 0;
  for (final (n, file) in files.indexed) {
    if (n % 5000 == 0) print('  $n / ${files.length}');
    final String xml;
    try {
      xml = file.readAsStringSync();
    } catch (_) {
      continue;
    }
    for (final re in [_original, _word]) {
      for (final m in re.allMatches(xml)) {
        final text = m[1]!.replaceAll(_tag, ' ').replaceAll(_entity, ' ');
        for (final token in tokenize(text)) {
          final form = wordForm(token);
          if (form.isEmpty) continue;
          tokens++;
          counts[form] = (counts[form] ?? 0) + 1;
        }
      }
    }
  }
  final ranked = counts.entries.toList()..sort((a, b) => b.value != a.value ? b.value.compareTo(a.value) : a.key.compareTo(b.key));
  final bands = <List<String>>[];
  var start = 0;
  for (final end in bandEnds) {
    bands.add([for (final e in ranked.skip(start).take(end - start)) e.key]..sort());
    start = end;
  }
  var covered = 0;
  for (final e in ranked.take(bandEnds.last)) {
    covered += e.value;
  }
  final out = File('assets/data/learn_bands.json');
  out.writeAsStringSync(jsonEncode({
    'v': 1,
    'about': 'Bare-letter Hebrew/Aramaic word forms by frequency band (1 = commonest). '
        'Derived counts only; built by tool/build_learn_bands.dart. Forms not listed are band ${bandEnds.length + 1}.',
    'bands': bands,
  }));
  print('${files.length} files, $tokens tokens, ${counts.length} distinct forms');
  print('bands: ${[for (final b in bands) b.length].join(' / ')}; the listed forms cover '
      '${(covered / tokens * 100).toStringAsFixed(1)}% of all tokens');
  print('wrote ${out.path} (${out.lengthSync()} bytes)');
}
