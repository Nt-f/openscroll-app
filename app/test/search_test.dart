import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openscroll/core/api.dart';
import 'package:openscroll/core/search_engine.dart';
import 'package:openscroll/core/server_search.dart';
import 'package:openscroll/core/transport.dart';
import 'package:openscroll/render/model.dart';
import 'package:openscroll/render/xml_renderer.dart';

Passage passage(String anchor, String en, {String he = ''}) =>
    Passage(file: 'f.xml', anchor: anchor, section: 'S', heading: '', en: en, he: he);

List<String> found(Scorer scorer, String text, SearchMode mode) =>
    (scorer.find(SearchQuery(text, mode: mode), sku: 'X', book: 'B').map((h) => h.passage.anchor).toList()..sort());

/// A synthetic row in the shape the server answers with (2026-11-19).
Map<String, dynamic> row(String id, {String sku = 'TANACH', String snippet = 'x <b>y</b>', String type = 'T'}) => {
      'id': id,
      'sku': sku,
      'phrase_id': 'tan-9-3-eng-s-$id',
      'filename': 'tan-9-3.xml',
      'page_id': '13986',
      'page_type': 'tanach',
      'toc_name1': 'II Samuel',
      'toc_name2': 'Chapter 3',
      'toc_name1_orig': 'שמואל ב',
      'toc_name2_orig': 'פרק ג',
      'tractate_name': 'Jaffa Tanach',
      'title_left': 'II Samuel',
      'title_right': 'II Samuel / Chapter 3:14',
      'type': type,
      'section': 'T',
      'score': 6.5,
      'snippet': snippet,
    };

String plain(List<SnippetPart> parts) => parts.map((p) => p.text).join();
List<String> lit(List<SnippetPart> parts) => [for (final p in parts) if (p.hit) p.text];

