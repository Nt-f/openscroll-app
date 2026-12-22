import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoSlidingSegmentedControl;
import '../eink/eink_theme.dart' show einkSnack;
import 'native_chrome.dart';
import '../core/bnh.dart';
import '../state/library.dart';
import '../state/session.dart';
import '../state/sync.dart';
import 'reader/marks.dart';
import 'theme.dart';
import 'widgets/common.dart';
import 'widgets/sync_status.dart';
import '../l10n/strings.dart';
import 'widgets/bookshelf.dart' show displayTitle;

/// Everything kept: bookmarks, notes, highlights and ribbons (this device's
/// and, once linked, the account's), by kind and then by book; and the
/// reading history.
class SavedPage extends StatefulWidget {
  const SavedPage({super.key});

  @override
  State<SavedPage> createState() => _SavedPageState();
}

class _SavedPageState extends State<SavedPage> {
  BnhKind? _kind;
  String? _tag;

  static const _order = [BnhKind.bookmark, BnhKind.note, BnhKind.highlight, BnhKind.ribbon];

  String _kindTitle(S s, BnhKind k) => switch (k) {
        BnhKind.bookmark => s.bookmarks,
        BnhKind.note => s.notes,
        BnhKind.highlight => s.highlights,
        BnhKind.ribbon => s.ribbons,
      };

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryState>();
    final sync = context.watch<SyncStore>();
    final catalog = context.read<Session>().catalog;
    final paper = Paper.of(context);
    final s = context.t;

    final all = sync.visible;
    final usedTags = {for (final r in all) ...r.tagIds};
    final tags = [for (final t in sync.tags) if (t.active && usedTags.contains(t.id)) t];
    if (_tag != null && !usedTags.contains(_tag)) _tag = null;
    // The last of a kind taken away: back to all, as for a tag.
    if (_kind != null && !all.any((r) => r.kind == _kind)) _kind = null;
    final shown = [
      for (final r in all)
        if ((_kind == null || r.kind == _kind) && (_tag == null || r.tagIds.contains(_tag))) r,
    ]..sort((a, b) => b.dateAdded.compareTo(a.dateAdded));

    String bookOf(BnhRecord r) {
      final book = catalog.bookBySku(r.sku);
      if (book != null) return displayTitle(context, book.title);
      final v = r.fields['volume_title']!;
      return v.isNotEmpty ? v : r.sku;
    }

    final slivers = <Widget>[];
    for (final kind in _order) {
      final ofKind = shown.where((r) => r.kind == kind).toList();
      if (ofKind.isEmpty) continue;
      slivers.add(SliverToBoxAdapter(child: SectionHeading(_kindTitle(s, kind), subtitle: s.savedCount(ofKind.length))));
      final byBook = <String, List<BnhRecord>>{};
      for (final r in ofKind) {
        byBook.putIfAbsent(bookOf(r), () => []).add(r);
      }
      for (final MapEntry(key: book, value: records) in byBook.entries) {
        slivers.add(
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 6, left: 4),
              child: Text(book, style: TextStyle(color: paper.muted, fontWeight: FontWeight.w600, fontSize: 13)),
            ),
          ),
        );
        slivers.add(
          SliverList.separated(
            itemCount: records.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, i) => _RecordTile(record: records[i], book: book),
          ),
        );
      }
    }

    return SafeArea(
      bottom: false,
      child: PageBody(
        maxWidth: 820,
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.only(top: MediaQuery.sizeOf(context).width < 600 ? 18 : 28),
              child: Text(s.savedTitle, style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
            ),
          ),
          const SliverToBoxAdapter(child: Padding(padding: EdgeInsets.only(top: 8), child: SyncStatus(dense: true))),
          if (all.isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(top: 12),
                child: NativeChrome.controls(context)
                    // iOS: a segmented control, a symbol for each kind so
                    // every kind fits across a phone.
                    ? CupertinoSlidingSegmentedControl<int>(
                        groupValue: _kind == null ? -1 : _kind!.index,
                        onValueChanged: (i) => setState(() => _kind = i == null || i < 0 ? null : BnhKind.values[i]),
                        children: {
                          -1: Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Text(s.savedAll)),
                          for (final k in _order)
                            if (all.any((r) => r.kind == k)) k.index: Semantics(label: _kindTitle(s, k), child: Icon(recordIcon(k), size: 19)),
                        },
                      )
                    : Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    ChoiceChip(label: Text(s.savedAll), selected: _kind == null, onSelected: (_) => setState(() => _kind = null)),
                    for (final k in _order)
                      if (all.any((r) => r.kind == k))
                        ChoiceChip(
                          avatar: Icon(recordIcon(k), size: 16),
                          label: Text(_kindTitle(s, k)),
                          selected: _kind == k,
                          onSelected: (_) => setState(() => _kind = _kind == k ? null : k),
                        ),
                  ],
                ),
              ),
            ),
          // Tags are the account's, made in the official app; shown to filter
          // by, not edited here.
          if (tags.isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    FilterChip(label: Text(s.savedAllTags), selected: _tag == null, onSelected: (_) => setState(() => _tag = null)),
                    for (final t in tags) FilterChip(label: Text(t.title), selected: _tag == t.id, onSelected: (_) => setState(() => _tag = _tag == t.id ? null : t.id)),
                  ],
                ),
              ),
            ),
          if (all.isEmpty)
            SliverToBoxAdapter(child: EmptyState(icon: Icons.bookmark_border, title: s.noSaved, message: s.noSavedMessage))
          else if (shown.isEmpty)
            SliverToBoxAdapter(child: EmptyState(icon: Icons.filter_alt_off_outlined, title: s.savedNothingMatches, message: ''))
          else
            ...slivers,
          SliverToBoxAdapter(
            child: SectionHeading(
              s.history,
              trailing: library.recents.isEmpty ? null : TextButton(onPressed: library.clearRecents, child: Text(s.clear)),
            ),
          ),
          if (library.recents.isEmpty)
            SliverToBoxAdapter(child: EmptyState(icon: Icons.history, title: s.nothingRead, message: s.nothingReadMessage))
          else
            SliverList.builder(
              itemCount: library.recents.length,
              itemBuilder: (context, i) {
                final r = library.recents[i];
                return ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  leading: Icon(Icons.history, color: paper.muted),
                  title: Text(r.title),
                  subtitle: Text('${displayTitle(context, r.book)} · ${timeAgo(r.at, s)}', style: TextStyle(color: paper.muted)),
                  onTap: () => context.push(r.place.route),
                  trailing: IconButton(icon: const Icon(Icons.close, size: 18), onPressed: () => library.removeRecent(r)),
                );
              },
            ),
        ],
      ),
    );
  }
}

