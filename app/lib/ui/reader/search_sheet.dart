import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../eink/progress.dart';
import '../../core/search_engine.dart' show SearchMode, SnippetPart, snippet;
import '../../core/server_search.dart';
import '../../state/library.dart';
import '../../state/reader.dart';
import '../../state/search.dart';
import '../../state/session.dart';
import '../theme.dart';
import '../widgets/popover.dart';
import '../../l10n/strings.dart';

/// Search: the downloaded text (this volume, this book, everything
/// downloaded), read offline from a local index; or the entire ArtScroll
/// library, asked of the publisher's server.
class SearchSheet extends StatefulWidget {
  const SearchSheet({super.key, required this.onOpen});
  final void Function(String sku, String file, String anchor) onOpen;

  @override
  State<SearchSheet> createState() => _SearchSheetState();
}

class _SearchSheetState extends State<SearchSheet> {
  final _query = TextEditingController();
  SearchScope _scope = SearchScope.volume;
  SearchMode _mode = SearchMode.all;

  /// For the server only: the Hebrew/Aramaic text rather than the
  /// translation. The local index holds both sides and searches both.
  bool _original = false;
  Timer? _debounce;

  bool get _online => _scope == SearchScope.library;

  List<String> _skus(ReaderController reader, Session session) => switch (_scope) {
    SearchScope.volume => [reader.currentSku],
    SearchScope.book => reader.book?.volumes.map((v) => v.sku).toList() ?? [reader.sku],
    SearchScope.everything || SearchScope.library => session.store.downloadedSkus.isEmpty ? [reader.sku] : session.store.downloadedSkus,
  };

  void _run() {
    _debounce?.cancel();
    final search = context.read<SearchState>();
    if (_online) {
      search.searchServer(ServerQuery(_query.text, mode: _mode, original: _original));
      return;
    }
    final reader = context.read<ReaderController>();
    final session = context.read<Session>();
    search.search(_query.text, _skus(reader, session), session.catalog, mode: _mode);
  }