void main() {
  group('local search modes', () {
    final scorer = Scorer([
      passage('a', 'Give me my wife Michal, whom I betrothed'),
      passage('b', 'Michal was given to Palti; my wife, said David'),
      passage('c', 'David kept the Shabbos candles lit'),
      passage('d', 'The sabbath of the land'),
      passage('e', 'A wife of valour'),
    ]);

    test('all these words wants every word, in any order', () {
      expect(found(scorer, 'wife Michal', SearchMode.all), ['a', 'b']);
      expect(found(scorer, 'wife David', SearchMode.all), ['b']);
    });

    test('little words rank but are not required', () {
      // "of" is not in passage b; "wife" and "David" are.
      expect(found(scorer, 'wife of David', SearchMode.all), ['b']);
      expect(SearchQuery('David of', mode: SearchMode.all).groups, 1);
      // Only as typed: "off" folds like "of" but is a word to insist on.
      expect(SearchQuery('David off', mode: SearchMode.all).groups, 2);
    });

    test('any of these words takes either', () {
      expect(found(scorer, 'Michal valour', SearchMode.any), ['a', 'b', 'e']);
    });

    test('a concept synonym stands in for its word under all', () {
      expect(found(scorer, 'sabbath candles', SearchMode.all), ['c']);
    });

    test('exact phrase wants the words together, in order, stopwords and all', () {
      expect(found(scorer, 'my wife Michal', SearchMode.exact), ['a']);
      expect(found(scorer, 'Michal wife', SearchMode.exact), isEmpty);
      expect(found(scorer, 'the land', SearchMode.exact), ['d']);
      // "of the land" is a phrase; "of" and "the" are not dropped from it.
      expect(found(scorer, 'sabbath of the land', SearchMode.exact), ['d']);
    });

    test('exact phrase does not fold spellings or reach for synonyms', () {
      expect(found(scorer, 'shabbat candles', SearchMode.exact), isEmpty);
      expect(found(scorer, 'shabbos candles', SearchMode.exact), ['c']);
    });

    test('exact phrase matches Hebrew on its own side, without vowels', () {
      final s = Scorer([passage('h', 'Give', he: 'תְּנָה אֶת אִשְׁתִּי אֶת מִיכַל'), passage('i', '', he: 'מיכל את אשתי')]);
      expect(found(s, 'את מיכל', SearchMode.exact), ['h']);
    });

    test('the any-mode search keeps its old signature', () {
      expect(scorer.search(expandQuery('valour'), sku: 'X', book: 'B').single.passage.anchor, 'e');
    });

    test('an exact snippet lights the phrase, not every stray word of it', () {
      final q = SearchQuery('my wife', mode: SearchMode.exact);
      final parts = snippet('Of my house and my wife, the wife said', q.terms, phrase: q.phrase);
      expect(lit(parts), ['my wife,']);
    });
  });

  test('a hit in a footnote lands on the passage that cites it', () {
    const xml = '''<page type="3part"><talmud><section><statement id="x-st-1"><statement-para><phrase id="a"><translation>Opening.</translation></phrase></statement-para></statement>
<statement id="x-st-2"><statement-para><phrase id="b"><translation>Body<xref rid="x-fn-1">1</xref></translation></phrase></statement-para></statement></section></talmud>
<fn-group><footnote id="x-fn-1"><p>The note.</p></footnote></fn-group></page>''';
    final doc = renderSection('x.xml', xml, const RenderOptions(mode: 'translation'));
    expect(doc.idIndex.containsKey('x-fn-1'), isFalse);
    expect(doc.blockOf('x-fn-1'), doc.idIndex['x-st-2']);
    expect(doc.blockOf('x-st-1'), doc.idIndex['x-st-1']);
  });

  group('snippet markup', () {
    test('bold runs are hits; the space between two joins them', () {
      final parts = parseHighlighted(' AS IT IS STATED: <b>GIVE</b> <b>ME</b> <b>MY</b> <b>WIFE</b>, <b>MICHAL</b>, WHOM I');
      expect(plain(parts), 'AS IT IS STATED: GIVE ME MY WIFE, MICHAL, WHOM I');
      expect(lit(parts), ['GIVE ME MY WIFE', 'MICHAL']);
    });

    test('escaped tags stay text, entities decode once', () {
      final parts = parseHighlighted('a &lt;b&gt;not bold&lt;/b&gt; &amp;amp; <b>R&#233;sum&#xE9;</b>');
      expect(plain(parts), 'a <b>not bold</b> &amp; Résumé');
      expect(lit(parts), ['Résumé']);
    });

    test('other tags are dropped, never rendered', () {
      final parts = parseHighlighted('<script>alert(1)</script><i>soft</i> <B class="x">loud</B><img src=x onerror=y>');
      expect(plain(parts), 'alert(1)soft loud');
      expect(lit(parts), ['loud']);
    });

    test('nested, stray and unclosed tags', () {
      expect(lit(parseHighlighted('<b>outer <b>inner</b> still</b> plain')), ['outer inner still']);
      expect(lit(parseHighlighted('plain</b> then <b>lit')), ['lit']);
      expect(plain(parseHighlighted('plain</b> then <b>lit')), 'plain then lit');
      expect(lit(parseHighlighted('a < b and c > d')), isEmpty);
      expect(plain(parseHighlighted('a < b and c > d')), 'a < b and c > d');
    });

    test('a bad numeric entity is left as written', () {
      expect(plain(parseHighlighted('&#xD800; &#99999999; &bogus;')), '&#xD800; &#99999999; &bogus;');
    });
  });

  group('server results', () {
    test('a page parses, skipping rows that cannot be opened', () {
      final page = ServerPage.fromJson({
        'total': '3',
        'results': [
          row('1'),
          {'sku': 'X'}, // no file: nowhere to go
          'junk',
          row('2', sku: 'CHUEI', type: 'O'),
        ],
      });
      expect(page.total, 3);
      expect(page.hits.map((h) => h.sku), ['TANACH', 'CHUEI']);
      final h = page.hits.first;
      expect(h.phraseId, 'tan-9-3-eng-s-1');
      expect(h.filename, 'tan-9-3.xml');
      expect(h.score, 6.5);
      expect(ServerPage.fromJson(null).hits, isEmpty);
      expect(ServerPage.fromJson({'total': 0}).total, 0);
    });

    test('the location line drops repeats and internal page names', () {
      expect(ServerHit.fromJson(row('1')).location(), ['Jaffa Tanach', 'II Samuel', 'Chapter 3']);
      expect(ServerHit.fromJson(row('1', type: 'O')).location(book: 'Tanach'), ['Tanach', 'II Samuel', 'שמואל ב', 'פרק ג']);
      final talmud = ServerHit.fromJson({
        ...row('1'),
        'tractate_name': 'Sanhedrin',
        'title_left': 'Sanhedrin 19b',
        'toc_name1': 'CHAPTER TWO',
        'toc_name2': 'pg19b',
      });
      expect(talmud.location(), ['Sanhedrin 19b', 'CHAPTER TWO']);
    });

    test('every query names its type and search type', () {
      expect(const ServerQuery('a b').params, {'search_string': 'a b', 'search_type': 'ALL', 'type': 'T'});
      expect(const ServerQuery(' x ', mode: SearchMode.exact, original: true).params, {'search_string': 'x', 'search_type': 'EXACT', 'type': 'O'});
      expect(const ServerQuery('x', mode: SearchMode.any).params['search_type'], 'ANY');
    });

    test('the API sends a signed search and reads the plain envelope', () async {
      late Map<String, String> sent;
      final client = MockClient((request) async {
        sent = Uri.splitQueryString(request.body);
        return http.Response.bytes(utf8.encode(jsonEncode({'total': 1, 'results': [row('1')]})), 200);
      });
      final api = ArtScrollApi('0123456789abcdef0123456789abcdef', Transport(client: client));
      final page = await api.search(const ServerQuery('Give me my wife Michal', mode: SearchMode.exact), start: 20, limit: 20);
      expect(sent['_method'], 'search');
      expect(sent['search_string'], 'Give me my wife Michal');
      expect(sent['search_type'], 'EXACT');
      expect(sent['type'], 'T');
      expect(sent['start'], '20');
      expect(sent['limit'], '20');
      expect(sent['_signature'], isNotEmpty);
      expect(page.hits.single.sku, 'TANACH');
    });

    test('whether a sku opens costs one row of its contents', () async {
      final asked = <Map<String, String>>[];
      final client = MockClient((request) async {
        final form = Uri.splitQueryString(request.body);
        asked.add(form);
        return http.Response(jsonEncode({'error': 'API Error: User Does Not Have Access to SKU: ${form['sku']}'}), 200);
      });
      final api = ArtScrollApi('0123456789abcdef0123456789abcdef', Transport(client: client));
      expect(await api.canOpen('CHUEI'), isFalse);
      expect(asked.single['_method'], 'page');
      expect(asked.single['limit'], '1');
    });

    test('the API turns a server error into a refusal', () async {
      final client = MockClient((_) async => http.Response(jsonEncode({'error': 'ERROR_BAD_TOKEN'}), 200));
      final api = ArtScrollApi('0123456789abcdef0123456789abcdef', Transport(client: client));
      expect(api.search(const ServerQuery('x')), throwsA(isA<ArtScrollApiError>()));
    });
  });

  group('server paging', () {
    ServerPage pageOf(int start, int count, {int total = 45}) =>
        ServerPage(total: total, hits: [for (var i = start; i < start + count; i++) ServerHit.fromJson(row('$i'))]);

    test('pages of twenty until the server runs out', () async {
      final asked = <int>[];
      final pager = ServerPager((q, start, limit) async {
        asked.add(start);
        expect(limit, 20);
        return pageOf(start, start + limit > 45 ? 45 - start : limit);
      }, () {});
      await pager.start(const ServerQuery('x'));
      expect(pager.hits, hasLength(20));
      expect(pager.done, isFalse);
      await pager.more();
      await pager.more();
      expect(pager.hits, hasLength(45));
      expect(pager.done, isTrue);
      await pager.more();
      expect(asked, [0, 20, 40]);
    });

    test('a load already on its way is not asked for twice', () async {
      final gate = Completer<void>();
      var calls = 0;
      final pager = ServerPager((q, start, limit) async {
        calls++;
        if (start > 0) await gate.future;
        return pageOf(start, 20, total: 100);
      }, () {});
      await pager.start(const ServerQuery('x'));
      final a = pager.more();
      final b = pager.more();
      gate.complete();
      await Future.wait([a, b]);
      expect(calls, 2);
      expect(pager.hits, hasLength(40));
    });

    test('a full page with a row it could not use is still a full page', () async {
      final pager = ServerPager((q, start, limit) async {
        final p = pageOf(start, 19, total: 100);
        return ServerPage(total: p.total, hits: p.hits, rows: 20);
      }, () {});
      await pager.start(const ServerQuery('x'));
      expect(pager.done, isFalse);
    });

    test('a repeated row is shown once', () async {
      final pager = ServerPager((q, start, limit) async => pageOf(0, 20, total: 100), () {});
      await pager.start(const ServerQuery('x'));
      await pager.more();
      expect(pager.hits, hasLength(20));
    });

    test('an answer to an older query is dropped', () async {
      final slow = Completer<ServerPage>();
      final pager = ServerPager((q, start, limit) => q.text == 'old' ? slow.future : Future.value(pageOf(0, 3, total: 3)), () {});
      final old = pager.start(const ServerQuery('old'));
      await pager.start(const ServerQuery('new'));
      slow.complete(pageOf(100, 20, total: 999));
      await old;
      expect(pager.query!.text, 'new');
      expect(pager.total, 3);
      expect(pager.hits, hasLength(3));
      expect(pager.loading, isFalse);
    });

    test('no connection is offline; a server error is a refusal with its words', () async {
      final offline = ServerPager((q, s, l) => Future.error(TimeoutException('slow')), () {});
      await offline.start(const ServerQuery('x'));
      expect(offline.failure, ServerFailure.offline);

      var fail = true;
      final refused = ServerPager((q, s, l) async {
        if (fail) throw ArtScrollApiError('ERROR_SEARCH');
        return pageOf(0, 2, total: 2);
      }, () {});
      await refused.start(const ServerQuery('x'));
      expect(refused.failure, ServerFailure.refused);
      expect(refused.message, 'ERROR_SEARCH');
      fail = false;
      await refused.retry();
      expect(refused.failure, isNull);
      expect(refused.hits, hasLength(2));
    });
  });
}
