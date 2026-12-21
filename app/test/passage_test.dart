import 'package:flutter_test/flutter_test.dart';
import 'package:openscroll/core/passage.dart';
import 'package:openscroll/render/model.dart';
import 'package:openscroll/state/library.dart';

void main() {
  group('passage', () {
    test('plain words leave out footnote markers', () {
      final runs = [Run('The  judge '), Run('3', style: RunStyle.marker), Run('sits', noteId: 'n1'), Run(' alone\n')];
      expect(plainText(runs), 'The judge alone');
    });

    test('a very long phrase is cut at a word', () {
      final text = plainText([Run(List.filled(400, 'word').join(' '))]);
      expect(text.length, lessThanOrEqualTo(Passage.maxChars + 1));
      expect(text, endsWith('word…'));
    });

    test('words as shown', () {
      final pair = PhrasePair([Run('אמר רבי')], [Run('Rabbi said')]);
      expect(passageWords(pair, hebrew: true, translation: false), 'אמר רבי');
      expect(passageWords(pair, hebrew: true, translation: true), 'אמר רבי\nRabbi said');
      // Only one side: that side, whichever was asked for.
      expect(passageWords(PhrasePair([Run('אמר')], const []), hebrew: false, translation: true), 'אמר');
    });

    test('citation names a daf by its shelf, a book by its title', () {
      expect(passageCitation(location: 'Sanhedrin 19b', book: 'Sanhedrin', shelf: 'Talmud Bavli'), 'Sanhedrin 19b — ArtScroll Talmud Bavli');
      expect(passageCitation(location: 'Siman 128', book: 'Kitzur Shulchan Aruch', shelf: 'Halachah'), 'Siman 128 — Kitzur Shulchan Aruch, ArtScroll');
      expect(passageCitation(location: '', book: 'Siddur', shelf: 'Siddur'), 'Siddur — ArtScroll');
    });

    test('a link only from a public web address, after the hash', () {
      const place = Place(sku: 'SAN1', file: 'f12.xml', anchor: 'p4', cat: 'bavli');
      expect(passageLink(null, place), isNull);
      expect(passageLink(Uri.parse('http://localhost:8080/#/library'), place), isNull);
      expect(passageLink(Uri.parse('https://reader.example.com/app/#/library?x=1'), place), 'https://reader.example.com/app/#/read/SAN1?file=f12.xml&at=p4&cat=bavli');
    });

    test('shared text: words, citation, link', () {
      const p = Passage(text: 'Rabbi said', citation: 'Sanhedrin 19b — ArtScroll Talmud Bavli', link: 'https://x.org/#/read/A');
      expect('$p', 'Rabbi said\nSanhedrin 19b — ArtScroll Talmud Bavli\nhttps://x.org/#/read/A');
      expect('${const Passage(text: 'a', citation: 'b')}', 'a\nb');
    });
  });
}
