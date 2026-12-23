import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/catalog.dart';
import '../core/fuzzy.dart';
import '../core/links.dart';
import '../state/library.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../state/ownership.dart' show OwnershipDriver;
import '../state/sync.dart' show SyncDriver;
import '../eink/eink.dart';
import 'open_link.dart';
import 'theme.dart';
import 'widgets/bookshelf.dart';
import 'widgets/download_all.dart';
import 'widgets/common.dart';
import '../l10n/strings.dart';

class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key, this.query});

  /// What to search for on opening (a link's: core/app_links.dart).
  final String? query;

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  late final _query = TextEditingController(text: widget.query);
  final _focus = FocusNode();

  /// An ArtScroll link found on the clipboard when the search was focused,
  /// offered rather than opened: the reader copied it, but may not mean it.
  String? _clipboardLink;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_offerClipboard);
    WidgetsBinding.instance.addPostFrameCallback((_) => _probeEditions());
  }

  @override
  void didUpdateWidget(LibraryPage old) {
    super.didUpdateWidget(old);
    if (widget.query != old.query && widget.query != null) _query.text = widget.query!;
  }

  /// Learns, quietly, which editions of each shelf this account can open,
  /// by asking for one volume's contents per edition. The shelves then
  /// default to an edition the reader actually has.
  Future<void> _probeEditions() async {
    final session = context.read<Session>();
    final library = context.read<LibraryState>();
    final catalog = session.catalog;
    for (final c in categories) {
      final langs = catalog.languagesIn(c.id);
      if (langs.length < 2) continue;
      for (final l in langs) {
        final book = catalog.inCategory(c.id, l).firstOrNull;
        final sku = book?.volumes.firstOrNull?.sku;
        // A refusal is asked again each time: the edition may have been
        // bought since.
        if (sku == null || library.access[sku] == true) continue;
        try {
          await session.contents(sku);
          library.noteAccess(sku, true);
        } catch (e) {
          if (LibraryState.isRefusal(e)) library.noteAccess(sku, false);
        }
        if (!mounted) return;
      }
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    _query.dispose();
    super.dispose();
  }

  /// Looks on the clipboard for a link as the search takes focus — not on
  /// the web, where reading it asks the browser's permission, nor on iOS,
  /// which announces every read with a banner: there the link is pasted.
  Future<void> _offerClipboard() async {
    if (!_focus.hasFocus || kIsWeb || defaultTargetPlatform == TargetPlatform.iOS) return;
    String? link;
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      link = findArtScrollLink(data?.text ?? '');
    } catch (_) {
      // No clipboard to read is no link to offer.
    }
    if (mounted && link != _clipboardLink) setState(() => _clipboardLink = link);
  }

  /// Opens the copied link, or, with none to read, shows where one goes.
  Future<void> _pasteLink() async {
    String? link;
    try {
      link = findArtScrollLink((await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '');
    } catch (_) {
      // Refused (a browser may ask first): the search still takes a paste.
    }
    if (!mounted) return;
    if (link != null) {
      await _openLink(link);
      return;
    }
    _focus.requestFocus();
    toast(context, context.t.pasteLinkHint);
  }

  Future<void> _openLink(String text) async {
    setState(() {
      _clipboardLink = null;
      _query.clear();
    });
    _focus.unfocus();
    await openArtScrollLink(
      text,
      session: context.read<Session>(),
      settings: context.read<Settings>(),
      library: context.read<LibraryState>(),
      router: GoRouter.of(context),
      messenger: ScaffoldMessenger.maybeOf(context),
      t: context.t,
    );
  }

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<Session>().catalog;
    final settings = context.watch<Settings>();
    final library = context.watch<LibraryState>();
    final paper = Paper.of(context);
    // A link pasted into the search is opened, not searched for.
    final pastedLink = findArtScrollLink(_query.text);
    final q = pastedLink != null ? '' : _query.text.trim().toLowerCase();
    // Forgiving search: every spelling of a title, typos, Hebrew. Results
    // keep the bookshelf look, one shelf per section.
    final scored = <(CatalogBook, double)>[];
    if (q.isNotEmpty) {
      for (final b in catalog.books) {
        final shelf = categoryById(b.category);
        var score = fuzzyScore(_query.text, [b.title, tractateHebrew(b.title)]);
        // Subtitles and the shelf name count only as whole words, and less:
        // matched loosely they turn every query into half the library.
        if (score == 0) {
          final words = '${b.volumes.map((v) => v.subtitle).join(' ')} ${shelf?.title ?? ''}'.toLowerCase();
          if (RegExp('\\b${RegExp.escape(q)}\\b').hasMatch(words)) score = 50;
        }
        final exactSku = b.volumes.any((v) => v.sku.toLowerCase() == q);
        if (score > 0 || exactSku) scored.add((b, exactSku ? 100 : score));
      }
      scored.sort((a, b) => b.$2.compareTo(a.$2));
      // Only what is near the best match: a strong hit hides the weak ones.
      if (scored.isNotEmpty) {
        final floor = scored.first.$2 * 0.75;
        scored.removeWhere((e) => e.$2 < floor);
      }
    }
    final matches = [for (final (b, _) in scored.take(120)) b];
    final width = MediaQuery.sizeOf(context).width;
    final phone = width < 600;
    // The search beside the title needs the title, a 340-wide field, both
    // chips and the account button in one row: below this it goes under.
    final stacked = width < 1240;

    final search = TextField(
      controller: _query,
      focusNode: _focus,
      onChanged: (_) => setState(() {}),
      onSubmitted: (text) {
        if (findArtScrollLink(text) != null) _openLink(text);
      },
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        hintText: context.t.findBookHint,
        prefixIcon: const Icon(Icons.search),
        suffixIcon: _query.text.isEmpty ? null : IconButton(tooltip: context.t.clear, icon: const Icon(Icons.close), onPressed: () => setState(_query.clear)),
        isDense: true,
        filled: true,
        fillColor: paper.panel,
        contentPadding: const EdgeInsets.symmetric(vertical: 12),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide(color: paper.border)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide(color: paper.border)),
      ),
    );
    final linkText = pastedLink ?? (_query.text.isEmpty ? _clipboardLink : null);
    final openLink = linkText == null
        ? null
        : Padding(
            padding: const EdgeInsets.only(top: 10),
            child: ActionChip(
              avatar: Icon(Icons.link, size: 16, color: paper.muted),
              label: Text(pastedLink != null ? context.t.openPastedLink : context.t.openLinkFromClipboard),
              onPressed: () => _openLink(linkText),
            ),
          );
    final everything = DownloadAllButton.everything(books: catalog.licensed, compact: true);
    final onDevice = ActionChip(
      avatar: Icon(Icons.download_done, size: 16, color: paper.muted),
      label: Text(context.t.onThisDevice),
      onPressed: () => context.push('/downloads'),
    );
    // Says a link can be brought here at all, where nothing offers one
    // unasked (the web, iOS) — and pastes it on a tap, the reader's own.
    final pasteLink = ActionChip(
      avatar: Icon(Icons.link, size: 16, color: paper.muted),
      label: Text(context.t.pasteLink),
      onPressed: _pasteLink,
    );

    // Pull down to sync: notes and marks, and what the account owns. Not on
    // the Kindle, whose screen does not scroll that way.
    return SafeArea(
      bottom: false,
      child: RefreshIndicator.adaptive(
        notificationPredicate: (n) => !Eink.enabled && n.depth == 0,
        onRefresh: () async {
          await Future.wait([
            context.read<SyncDriver>().syncNow(),
            if (context.read<OwnershipDriver?>() case final o?) o.checkNow(),
          ]);
        },
        child: PageBody(
        maxWidth: double.infinity,
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.only(top: phone ? 18 : 28, bottom: 14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  // The title gives way (ellipsis) rather than push the row
                  // past the screen's edge.
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            context.t.library,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        if (!context.t.rtl) ...[
                          const SizedBox(width: 12),
                          Flexible(
                            child: Text('ספרייה', maxLines: 1, overflow: TextOverflow.clip, textDirection: TextDirection.rtl, style: TextStyle(fontFamily: hebrewSerif, fontSize: 22, color: paper.muted)),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (!stacked) ...[SizedBox(width: 340, child: search), const SizedBox(width: 10), onDevice, const SizedBox(width: 8), everything, const SizedBox(width: 8), pasteLink],
                ],
              ),
            ),
          ),
          if (stacked)
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  search,
                  ?openLink,
                  const SizedBox(height: 10),
                  Wrap(spacing: 8, runSpacing: 8, children: [onDevice, everything, pasteLink]),
                ],
              ),
            )
          else if (openLink != null)
            SliverToBoxAdapter(child: Align(alignment: AlignmentDirectional.centerEnd, child: openLink)),
          if (q.isNotEmpty) ...[
            SliverToBoxAdapter(child: SectionHeading(context.t.books(matches.length))),
            if (matches.isEmpty)
              SliverToBoxAdapter(child: EmptyState(icon: Icons.search_off, title: context.t.nothingByThatName, message: context.t.tryAnotherSpelling))
            else
              for (final category in [...categories]..sort((a, b) => _rank(matches, a.id).compareTo(_rank(matches, b.id))))
                if (_inShelf(matches, settings, catalog, category.id) case final books when books.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 22),
                      child: ShelfRow(category: category, books: books, total: books.length, spineHeight: phone ? 150 : 168),
                    ),
                  ),
          ] else
            for (final category in categories)
              if (catalog.inCategory(category.id).isNotEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 26),
                    child: ShelfRow(
                      category: category,
                      books: _shelfBooks(catalog, settings, category.id),
                      // The edition shown, as the shelf's own page would.
                      action: DownloadAllButton(title: context.t.shelfTitle(category), books: _shelfBooks(catalog, settings, category.id), compact: true),
                      langs: catalog.languagesIn(category.id),
                      lang: settings.langFor(category.id, catalog.languagesIn(category.id), catalog.ownedLangs(category.id, library.access)),
                      onLang: (l) => settings.update((s) => s.shelfLang[category.id] = l),
                      total: catalog.inCategory(category.id).length,
                      spineHeight: phone ? 150 : 168,
                    ),
                  ),
                ),
        ],
      ),
      ),
    );
  }

  /// Where a shelf's best match falls in the ranked results.
  int _rank(List<CatalogBook> matches, String id) {
    final i = matches.indexWhere((b) => b.category == id);
    return i < 0 ? 1 << 30 : i;
  }

  /// A shelf's search results: in the shelf's chosen edition where that
  /// edition has them, so a tractate is not listed once per translation.
  List<CatalogBook> _inShelf(List<CatalogBook> matches, Settings settings, Catalog catalog, String id) {
    final here = matches.where((b) => b.category == id).toList();
    final lang = settings.langFor(id, catalog.languagesIn(id), catalog.ownedLangs(id, context.read<LibraryState>().access));
    final inLang = here.where((b) => b.lang == lang).toList();
    final seen = {for (final b in inLang) b.title.toLowerCase()};
    return [...inLang, ...here.where((b) => b.lang != lang && seen.add(b.title.toLowerCase()))];
  }

  /// The books a shelf shows on the library page: one language only, so a
  /// tractate stands once rather than once per translation.
  List<CatalogBook> _shelfBooks(Catalog catalog, Settings settings, String id) {
    final langs = catalog.languagesIn(id);
    if (langs.length <= 1) return catalog.inCategory(id);
    return catalog.inCategory(id, settings.langFor(id, langs, catalog.ownedLangs(id, context.read<LibraryState>().access)));
  }
}

