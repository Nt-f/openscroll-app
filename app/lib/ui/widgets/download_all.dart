import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/catalog.dart';
import '../../eink/eink_theme.dart';
import '../../eink/progress.dart';
import '../../l10n/strings.dart';
import '../../state/downloads.dart';
import '../../state/library.dart';
import '../../state/session.dart';

/// "Download all" for a set of books (a shelf, an edition of one): asked
/// first, as it may be many volumes; then only what the account can open.
///
/// Every volume not on the device is asked about first, by its contents (one
/// small call each), and one job is queued per book for what the account can
/// open now: queued blind, every volume not owned would come back as a failed
/// download. Asked every time, never taken from what was learned before
/// (LibraryState.access, which only the background downloads go by): a
/// book bought since a refusal must download when asked.
class DownloadAllButton extends StatefulWidget {
  const DownloadAllButton({super.key, required this.title, required this.books, this.compact = false, this.probe});

  /// What is being downloaded, as the question names it ("Talmud Bavli").
  final String title;
  final List<CatalogBook> books;

  /// An icon only, for a shelf's heading.
  final bool compact;

  /// Whether the account can open a volume: true, false, or null when it
  /// could not be told (offline). By default, by asking for its contents.
  final Future<bool?> Function(String sku)? probe;

  @override
  State<DownloadAllButton> createState() => _DownloadAllButtonState();
}

class _DownloadAllButtonState extends State<DownloadAllButton> {
  bool _checking = false;

  @override
  Widget build(BuildContext context) {
    final downloads = context.watch<Downloads>();
    final missing = missingVolumes(widget.books, downloads);
    if (missing.isEmpty) return const SizedBox.shrink();
    final busy = _checking;
    final onPressed = busy ? null : () => _run(context);
    final icon = busy ? const SizedBox.square(dimension: 18, child: Busy(strokeWidth: 2)) : const Icon(Icons.download_outlined);
    if (widget.compact) {
      return IconButton(tooltip: context.t.downloadAll, onPressed: onPressed, icon: icon, visualDensity: VisualDensity.compact);
    }
    return OutlinedButton.icon(onPressed: onPressed, icon: icon, label: Text(context.t.downloadAll));
  }

  Future<void> _run(BuildContext context) async {
    final t = context.t;
    final downloads = context.read<Downloads>();
    final library = context.read<LibraryState>();
    final session = context.read<Session>();
    final messenger = ScaffoldMessenger.maybeOf(context);
    final missing = missingVolumes(widget.books, downloads);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(t.downloadAllTitle(widget.title)),
        content: Text(t.downloadAllMessage(missing.length)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(t.cancel)),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(t.downloadAll)),
        ],
      ),
      animationStyle: einkNoAnimation,
    );
    if (ok != true || !mounted) return;
    setState(() => _checking = true);
    final asking = [for (final (_, sku) in missing) sku];
    // This run's own answers; what they teach is also kept for the
    // background downloads.
    final opens = <String>{};
    if (asking.isNotEmpty) messenger?.showSnackBar(SnackBar(content: Text(t.downloadAllChecking)), snackBarAnimationStyle: einkSnack);
    // A few at a time: each is a small signed call, and the reader may be
    // reading meanwhile.
    var next = 0;
    Future<void> lane() async {
      while (next < asking.length && mounted) {
        final sku = asking[next++];
        bool? owned;
        if (widget.probe case final probe?) {
          owned = await probe(sku);
        } else {
          try {
            await session.contents(sku);
            owned = true;
          } catch (e) {
            owned = LibraryState.isRefusal(e) ? false : null;
          }
        }
        if (owned == true) opens.add(sku);
        if (owned != null) library.noteAccess(sku, owned);
      }
    }

    await Future.wait([for (var i = 0; i < 3; i++) lane()]);
    if (!mounted) return;
    setState(() => _checking = false);
    final byBook = <CatalogBook, List<String>>{};
    for (final (book, sku) in missing) {
      if (opens.contains(sku)) (byBook[book] ??= []).add(sku);
    }
    for (final MapEntry(key: book, value: skus) in byBook.entries) {
      downloads.enqueue(book.title, skus);
    }
    final queued = byBook.values.fold<int>(0, (n, s) => n + s.length);
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(queued == 0 ? t.downloadAllNone : t.downloadAllQueued(queued))), snackBarAnimationStyle: einkSnack);
  }
}

/// The volumes of [books] not on the device and not on their way, whatever
/// was learned before of whether the account has them.
List<(CatalogBook, String)> missingVolumes(List<CatalogBook> books, Downloads downloads) => [
      for (final b in books)
        for (final v in b.volumes)
          if (!downloads.isDownloaded(v.sku) && downloads.jobFor(v.sku) == null) (b, v.sku),
    ];