  /// Typing searches once it pauses: the server is asked once per pause, not
  /// per letter, and an answer to an older query is dropped (see ServerPager).
  void _typed(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), _run);
  }

  void _rerun() {
    if (_query.text.trim().isNotEmpty) _run();
  }

  bool _onScroll(ScrollNotification n) {
    if (_online && n.metrics.extentAfter < 400) context.read<SearchState>().server.more();
    return false;
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final search = context.watch<SearchState>();
    final t = context.t;
    Widget chip<T>(T value, T group, String label, void Function(T) pick) => ChoiceChip(
          label: Text(label),
          selected: value == group,
          showCheckmark: false,
          visualDensity: VisualDensity.compact,
          onSelected: (_) {
            setState(() => pick(value));
            _rerun();
          },
        );

    return PopoverScroll(
      builder: (context, controller) => NotificationListener<ScrollNotification>(
        onNotification: _onScroll,
        child: ListView(
          controller: controller,
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
          children: [
            TextField(
              controller: _query,
              autofocus: true,
              textInputAction: TextInputAction.search,
              onChanged: _typed,
              onSubmitted: (_) => _run(),
              decoration: InputDecoration(
                hintText: _online ? t.searchLibraryHint : t.searchHint,
                prefixIcon: Icon(_online ? Icons.travel_explore : Icons.search),
                suffixIcon: IconButton(icon: const Icon(Icons.arrow_forward), onPressed: _run),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
              ),
            ),
            const SizedBox(height: 10),
            // Chips rather than a segmented bar: four scopes in Hebrew or
            // Yiddish do not fit across a phone, and chips wrap.
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final (scope, label) in [
                  (SearchScope.volume, t.thisVolume),
                  (SearchScope.book, t.thisBook),
                  (SearchScope.everything, t.everything),
                  (SearchScope.library, t.entireLibrary),
                ])
                  chip(scope, _scope, label, (v) => _scope = v),
              ],
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final (mode, label) in [
                  (SearchMode.all, t.allTheseWords),
                  (SearchMode.exact, t.exactPhrase),
                  (SearchMode.any, t.anyOfTheseWords),
                ])
                  chip(mode, _mode, label, (v) => _mode = v),
                if (_online) ...[
                  const SizedBox(width: 6),
                  chip(false, _original, t.searchTranslation, (v) => _original = v),
                  chip(true, _original, t.searchOriginal, (v) => _original = v),
                ],
              ],
            ),
            const SizedBox(height: 12),
            if (_online) ..._serverResults(context, search.server) else ..._localResults(context, search),
          ],
        ),
      ),
    );
  }

  List<Widget> _localResults(BuildContext context, SearchState search) {
    final paper = Paper.of(context);
    final results = search.results;
    return [
      if (search.busy) ...[
        const BusyBar(),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(search.status.isEmpty ? '' : context.t.indexing(search.status), style: TextStyle(color: paper.muted, fontSize: 12)),
        ),
      ],
      if (results != null && !search.busy) ...[
        Text(
          [
            context.t.passagesIn(results.hits.length, results.searched),
            if (results.missing > 0) context.t.notDownloaded(results.missing),
          ].join(' · '),
          style: TextStyle(color: paper.muted, fontSize: 12.5),
        ),
        if (results.searched == 0)
          Padding(
            padding: const EdgeInsets.only(top: 24),
            child: Text(context.t.searchOffline, style: TextStyle(color: paper.muted)),
          ),
        const SizedBox(height: 8),
        for (final hit in results.hits)
          _ResultCard(
            heading: [hit.book, hit.passage.section, hit.passage.heading].where((s) => s.isNotEmpty).toSet().join(' · '),
            parts: snippet(
              hit.passage.en.isNotEmpty ? hit.passage.en : hit.passage.he,
              results.terms,
              phrase: results.query.phrase,
            ),
            onTap: () => widget.onOpen(hit.sku, hit.passage.file, hit.passage.anchor),
          ),
      ],
    ];
  }

  /// Opens a hit, first settling whether its volume opens at all: going to
  /// a refusal would replace the page being read. Asked every time, not
  /// taken from what was learned before: the book may have been bought since.
  Future<void> _openServerHit(ServerHit hit) async {
    final library = context.read<LibraryState>();
    if (!context.read<Session>().store.downloadedSkus.contains(hit.sku)) {
      await context.read<SearchState>().settleAccess([hit.sku], library.noteAccess, fresh: true);
      if (!mounted || library.access[hit.sku] == false) return;
    }
    widget.onOpen(hit.sku, hit.filename, hit.phraseId);
  }

  List<Widget> _serverResults(BuildContext context, ServerPager server) {
    final paper = Paper.of(context);
    final t = context.t;
    final session = context.watch<Session>();
    final library = context.watch<LibraryState>();
    final downloaded = session.store.downloadedSkus.toSet();

    // What this account can open is learned from the store's answers (see
    // LibraryState.access). A sku not yet asked about is asked now, in the
    // background; until it answers the hit is shown as openable, and a tap
    // waits for the answer. A known refusal is marked.
    bool owned(String sku) => downloaded.contains(sku) || library.access[sku] != false;
    final unknown = {
      for (final h in server.hits)
        if (!downloaded.contains(h.sku) && library.access[h.sku] == null) h.sku,
    };
    if (unknown.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) context.read<SearchState>().settleAccess(unknown, library.noteAccess);
      });
    }

    if (server.failure == ServerFailure.offline || (server.query == null && session.state == SessionState.offline)) {
      return [
        _Notice(
          icon: Icons.cloud_off,
          text: t.searchLibraryOffline,
          onRetry: server.query == null ? null : server.retry,
        ),
      ];
    }
    if (server.query == null) return const [];
    return [
      if (server.hits.isEmpty && server.loading) const BusyBar(),
      if (server.hits.isNotEmpty || !server.loading)
        Text(t.searchLibraryCount(server.total), style: TextStyle(color: paper.muted, fontSize: 12.5)),
      const SizedBox(height: 8),
      for (final hit in server.hits)
        _ResultCard(
          heading: hit.location(book: session.catalog.bookBySku(hit.sku)?.title ?? '').join(' · '),
          parts: hit.highlighted,
          locked: !owned(hit.sku),
          onTap: owned(hit.sku) ? () => _openServerHit(hit) : null,
        ),
      if (server.failure == ServerFailure.refused)
        _Notice(icon: Icons.error_outline, text: t.searchLibraryFailed(server.message), onRetry: server.retry)
      else if (server.loading && server.hits.isNotEmpty)
        const Padding(
          padding: EdgeInsets.all(12),
          child: Center(child: SizedBox.square(dimension: 22, child: Busy(strokeWidth: 2.5))),
        )
      // A list too short to scroll never reaches the end by scrolling.
      else if (!server.done && server.hits.isNotEmpty)
        Center(child: TextButton(onPressed: server.more, child: Text(t.loadMoreResults))),
    ];
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.icon, required this.text, this.onRetry});
  final IconData icon;
  final String text;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Column(
        children: [
          Icon(icon, color: paper.muted),
          const SizedBox(height: 8),
          Text(text, textAlign: TextAlign.center, style: TextStyle(color: paper.muted)),
          if (onRetry != null) TextButton(onPressed: onRetry, child: Text(context.t.retry)),
        ],
      ),
    );
  }
}

class _ResultCard extends StatelessWidget {
  const _ResultCard({required this.heading, required this.parts, required this.onTap, this.locked = false});
  final String heading;
  final List<SnippetPart> parts;
  final VoidCallback? onTap;

  /// A volume this account does not own: shown, so the reader knows where
  /// the words are, but it does not open.
  final bool locked;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final card = Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      heading,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: locked ? paper.muted : paper.accent, fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (locked) ...[
                    const SizedBox(width: 8),
                    Icon(Icons.lock_outline, size: 14, color: paper.muted),
                    const SizedBox(width: 4),
                    Text(context.t.notInYourLibrary, style: TextStyle(color: paper.muted, fontSize: 11.5)),
                  ],
                ],
              ),
              const SizedBox(height: 4),
              _SnippetText(parts: parts),
            ],
          ),
        ),
      ),
    );
    return locked ? Opacity(opacity: 0.6, child: card) : card;
  }
}

class _SnippetText extends StatelessWidget {
  const _SnippetText({required this.parts});
  final List<SnippetPart> parts;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final text = parts.map((p) => p.text).join();
    // Hebrew from its first letters; a translation quoting Hebrew stays LTR.
    final rtl = RegExp('[֐-׿]').hasMatch(text.substring(0, text.length.clamp(0, 20)));
    return Text.rich(
      TextSpan(
        children: [
          for (final p in parts)
            TextSpan(
              text: p.text,
              style: p.hit
                  ? TextStyle(
                      color: paper.accent,
                      fontWeight: FontWeight.w700,
                      decoration: TextDecoration.underline,
                      decorationColor: paper.accent.withValues(alpha: 0.4),
                    )
                  : null,
            ),
        ],
      ),
      textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
      style: TextStyle(fontFamily: rtl ? hebrewSerif : serif, fontFamilyFallback: serifFallback, fontSize: 14.5, height: 1.5),
    );
  }
}