/// A book in a list: its title, how many volumes, and how much is offline.
class BookTile extends StatelessWidget {
  const BookTile({super.key, required this.book, this.showShelf = false});
  final CatalogBook book;
  final bool showShelf;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final store = context.read<Session>().store;
    final offline = book.volumes.where((v) => store.isMarkedDownloaded(v.sku)).length;
    final shelf = categoryById(book.category);
    final subtitle = [
      if (showShelf && shelf != null) context.t.shelfTitle(shelf),
      context.t.volumes(book.volumes.length),
      if (book.lang.isNotEmpty) context.t.language(book.lang),
    ].join(' · ');
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        leading: Icon(categoryIcon(book.category), color: paper.accent),
        title: Text(displayTitle(context, book.title), style: const TextStyle(fontFamily: serif, fontFamilyFallback: serifFallback, fontWeight: FontWeight.w600)),
        subtitle: Text(subtitle, style: TextStyle(color: paper.muted, fontSize: 12.5)),
        trailing: offline == 0
            ? const Icon(Icons.chevron_right)
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.offline_pin, size: 18, color: paper.accent),
                  if (book.volumes.length > 1) Text(' $offline/${book.volumes.length}', style: TextStyle(color: paper.muted, fontSize: 12)),
                  const SizedBox(width: 4),
                  const Icon(Icons.chevron_right),
                ],
              ),
        onTap: () => context.push(book.path),
      ),
    );
  }
}
