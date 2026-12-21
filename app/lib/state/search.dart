import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/catalog.dart';
import '../core/search_engine.dart';
import '../core/server_search.dart';
import '../core/toc.dart';
import 'session.dart';

/// Where a search looks. The first three read only what is downloaded and
/// work offline; [library] asks ArtScroll's server, which searches every
/// volume it sells, owned or not.
enum SearchScope { volume, book, everything, library }

class SearchResults {
  SearchResults({required this.hits, required this.query, required this.searched, required this.missing});
  final List<Hit> hits;
  final SearchQuery query;
  List<QueryTerm> get terms => query.terms;

  /// Volumes searched, and volumes in scope with nothing downloaded — so an
  /// empty result is never ambiguous between "not there" and "not here".
  final int searched;
  final int missing;
}

/// Search over what is downloaded. Searching never downloads: the index is
/// built from the offline cache and stored back into it, so the second
/// search of a book is instant and the first works on a plane.
class SearchState extends ChangeNotifier {
  SearchState(this._session, {ServerFetch? serverFetch, this.accessProbe}) {
    server = ServerPager(serverFetch ?? _fetch, notifyListeners);
  }
  final Session _session;

  /// Stands in for asking the store whether a sku opens (tests).
  final Future<bool> Function(String sku)? accessProbe;

  /// The server's results, for the entire-library scope.
  late final ServerPager server;

  /// Each sku's question, asked or on its way, this session.
  final Map<String, Future<void>> _probes = {};

  /// Settles, one sku at a time, whether this account owns the volumes the
  /// server's results come from — they are the whole library, mostly not
  /// owned, and what [LibraryState.access] knows is only what has been tried.
  /// One row of contents per sku, and each sku once: a second caller waits
  /// on the first's answer. [note] records it; a dropped connection leaves
  /// the sku unknown, to ask again.
  ///
  /// [fresh] asks again whatever was answered before, for a reader's own
  /// tap: the book may have been bought since. The list's marking (asked in
  /// the background as results arrive) takes the session's answer.
  Future<void> settleAccess(Iterable<String> skus, void Function(String sku, bool ok) note, {bool fresh = false}) async {
    for (final sku in skus) {
      if (fresh) _probes.remove(sku);
      await (_probes[sku] ??= _probe(sku, note));
    }
  }

  Future<void> _probe(String sku, void Function(String sku, bool ok) note) async {
    try {
      final ask = accessProbe ??
          (String s) async {
            await _session.ready();
            return _session.api.canOpen(s);
          };
      note(sku, await ask(sku));
    } catch (_) {
      _probes.remove(sku);
    }
  }

  Future<ServerPage> _fetch(ServerQuery query, int start, int limit) async {
    // Offline the request would only wait out its timeout to fail.
    if (_session.state == SessionState.offline) throw const _Offline();
    await _session.ready();
    if (_session.state != SessionState.ready) throw const _Offline();
    // Read at call time: a new proxy address rebuilds the client.
    return _session.api.search(query, start: start, limit: limit);
  }

  /// Asks the server. Any local search still running is left to finish
  /// unseen: its results belong to the other scopes.
  Future<void> searchServer(ServerQuery query) {
    if (query.text.trim().isEmpty) {
      server.clear();
      return Future.value();
    }
    if (query == server.query && server.failure == null) return Future.value();
    return server.start(query);
  }

  final Map<String, Scorer> _scorers = {};
  int _generation = 0;
  bool busy = false;
  /// The volume being indexed, by name; the interface words it.
  String status = '';
  SearchResults? results;

  Future<Scorer?> _scorerFor(String sku) async {
    final held = _scorers[sku];
    if (held != null) return held;
    final store = _session.store;
    final saved = await store.loadDerived('search:$sku');
    if (saved is Map && saved['v'] == indexVersion && saved['p'] is List) {
      final passages = (saved['p'] as List).map((j) => Passage.fromJson(j as Map<String, dynamic>)).toList();
      return _scorers[sku] = Scorer(passages);
    }
    final toc = await store.cachedContents(sku);
    if (toc == null) return null;
    final entries = TocEntry.listFrom(toc);
    final seen = <String>{};
    final passages = <Passage>[];
    for (final e in entries) {
      final file = e.filename;
      if (!file.endsWith('.xml') || !seen.add(file)) continue;
      final xml = await store.readText(file);
      if (xml == null) continue;
      passages.addAll(await compute(_extract, (xml, file, sectionLabel(e))));
    }
    if (passages.isEmpty) return null;
    await store.saveDerived('search:$sku', {'v': indexVersion, 'p': passages.map((p) => p.toJson()).toList()});
    return _scorers[sku] = Scorer(passages);
  }

  Future<void> search(String text, List<String> skus, Catalog catalog, {SearchMode mode = SearchMode.all}) async {
    final generation = ++_generation;
    final query = SearchQuery(text, mode: mode);
    if (query.isEmpty) {
      results = null;
      status = '';
      notifyListeners();
      return;
    }
    busy = true;
    notifyListeners();
    final hits = <Hit>[];
    var searched = 0;
    var missing = 0;
    for (final sku in skus) {
      if (generation != _generation) return;
      if (await _session.store.cachedContents(sku) == null) {
        missing++;
        continue;
      }
      status = catalog.volumeBySku(sku)?.displayName ?? sku;
      notifyListeners();
      final scorer = await _scorerFor(sku);
      if (scorer == null) {
        missing++;
        continue;
      }
      searched++;
      hits.addAll(scorer.find(query, sku: sku, book: catalog.bookBySku(sku)?.title ?? sku));
    }
    if (generation != _generation) return;
    hits.sort((a, b) => b.score.compareTo(a.score));
    results = SearchResults(hits: hits.take(60).toList(), query: query, searched: searched, missing: missing);
    busy = false;
    status = '';
    notifyListeners();
  }
}

class _Offline implements Exception {
  const _Offline();
}

List<Passage> _extract((String, String, String) a) => passagesFromXml(a.$1, a.$2, a.$3);
