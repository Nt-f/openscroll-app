import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../l10n/strings.dart';
import '../../state/ownership.dart';
import '../theme.dart';

/// While a subscription's renewal cannot be confirmed (offline since its
/// period ended): its books still read, for [Ownership.grace], and this says
/// until when. Dismissed, it stays away for the rest of that period.
class SubscriptionGraceBanner extends StatelessWidget {
  const SubscriptionGraceBanner({super.key, this.safeTop = true});

  /// Whether it is the first thing on the screen (and so clear of a notch).
  final bool safeTop;

  @override
  Widget build(BuildContext context) {
    final ownership = context.watch<Ownership?>();
    final end = ownership?.periodEnd;
    if (ownership == null || end == null || !ownership.showGraceBanner) return const SizedBox.shrink();
    final paper = Paper.of(context);
    final t = context.t;
    return Material(
      color: paper.panelStrong,
      child: SafeArea(
        top: safeTop,
        bottom: false,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 4, 8),
          child: Row(
            children: [
              Icon(Icons.schedule, size: 18, color: paper.accent),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  t.subscriptionGraceBanner(t.longDate(end), t.longDate(end.add(Ownership.grace))),
                  style: TextStyle(color: paper.fg, fontSize: 13),
                ),
              ),
              IconButton(tooltip: t.dismiss, icon: const Icon(Icons.close, size: 18), onPressed: ownership.dismissGraceBanner),
            ],
          ),
        ),
      ),
    );
  }
}
