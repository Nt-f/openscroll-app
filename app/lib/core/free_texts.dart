import 'dart:convert';
import 'dart:typed_data';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;

import 'catalog.dart';
import 'transport.dart';
import 'workers.dart';

/// The free edition of the library: the Steinsaltz Gemara and other texts
/// that may be read by anyone, from Sefaria (https://www.sefaria.org), for a
/// reader whose account does not have ArtScroll's.
///
/// It is made to be an edition like any other. Its books are on the shelves
/// (core/catalog.dart), under a `lang` of their own, and a page of one,
/// fetched, is written out as the XML the publisher's pages come in: so the
/// reader, its views, search, downloads and read-along need know nothing of
/// where it came from. ArtScrollApi hands requests for its files here.
///
/// Which books, in which editions, is worked out beforehand
/// (tool/build_free_books.py → assets/data/free_books.json); an edition is
/// used only if its own licence lets a free app show it, and that is looked
/// at again on whatever arrives. Each page names its edition and licence.
///
/// ([freeLang] and [isFreeSku] are core/catalog.dart's.)
bool isFreeFile(String name) => name.startsWith('sef-') || name.startsWith('tal-bav-sef-');

/// Sefaria could not be reached, or would not answer: nothing to do with
/// ArtScroll, or with whether there is a connection to it.
class FreeTextUnavailable implements Exception {
  FreeTextUnavailable(this.what);
  final String what;
  @override
  String toString() => 'Sefaria: $what';
}

/// The licences under which a free app may show a text.
const _open = {'Public Domain', 'PD', 'CC0', 'CC-BY', 'CC-BY-SA', 'CC-BY-NC'};

/// One edition of a text: its file in the export, what Sefaria calls it, and
/// its licence.
class FreeVersion {
  FreeVersion.fromJson(Map<String, dynamic> j)
      : file = j['file'] as String,
        name = j['version'] as String,
        licence = j['licence'] as String;
  final String file, name, licence;

  /// How a page credits it.
  String get credit => switch (name) {
        final n when n.startsWith('William Davidson Edition') => 'Koren – Steinsaltz, William Davidson Edition',
        _ => name,
      };
}

class FreeBook {
  FreeBook.fromJson(Map<String, dynamic> j)
      : sku = j['sku'] as String,
        shelf = j['shelf'] as String,
        slug = j['slug'] as String,
        title = j['title'] as String,
        heTitle = (j['heTitle'] ?? '') as String,
        ref = j['sefaria'] as String,
        dir = j['dir'] as String,
        hebrew = FreeVersion.fromJson(j['he'] as Map<String, dynamic>),
        english = j['en'] == null ? null : FreeVersion.fromJson(j['en'] as Map<String, dynamic>),
        sections = [
          for (final r in j['sections'] as List)
            for (var i = (r as List)[0] as int; i <= (r[1] as int); i++) i,
        ];

  final String sku, shelf, slug, title, heTitle;

  /// Sefaria's name for it, and its folder in the export.
  final String ref, dir;
  final FreeVersion hebrew;
  final FreeVersion? english;

  /// Its sections, by their place in Sefaria's list: an amud (2 is 2a) or a
  /// chapter (0 is the first).
  final List<int> sections;

  bool get talmud => shelf == 'talmud-bavli';

  /// "2a", or "5".
  String sectionName(int i) => talmud ? '${i ~/ 2 + 1}${i.isEven ? 'a' : 'b'}' : '${i + 1}';

  String fileOf(int i) => talmud
      ? 'tal-bav-sef-${slug.replaceAll('-', '_')}-${sectionName(i).padLeft(4, '0')}.xml'
      : 'sef-${sku.substring(4).toLowerCase()}-${'${i + 1}'.padLeft(3, '0')}.xml';

  /// It on the shelf.
  CatalogBook get onShelf => CatalogBook(
        id: '$shelf:$freeLang:$slug',
        slug: slug,
        category: shelf,
        cat1: '',
        lang: freeLang,
        title: title,
        description: english?.credit ?? hebrew.credit,
        volumes: [CatalogVolume(sku: sku, label: '', seq: 1, range: '', span: null, subtitle: '')],
      );

  /// Its contents, as the store's own are: a row for each section, named so
  /// that daily learning finds the day's portion (core/daily_learning.dart).
  List<Map<String, String>> get contents => [
        for (final i in sections)
          {
            'filename': fileOf(i),
            'toc_name1': talmud ? '' : '${shelf == 'halachah' ? 'Siman' : 'Chapter'} ${i + 1}',
            'toc_name2': talmud ? 'pg${sectionName(i)}' : '',
            'page_type': 'translation',
            'tractate_name': title,
            'sku': sku,
          },
      ];
}

/// The books of the free edition, and the fetching of them.
class FreeTexts {
  FreeTexts(this.books, {this.client, bool? web}) : _web = web ?? Transport.isWeb {
    for (final b in books) {
      _bySku[b.sku] = b;
      for (final i in b.sections) {
        _byFile[b.fileOf(i)] = (b, i);
      }
    }
  }

