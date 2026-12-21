import 'dart:async';

import 'api.dart';
import 'search_engine.dart';

/// What the publisher's own search is asked: the words, how they combine,
/// and which side of the page to look in.
class ServerQuery {
  const ServerQuery(this.text, {this.mode = SearchMode.all, this.original = false});
  final String text;
  final SearchMode mode;

  /// The Hebrew/Aramaic original rather than the translation.
  final bool original;

  /// The request's parameters, less paging. `search_type` and `type` always
  /// go: without both the server ignores the words and answers with every
  /// phrase it has (some two million rows).
  Map<String, String> get params => {
        'search_string': text.trim(),
        'search_type': switch (mode) {
          SearchMode.all => 'ALL',
          SearchMode.exact => 'EXACT',
          SearchMode.any => 'ANY',
        },
        'type': original ? 'O' : 'T',
      };

  @override
  bool operator ==(Object other) => other is ServerQuery && other.text == text && other.mode == mode && other.original == original;

  @override
  int get hashCode => Object.hash(text, mode, original);
}

/// One row of the server's answer: a phrase, statement or footnote of some
/// volume, whether this account owns it or not.
class ServerHit {
  ServerHit({
    required this.id,
    required this.sku,
    required this.phraseId,
    required this.filename,
    required this.snippet,
    this.tocName1 = '',
    this.tocName2 = '',
    this.tocName1Orig = '',
    this.tocName2Orig = '',
    this.tractateName = '',
    this.titleLeft = '',
    this.titleRight = '',
    this.type = '',
    this.score = 0,
  });

  factory ServerHit.fromJson(Map<dynamic, dynamic> j) {
    String s(String key) {
      final v = j[key];
      return v == null ? '' : '$v'.trim();
    }

    final score = j['score'];
    return ServerHit(
      id: s('id'),
      sku: s('sku'),
      phraseId: s('phrase_id'),
      filename: s('filename'),
      snippet: s('snippet'),
      tocName1: s('toc_name1'),
      tocName2: s('toc_name2'),
      tocName1Orig: s('toc_name1_orig'),
      tocName2Orig: s('toc_name2_orig'),
      tractateName: s('tractate_name'),
      titleLeft: s('title_left'),
      titleRight: s('title_right'),
      type: s('type'),
      score: score is num ? score.toDouble() : double.tryParse('$score') ?? 0,
    );
  }

  /// The server's row id, unique across pages.
  final String id;
  final String sku;

  /// The element the hit is in — a statement, verse or footnote id the
  /// reader lands on.
  final String phraseId;
  final String filename;

  /// The matching text with the words in `<b>…</b>`; see [highlighted].
  final String snippet;
  final String tocName1, tocName2, tocName1Orig, tocName2Orig;
  final String tractateName, titleLeft, titleRight, type;
  final double score;

  bool get original => type == 'O';

  /// What tells two pages' rows apart when the server repeats one.
  String get key => id.isNotEmpty ? id : '$sku|$phraseId';

  /// Where the hit is, as the server names it: the book (the catalog's
  /// title when it knows the sku), then the page and its chapter. An
  /// original-text hit prefers the Hebrew names. Internal page names
  /// ("pg19b") and parts another already says ("II Samuel" beside "II Samuel")
  /// are left out.
  List<String> location({String book = ''}) {
    final names = original
        ? [tocName1Orig.isNotEmpty ? tocName1Orig : tocName1, tocName2Orig.isNotEmpty ? tocName2Orig : tocName2]
        : [tocName1, tocName2];
    final parts = [book.isNotEmpty ? book : tractateName, titleLeft, ...names]
        .where((p) => p.isNotEmpty && !RegExp(r'^pg\d', caseSensitive: false).hasMatch(p))
        .toList();
    final out = <String>[];
    for (final p in parts) {
      final lower = p.toLowerCase();
      if (out.any((o) => o.toLowerCase().contains(lower))) continue;
      out.removeWhere((o) => lower.contains(o.toLowerCase()));
      out.add(p);
    }
    return out;
  }

  List<SnippetPart> get highlighted => parseHighlighted(snippet);
}

class ServerPage {
  ServerPage({required this.total, required this.hits, int? rows}) : rows = rows ?? hits.length;

  /// Reads a `search` answer. Anything malformed is an empty page rather
  /// than a crash: the server's search is an extra, not the reader's ground.
  factory ServerPage.fromJson(dynamic json) {
    if (json is! Map) return ServerPage(total: 0, hits: const []);
    final total = json['total'];
    final rows = json['results'];
    return ServerPage(
      total: total is num ? total.toInt() : int.tryParse('$total') ?? 0,
      rows: rows is List ? rows.length : 0,
      hits: [
        if (rows is List)
          for (final r in rows)
            if (r is Map) ServerHit.fromJson(r),
      ].where((h) => h.sku.isNotEmpty && h.filename.isNotEmpty).toList(),
    );
  }

  final int total;
  final List<ServerHit> hits;

  /// Rows the server sent, kept or not: what says whether the page was full.
  final int rows;
}

