import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openscroll/core/catalog.dart';
import 'package:openscroll/ui/open_link.dart';

void main() {
  final json = jsonDecode(File('assets/data/books.json').readAsStringSync()) as Map<String, dynamic>;
  final catalog = Catalog((json['books'] as List).map((b) => CatalogBook.fromJson(b as Map<String, dynamic>)).toList());

  // A /page/ link names only the file; these are tractates as files spell
  // them, and the book the catalog should find for each.
  final table = <(String, String, String, String)>[
    ('talmud-bavli', 'english', 'pesachim', 'pesachim'),
    ('talmud-bavli', 'vilna', 'shabbos', 'shabbos'),
    ('talmud-bavli', 'hebrew', 'bava_kamma', 'bava-kamma'),
    ('talmud-bavli', 'hebrew', 'rosh_hashanah', 'rosh-hashanah'),
    ('talmud-bavli', 'hebrew', 'tamid', 'meilah-kinnim-tamid-middos'),
    ('talmud-yerushalmi', 'hebrew', 'moed_katan', 'moed-kattan'),
    ('talmud-yerushalmi', 'hebrew', 'avodah_zarah', 'avoda-zara'),
    ('talmud-yerushalmi', 'hebrew', 'bikkurim', 'orlah-bikkurim'),
  ];
  for (final (category, lang, tractate, slug) in table) {
    test('$category $lang $tractate', () {
      expect(talmudBook(catalog, category, lang, tractate)?.slug, slug);
    });
  }
}