  factory FreeTexts.parse(String json, {http.Client? client, bool? web}) =>
      FreeTexts([for (final b in jsonDecode(json) as List) FreeBook.fromJson(b as Map<String, dynamic>)], client: client, web: web);

  final List<FreeBook> books;
  final Map<String, FreeBook> _bySku = {};
  final Map<String, (FreeBook, int)> _byFile = {};
  final http.Client? client;

  /// The export has no CORS headers, so a browser may only use the API.
  final bool _web;

  FreeBook? book(String sku) => _bySku[sku];

  static const _export = 'https://storage.googleapis.com/sefaria-export/';
  static const _api = 'https://www.sefaria.org/api/v3/texts/';

  /// A page of a free book, as XML.
  Future<Uint8List> page(String file) async {
    final (book, i) = _byFile[file] ?? (throw FormatException('No free text for $file'));
    var texts = await _whole[book.sku]?.then<_Texts?>((b) => b.at(i), onError: (_) => null);
    if (texts == null) {
      try {
        texts = await _section(book, i);
      } catch (_) {
        // The API may turn a caller without a key away one day; the export,
        // one file for the whole book, is open to all.
        if (_web) rethrow;
        texts = (await _book(book)).at(i);
      }
    }
    if (texts.hebrew.isEmpty && texts.english.isEmpty) throw FormatException('No text in $file');
    return Workers.run(_xml, (page: FreePage.of(book, i), hebrew: texts.hebrew, english: texts.english), weight: 1 << 16, urgent: true);
  }

  /// Has [sku] at hand whole before its pages are asked for one by one: the
  /// way Sefaria asks for a book to be downloaded, and a single request.
  Future<void> prepare(String sku) async {
    final book = _bySku[sku];
    if (_web || book == null) return;
    await _book(book);
  }

  final Map<String, Future<_Book>> _whole = {};

  Future<_Book> _book(FreeBook book) {
    final held = _whole.remove(book.sku);
    final loading = held ?? _load(book);
    _whole[book.sku] = loading;
    // As many as are downloaded side by side.
    while (_whole.length > 3) {
      _whole.remove(_whole.keys.first);
    }
    if (held == null) {
      loading.then((_) {}, onError: (Object _) {
        if (identical(_whole[book.sku], loading)) _whole.remove(book.sku);
      });
    }
    return loading;
  }

  Future<_Book> _load(FreeBook book) async {
    Future<List<List<String>>> side(FreeVersion? v) async {
      if (v == null) return const [];
      final path = '${book.dir}/${v.file}.json'.split('/').map(Uri.encodeComponent).join('/');
      final body = await _get(Uri.parse('$_export$path'), const Duration(seconds: 90));
      return Workers.run(_exported, body, weight: body.length);
    }

    final (hebrew, english) = await (side(book.hebrew), side(book.english)).wait;
    return _Book(hebrew, english);
  }

  Future<_Texts> _section(FreeBook book, int i) async {
    final ref = Uri.encodeComponent('${book.ref} ${book.sectionName(i)}'.replaceAll(' ', '_'));
    final uri = Uri.parse('$_api$ref').replace(queryParameters: {
      'version': ['hebrew|${book.hebrew.name}', if (book.english != null) 'english|${book.english!.name}'],
    });
    final json = jsonDecode(utf8.decode(await _get(uri, const Duration(seconds: 20))));
    final versions = json is Map ? json['versions'] : null;
    if (versions is! List || versions.isEmpty) throw FreeTextUnavailable('no text for ${book.ref} ${book.sectionName(i)}');
    List<String> side(FreeVersion? wanted) => [
          for (final v in versions)
            if (wanted != null && v is Map && v['versionTitle'] == wanted.name && _open.contains(v['license'])) ..._lines(v['text']),
        ];
    return _Texts(side(book.hebrew), side(book.english));
  }

  Future<Uint8List> _get(Uri uri, Duration limit) async {
    try {
      final r = await (client?.get(uri) ?? http.get(uri)).timeout(limit);
      if (r.statusCode != 200) throw FreeTextUnavailable('answered ${r.statusCode}');
      return r.bodyBytes;
    } on FreeTextUnavailable {
      rethrow;
    } catch (e) {
      throw FreeTextUnavailable('$e');
    }
  }
}

class _Texts {
  _Texts(this.hebrew, this.english);
  final List<String> hebrew, english;
}

class _Book {
  _Book(this.hebrew, this.english);
  final List<List<String>> hebrew, english;
  _Texts at(int i) => _Texts(i < hebrew.length ? hebrew[i] : const [], i < english.length ? english[i] : const []);
}

/// A section's lines, one string each whatever was nested in them.
List<String> _lines(dynamic section) {
  String flat(dynamic v) => v is List ? v.map(flat).where((s) => s.isNotEmpty).join(' ') : '${v ?? ''}';
  return section is List ? [for (final line in section) flat(line)] : [if (section is String) section];
}