/// The server's snippet markup as plain parts: `<b>…</b>` becomes a hit,
/// every other tag is dropped, and entities are decoded only after the
/// tags are found, so an escaped `&lt;b&gt;` stays literal text. Never
/// rendered as HTML. A stray `</b>` is ignored and an unclosed `<b>` runs to
/// the end; nested ones count as one.
List<SnippetPart> parseHighlighted(String markup) {
  final parts = <SnippetPart>[];
  var depth = 0;
  void add(String raw) {
    final text = decodeEntities(raw).replaceAll(RegExp(r'\s+'), ' ');
    if (text.isEmpty) return;
    final hit = depth > 0;
    if (parts.isNotEmpty && parts.last.hit == hit) {
      parts.last.text += text;
    } else {
      parts.add(SnippetPart(text, hit));
    }
  }

  final tag = RegExp(r'<(/?)([a-zA-Z][a-zA-Z0-9]*)\b[^<>]*>');
  var at = 0;
  for (final m in tag.allMatches(markup)) {
    add(markup.substring(at, m.start));
    at = m.end;
    if (m[2]!.toLowerCase() != 'b') continue;
    if (m[1]!.isEmpty) {
      depth++;
    } else if (depth > 0) {
      depth--;
    }
  }
  add(markup.substring(at));

  // A space between two lit words joins them, so a phrase reads as one
  // highlight; the ends are trimmed.
  for (var i = 1; i < parts.length - 1; i++) {
    if (!parts[i].hit && parts[i].text.trim().isEmpty && parts[i - 1].hit && parts[i + 1].hit) {
      parts[i - 1].text += parts[i].text + parts[i + 1].text;
      parts.removeRange(i, i + 2);
      i--;
    }
  }
  if (parts.isNotEmpty) {
    parts.first.text = parts.first.text.trimLeft();
    parts.last.text = parts.last.text.trimRight();
    parts.removeWhere((p) => p.text.isEmpty);
  }
  return parts;
}

const _named = {'amp': '&', 'lt': '<', 'gt': '>', 'quot': '"', 'apos': "'", 'nbsp': ' '};

String decodeEntities(String text) => text.replaceAllMapped(RegExp(r'&(#x[0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);'), (m) {
      final name = m[1]!;
      final named = _named[name.toLowerCase()];
      if (named != null) return named;
      final code = name.startsWith('#x') || name.startsWith('#X')
          ? int.tryParse(name.substring(2), radix: 16)
          : name.startsWith('#')
              ? int.tryParse(name.substring(1))
              : null;
      if (code == null || code <= 0 || code > 0x10FFFF || (code >= 0xD800 && code <= 0xDFFF)) return m[0]!;
      return String.fromCharCode(code);
    });

/// Why the server's search has nothing to show.
enum ServerFailure {
  /// No connection, or no session yet: the local scopes still work.
  offline,

  /// The server answered with a refusal or an error of its own.
  refused,
}

typedef ServerFetch = Future<ServerPage> Function(ServerQuery query, int start, int limit);

/// The server's results for one query, a page at a time.
///
/// Requests cannot be aborted mid-flight, so a newer query (or [clear])
/// bumps a generation and any answer to an older one is dropped on arrival.
class ServerPager {
  ServerPager(this._fetch, this._changed);

  final ServerFetch _fetch;
  final void Function() _changed;

  static const pageSize = 20;

  ServerQuery? query;
  final List<ServerHit> hits = [];
  final Set<String> _seen = {};
  int total = 0;
  bool loading = false;
  ServerFailure? failure;
  String message = '';
  bool _exhausted = false;
  int _next = 0;
  int _generation = 0;

  bool get done => _exhausted || (query != null && !loading && failure == null && _next >= total);

  void clear() {
    _generation++;
    query = null;
    hits.clear();
    _seen.clear();
    total = 0;
    loading = false;
    failure = null;
    message = '';
    _exhausted = false;
    _next = 0;
    _changed();
  }

  /// Starts [q] over from its first page.
  Future<void> start(ServerQuery q) {
    clear();
    query = q;
    return _load();
  }

  /// The next page, unless one is already on its way or there is no more.
  Future<void> more() async {
    if (query == null || loading || failure != null || done) return;
    await _load();
  }

  /// After a failure: the page that failed, again.
  Future<void> retry() async {
    if (query == null || loading) return;
    failure = null;
    await _load();
  }

  Future<void> _load() async {
    final generation = _generation;
    final q = query!;
    loading = true;
    _changed();
    try {
      final page = await _fetch(q, _next, pageSize);
      if (generation != _generation) return;
      total = page.total;
      _next += pageSize;
      final fresh = page.hits.where((h) => _seen.add(h.key)).toList();
      hits.addAll(fresh);
      // A short or empty page means the server has no more, whatever its
      // total said.
      if (page.rows < pageSize) _exhausted = true;
    } on ArtScrollApiError catch (e) {
      if (generation != _generation) return;
      failure = ServerFailure.refused;
      message = e.apiError;
    } on HttpStatusError catch (e) {
      if (generation != _generation) return;
      failure = ServerFailure.refused;
      message = '$e';
    } on FormatException catch (e) {
      if (generation != _generation) return;
      failure = ServerFailure.refused;
      message = e.message;
    } catch (_) {
      // Anything else is the network: a timeout, a dropped connection.
      if (generation != _generation) return;
      failure = ServerFailure.offline;
    } finally {
      if (generation == _generation) {
        loading = false;
        _changed();
      }
    }
  }
}
