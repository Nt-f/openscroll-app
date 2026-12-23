import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/catalog.dart';
import '../../eink/eink_theme.dart';
import '../../eink/progress.dart';
import '../../l10n/strings.dart';
import '../../state/downloads.dart';

/// "Download all" for a set of books (a shelf, an edition of one, or with
/// [everything] the whole library): asked first, as it may be many volumes;
/// then only what the account can open (see [Downloads.downloadAll]).
class DownloadAllButton extends StatelessWidget {
  const DownloadAllButton({super.key, required this.title, required this.books, this.compact = false, this.probe}) : everything = false;

  /// The whole library: every book of every shelf and edition.
  const DownloadAllButton.everything({super.key, required this.books, this.compact = false, this.probe})
      : everything = true,
        title = '';

  /// What is being downloaded, as the question names it ("Talmud Bavli").
  final String title;
  final List<CatalogBook> books;
  final bool everything;

  /// An icon only, for a shelf's heading; for [everything], a chip.
  final bool compact;

  /// Whether the account can open a volume (see [Downloads.downloadAll]).
  final Future<bool?> Function(String sku)? probe;

  @override
  Widget build(BuildContext context) {
    // Only when its own answer changes: a download tells of itself often,
    // and there is one of these on every shelf.
    final (any, checking) = context.select<Downloads, (bool, bool)>((d) => (books.any((b) => d.missingOf(b).isNotEmpty), d.checking != null));
    if (!any) return const SizedBox.shrink();
    final t = context.t;
    final onPressed = checking ? null : () => _run(context);
    final label = everything ? t.downloadEverything : t.downloadAll;
    if (everything && compact) {
      return ActionChip(avatar: const Icon(Icons.download_outlined, size: 16), label: Text(label), onPressed: onPressed);
    }
    final icon = checking ? const SizedBox.square(dimension: 18, child: Busy(strokeWidth: 2)) : const Icon(Icons.download_outlined);
    if (compact) {
      return IconButton(tooltip: label, onPressed: onPressed, icon: icon, visualDensity: VisualDensity.compact);
    }
    return OutlinedButton.icon(onPressed: onPressed, icon: icon, label: Text(label));
  }

  Future<void> _run(BuildContext context) async {
    final t = context.t;
    final downloads = context.read<Downloads>();
    final messenger = ScaffoldMessenger.maybeOf(context);
    final missing = books.fold<int>(0, (n, b) => n + downloads.missingOf(b).length);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(everything ? t.downloadEverythingTitle : t.downloadAllTitle(title)),
        content: Text(everything ? t.downloadEverythingMessage(missing) : t.downloadAllMessage(missing)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(t.cancel)),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(everything ? t.downloadEverything : t.downloadAll)),
        ],
      ),
      animationStyle: einkNoAnimation,
    );
    if (ok != true) return;
    messenger?.showSnackBar(SnackBar(content: Text(t.downloadAllChecking)), snackBarAnimationStyle: einkSnack);
    final queued = await downloads.downloadAll(everything ? t.downloadEverything : title, books, probe: probe);
    if (queued == null || messenger == null || !messenger.mounted) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(queued == 0 ? t.downloadAllNone : t.downloadAllQueued(queued))), snackBarAnimationStyle: einkSnack);
  }
}