List<List<String>> _exported(Uint8List body) {
  final json = jsonDecode(utf8.decode(body));
  if (json is! Map || !_open.contains(json['license']) || json['text'] is! List) throw const FormatException('Not a text that may be shown');
  return [for (final section in json['text'] as List) _lines(section)];
}

// ── A page of it, as the publisher's pages are written ──────────────────────

/// What a page says of itself.
class FreePage {
  const FreePage({required this.id, required this.title, required this.heTitle, required this.section, required this.talmud, required this.numbered, required this.credits});

  FreePage.of(FreeBook book, int i)
      : id = book.fileOf(i).replaceFirst('.xml', ''),
        title = book.title,
        heTitle = book.heTitle,
        section = book.sectionName(i),
        talmud = book.talmud,
        numbered = !book.talmud,
        credits = {for (final v in [book.hebrew, ?book.english]) '${v.credit} (${v.licence})'}.toList();

  final String id, title, heTitle, section;
  final bool talmud;

  /// Whether its lines are counted (verses, mishnayos, halachos).
  final bool numbered;
  final List<String> credits;
}

Uint8List _xml(({FreePage page, List<String> hebrew, List<String> english}) j) => Uint8List.fromList(utf8.encode(freePageXml(j.page, j.hebrew, j.english)));

final _heading = RegExp(r'^\s*(?:<br\s*/?>\s*)*<(strong|b)>\s*(MISHNA|GEMARA)\s*:?\s*</\1>\s*:?\s*', caseSensitive: false);
final _heHeading = RegExp(r'^\s*(?:<[^>]+>)*\s*(?:מַתְנִי[׳’\x27]|מתני[׳’\x27]|גְּמָ[׳’\x27]|גמ[׳’\x27])\s*(?:</[^>]+>)*\s*');

/// Line by line, the Hebrew and its English together as one phrase, the way
/// the elucidated Gemara pairs them.
String freePageXml(FreePage page, List<String> hebrew, List<String> english) {
  final out = StringBuffer()
    ..write('<page id="${page.id}" type="${page.talmud ? 'translation' : 'mishnah'}" language="English" tractate="${_escape(page.title)}" orig-tractate="${_escape(page.heTitle)}">')
    ..write('<talmud id="${page.id}-talmud">');
  var open = false;
  void section(String? title) {
    if (open) out.write('</section>');
    open = true;
    out.write(title == null ? '<section>' : '<section sec-type="$title"><title>$title</title>');
  }

  final n = hebrew.length > english.length ? hebrew.length : english.length;
  for (var i = 0; i < n; i++) {
    var he = i < hebrew.length ? hebrew[i] : '', en = i < english.length ? english[i] : '';
    if (page.talmud) {
      if (_heading.firstMatch(en) case final m?) {
        section(m[2]!.toUpperCase() == 'MISHNA' ? 'Mishnah' : 'Gemara');
        en = en.substring(m.end);
        he = he.replaceFirst(_heHeading, '');
      }
    }
    final original = _inline(he), translation = _inline(en);
    if (original.isEmpty && translation.isEmpty) continue;
    if (!open) section(null);
    final line = i + 1;
    out.write('<statement id="${page.id}-st-$line">');
    if (page.numbered) out.write('<statement-nbr>[$line] </statement-nbr>');
    out.write('<statement-para id="${page.id}-p-$line"><phrase id="${page.id}-ph-$line">');
    if (original.isNotEmpty) out.write('<original>$original</original> ');
    if (translation.isNotEmpty) out.write('<ts>— </ts><translation>$translation</translation>');
    out.write('</phrase></statement-para></statement>');
  }
  if (open) out.write('</section>');
  out.write('<eop-annotation>${_escape('${page.credits.join(' · ')} · Sefaria.org')}</eop-annotation></talmud></page>');
  return out.toString();
}

/// A line's HTML as the renderer's own markup: its bold and italics, no
/// footnotes, and of a word written one way and read another, the reading.
String _inline(String html) {
  if (html.isEmpty) return '';
  final out = StringBuffer();
  void walk(dom.Node node) {
    if (node is dom.Text) {
      out.write(_escape(node.data));
      return;
    }
    if (node is! dom.Element) return;
    final classes = node.classes;
    if (classes.any((c) => c.startsWith('footnote')) || classes.contains('mam-kq-k')) return;
    final tag = switch (node.localName) { 'b' || 'strong' => 'bold', 'i' || 'em' => 'italic', _ => null };
    if (node.localName == 'br') out.write(' ');
    if (tag != null) out.write('<$tag>');
    node.nodes.forEach(walk);
    if (tag != null) out.write('</$tag>');
  }

  html_parser.parseFragment(html).nodes.forEach(walk);
  return out.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
}

String _escape(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;').replaceAll(RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f]'), '');
