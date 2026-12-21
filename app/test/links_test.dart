import 'package:flutter_test/flutter_test.dart';
import 'package:openscroll/core/links.dart';

typedef _Want = ({String? sku, String? file, List<String> ids});

void main() {
  group('parseArtScrollLink', () {
    // Each link and what it should open; a null want is a link that must
    // not open, with the reason it gives.
    final table = <(String, Object)>[
      // /page/<rxmlpage>: Talmud, no volume named, on every host and scheme.
      ('https://app.artscroll.com/page/tal-bav-vil-shabbos-031a', (sku: null, file: 'tal-bav-vil-shabbos-031a.xml', ids: <String>[])),
      ('https://appstage.artscroll.com/page/tal-bav-eng-pesachim-002a', (sku: null, file: 'tal-bav-eng-pesachim-002a.xml', ids: <String>[])),
      ('artscroll://artscroll/page/tal-bav-heb-berachos-002b', (sku: null, file: 'tal-bav-heb-berachos-002b.xml', ids: <String>[])),
      ('HTTPS://App.ArtScroll.com/page/tal-bav-eng-pesachim-002a.xml', (sku: null, file: 'tal-bav-eng-pesachim-002a.xml', ids: <String>[])),
      // /extref/<attributes>: the publisher's `;`-separated citation.
      (
        'https://app.artscroll.com/extref/category=talmud;rxmlpage=tal-bav-eng-shabbos-031a;rid=tal-bav-eng-shabbos-031a-ph-155;book=TSH1EI',
        (sku: 'TSH1EI', file: 'tal-bav-eng-shabbos-031a.xml', ids: ['tal-bav-eng-shabbos-031a-ph-155']),
      ),
      (
        'artscroll://artscroll/extref/category=sefarim;rxmlpage=bome-01;rid=bome-01-fn-3;book=BOME',
        (sku: 'BOME', file: 'bome-01.xml', ids: ['bome-01-fn-3']),
      ),
      // A rid listing several ids, percent-encoded spaces.
      (
        'https://app.artscroll.com/extref/category=talmud;rxmlpage=tal-bav-eng-makkos-024a;rid=tal-bav-eng-makkos-024a-ph-1%20tal-bav-eng-makkos-024a-ph-2;book=TMAKEI',
        (sku: 'TMAKEI', file: 'tal-bav-eng-makkos-024a.xml', ids: ['tal-bav-eng-makkos-024a-ph-1', 'tal-bav-eng-makkos-024a-ph-2']),
      ),
      // `&` for `;`, and the whole thing percent-encoded.
      (
        'https://app.artscroll.com/extref/category%3Dtalmud%3Brxmlpage%3Dtal-bav-eng-shabbos-031a%3Bbook%3DTSH1EI',
        (sku: 'TSH1EI', file: 'tal-bav-eng-shabbos-031a.xml', ids: <String>[]),
      ),
      ('https://app.artscroll.com/extref/rxmlpage=sse-12&book=SSEEI', (sku: 'SSEEI', file: 'sse-12.xml', ids: <String>[])),
      // Plain names in a query string, assumed rather than seen.
      ('https://app.artscroll.com/extref/?sku=SSEEI&page_id=sse-12&phrase=sse-12-ph-4', (sku: 'SSEEI', file: 'sse-12.xml', ids: ['sse-12-ph-4'])),
      ('https://app.artscroll.com/extref/?sku=SSEEI&file=sse-12.xml&id=sse-12-ph-4', (sku: 'SSEEI', file: 'sse-12.xml', ids: ['sse-12-ph-4'])),
      // A verse, from the volume, chapter and verse the citation names.
      (
        'https://app.artscroll.com/extref/category=tanach;volume-id=1;chapter=2;verse=3',
        (sku: 'TANACH', file: 'tan-1-2.xml', ids: ['tan-1-2-eng-s-3', 'tan-1-2-heb-s-3']),
      ),
      ('https://app.artscroll.com/extref/category=tanach;rxmlpage=tan-1-2;rid=tan-1-2-eng-s-3', (sku: 'TANACH', file: 'tan-1-2.xml', ids: ['tan-1-2-eng-s-3'])),
      // An epub chapter is named by its file.
      ('artscroll://artscroll/extref/category=epub;filename=chapter-04.xhtml;book=EBK1', (sku: 'EBK1', file: 'chapter-04.xhtml', ids: <String>[])),
      // What the official app appends to the text it shares: a volume.
      ('https://appstore.artscroll.com/Books/TSH1EI.html', (sku: 'TSH1EI', file: null, ids: <String>[])),
      // Shared text: prose with the link inside, and trailing punctuation.
      (
        'Shabbos 31a:\nHillel said…\nFrom the ArtScroll Digital Library\nhttps://app.artscroll.com/page/tal-bav-vil-shabbos-031a.',
        (sku: null, file: 'tal-bav-vil-shabbos-031a.xml', ids: <String>[]),
      ),

      // Not ArtScroll's.
      ('https://app.artscroll.com.example.net/page/tal-bav-vil-shabbos-031a', LinkProblem.notALink),
      ('https://evil.example/app.artscroll.com/page/x', LinkProblem.notALink),
      ('artscroll://elsewhere/page/tal-bav-vil-shabbos-031a', LinkProblem.notALink),
      ('ftp://app.artscroll.com/page/tal-bav-vil-shabbos-031a', LinkProblem.notALink),
      ('Shabbos 31a', LinkProblem.notALink),
      ('', LinkProblem.notALink),
      // ArtScroll's, but nothing to read.
      ('https://app.artscroll.com/store-cat.php?cat=DGT', LinkProblem.unsupported),
      ('https://app.artscroll.com/store/whatever', LinkProblem.unsupported),
      ('https://app.artscroll.com/', LinkProblem.unsupported),
      ('https://app.artscroll.com/extref/link-type=web;uri=https%3A%2F%2Fexample.com', LinkProblem.unsupported),
      ('https://app.artscroll.com/extref/link-type=sefaria;uri=https%3A%2F%2Fwww.sefaria.org%2Fapi%2Ftexts%2FX', LinkProblem.unsupported),
      ('https://appstore.artscroll.com/Books/', LinkProblem.unsupported),
      // ArtScroll's, but unreadable or unsafe.
      ('https://app.artscroll.com/page/', LinkProblem.unreadable),
      ('https://app.artscroll.com/extref/category=talmud', LinkProblem.unreadable),
      ('https://app.artscroll.com/extref/garbage', LinkProblem.unreadable),
      ('https://app.artscroll.com/extref/rxmlpage=..%2F..%2Fsecret;book=TSH1EI', LinkProblem.unreadable),
      ('https://app.artscroll.com/extref/rxmlpage=sse-12;book=SS%2FEEI', LinkProblem.unreadable),
    ];

    for (final (link, want) in table) {
      test(link.isEmpty ? '(empty)' : link.replaceAll('\n', ' '), () {
        final parse = parseArtScrollLink(link);
        if (want is LinkProblem) {
          expect(parse.target, isNull, reason: '${parse.target}');
          expect(parse.problem, want);
        } else {
          final w = want as _Want;
          expect(parse.problem, isNull);
          expect(parse.target!.sku, w.sku);
          expect(parse.target!.file, w.file);
          expect(parse.target!.ids, w.ids);
        }
      });
    }
  });

  test('findArtScrollLink takes the first ArtScroll link in text', () {
    expect(
      findArtScrollLink('see https://example.com/a and https://app.artscroll.com/page/tal-bav-vil-shabbos-031a, then'),
      'https://app.artscroll.com/page/tal-bav-vil-shabbos-031a',
    );
    expect(findArtScrollLink('https://example.com/a'), isNull);
  });

  test('talmudFile reads a page of Talmud from its name', () {
    expect(talmudFile('tal-bav-eng-bava_kamma-002a.xml'), (talmud: 'bav', edition: 'eng', tractate: 'bava_kamma', daf: 2));
    expect(talmudFile('tal-bav-vil-shabbos-031b.xml')?.daf, 31);
    expect(talmudFile('tal-yer-heb-shabbos-012.xml')?.daf, isNull);
    expect(talmudFile('bome-01.xml'), isNull);
  });
}
