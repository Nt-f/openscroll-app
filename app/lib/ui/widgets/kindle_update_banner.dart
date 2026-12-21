import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../eink/kindle_update.dart';
import '../../l10n/strings.dart';
import '../theme.dart';

/// "A new version is ready · Later · Restart": the Kindle build's update
/// offered as the web build offers its own, never applied under the reader.
/// Restart hands over to the launcher, which installs it and starts again.
class KindleUpdateBanner extends StatelessWidget {
  const KindleUpdateBanner({super.key, this.safeTop = true});

  /// Whether it is the first thing on the screen (and so clear of a notch).
  final bool safeTop;

  @override
  Widget build(BuildContext context) {
    final update = context.watch<KindleUpdate?>();
    if (update == null || !update.showBanner) return const SizedBox.shrink();
    final paper = Paper.of(context);
    final t = context.t;
    return Material(
      color: paper.panelStrong,
      child: SafeArea(
        top: safeTop,
        bottom: false,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 6, 8, 6),
          child: Row(
            children: [
              Icon(Icons.system_update_alt, size: 18, color: paper.accent),
              const SizedBox(width: 10),
              Expanded(child: Text(t.updateReady, style: TextStyle(color: paper.fg, fontSize: 14, fontWeight: FontWeight.w500))),
              TextButton(onPressed: update.later, child: Text(t.updateLater)),
              const SizedBox(width: 4),
              FilledButton(onPressed: update.restart, child: Text(t.updateRestart)),
            ],
          ),
        ),
      ),
    );
  }
}
