import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../eink/progress.dart';
import '../../l10n/strings.dart';
import '../../state/session.dart';
import '../../state/sync.dart';
import '../theme.dart';
import 'common.dart';

/// Where the bookmarks, notes and highlights stand: kept on the device, or
/// synced with the account (when, what is waiting, why it stopped), with a
/// way to sync now.
class SyncStatus extends StatelessWidget {
  const SyncStatus({super.key, this.dense = false});

  /// One line, for the top of the Saved page.
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final sync = context.watch<SyncStore>();
    final session = context.watch<Session>();
    final paper = Paper.of(context);
    final s = context.t;
    final linked = session.linked;
    final String line;
    if (!linked) {
      line = s.syncLocalOnly;
    } else if (sync.syncing) {
      line = s.syncing;
    } else if (sync.offline) {
      line = s.syncOffline;
    } else if (sync.lastError.isNotEmpty) {
      line = s.syncFailed(sync.lastError);
    } else if (sync.pending > 0) {
      line = s.syncPending(sync.pending);
    } else if (sync.lastSyncedAt > 0) {
      line = s.syncedAt(timeAgo(sync.lastSyncedAt, s));
    } else {
      line = s.syncNever;
    }
    final canSync = linked && session.state == SessionState.ready && !sync.syncing;
    final button = linked
        ? TextButton.icon(
            onPressed: canSync ? () => context.read<SyncDriver>().syncNow(full: true) : null,
            icon: sync.syncing
                ? const SizedBox(width: 16, height: 16, child: Busy(strokeWidth: 2))
                : const Icon(Icons.sync, size: 18),
            label: Text(s.syncNow),
          )
        : null;
    if (dense) {
      return Row(
        children: [
          Icon(linked ? Icons.cloud_done_outlined : Icons.phone_android, size: 16, color: paper.muted),
          const SizedBox(width: 8),
          Expanded(child: Text(line, style: TextStyle(color: paper.muted, fontSize: 13))),
          ?button,
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(s.syncTitle, style: const TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        Text(linked ? s.syncExplain : s.syncLocalOnly, style: TextStyle(color: paper.muted)),
        if (linked) ...[
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(child: Text(line, style: TextStyle(color: paper.muted, fontSize: 13))),
              ?button,
            ],
          ),
        ],
      ],
    );
  }
}