/// One record: what it is on, where, and its note; opens where it was made.
class _RecordTile extends StatelessWidget {
  const _RecordTile({required this.record, required this.book});
  final BnhRecord record;
  final String book;

  /// "19b", "Chapter 28": the page as the contents name it.
  static String _where(BnhRecord r) {
    final name2 = r.fields['toc_name2']!.trim();
    final page = RegExp(r'^pg\s*0*(\d+[ab]?)$', caseSensitive: false).firstMatch(name2);
    if (page != null) return page[1]!;
    return name2.isNotEmpty ? name2 : r.fields['toc_name1']!.trim();
  }

  @override
  Widget build(BuildContext context) {
    final sync = context.read<SyncStore>();
    final catalog = context.read<Session>().catalog;
    final paper = Paper.of(context);
    final s = context.t;
    final r = record;
    // The official app writes a tab between a Vilna note's section and its
    // quoted words; a tab is no use in a list.
    final title = r.title.replaceAll(RegExp(r'\s+'), ' ').trim();
    final added = DateTime.tryParse(r.dateAdded.replaceFirst(' ', 'T'));
    final subtitle = [
      ?(_where(r).isEmpty ? null : _where(r)),
      if (r.kind != BnhKind.note && r.text.isNotEmpty) r.text,
      ?(added == null ? null : timeAgo(added.millisecondsSinceEpoch, s)),
      for (final t in r.tagIds)
        if (sync.tagTitle(t).isNotEmpty) '#${sync.tagTitle(t)}',
    ].join(' · ');
    final color = sync.colorOf(r);
    final place = Place(sku: r.sku, file: r.filename, anchor: r.landingId, cat: catalog.bookBySku(r.sku)?.category ?? '');
    return Dismissible(
      key: ValueKey(r.id),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: AlignmentDirectional.centerEnd,
        padding: const EdgeInsetsDirectional.only(end: 20),
        decoration: BoxDecoration(color: Colors.red.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(16)),
        child: const Icon(Icons.delete_outline, color: Colors.red),
      ),
      // Gone from the list at once; the server hears only once the chance
      // to take it back has passed.
      onDismissed: (_) {
        final driver = context.read<SyncDriver>();
        final messenger = ScaffoldMessenger.maybeOf(context);
        sync.delete(r);
        if (messenger == null) {
          driver.syncSoon();
          return;
        }
        var undone = false;
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(s.savedRemoved),
              duration: const Duration(seconds: 5),
              action: SnackBarAction(
                label: s.undo,
                onPressed: () {
                  undone = true;
                  sync.update(r, {'is_active': '1'});
                  // A sync may already have sent the delete; this puts it back.
                  driver.syncSoon();
                },
              ),
            ),
            snackBarAnimationStyle: einkSnack,
          ).closed.then((_) {
            if (!undone) driver.syncSoon();
          });
      },
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          leading: r.kind == BnhKind.highlight && color != null
              ? Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(color: Color(color), shape: BoxShape.circle, border: Border.all(color: Colors.black26)),
                )
              : Icon(recordIcon(r.kind), color: paper.accent),
          title: r.kind == BnhKind.note && r.text.isNotEmpty
              ? Text(r.text, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600))
              : Text(title.isNotEmpty ? title : book, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(
            [if (r.kind == BnhKind.note && title.isNotEmpty) title, subtitle].where((x) => x.isNotEmpty).join('\n'),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: paper.muted),
          ),
          trailing: IconButton(
            tooltip: r.kind == BnhKind.note ? s.editNote : s.edit,
            icon: Icon(r.kind == BnhKind.highlight ? Icons.palette_outlined : Icons.edit_note),
            onPressed: () async {
              await editRecord(context, sync, r);
              if (context.mounted) context.read<SyncDriver>().syncSoon();
            },
          ),
          onTap: r.filename.isEmpty ? null : () => context.push(place.route),
        ),
      ),
    );
  }
}
