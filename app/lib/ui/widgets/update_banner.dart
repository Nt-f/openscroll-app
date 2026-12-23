import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../eink/kindle_update.dart';
import '../../l10n/strings.dart';
import '../../state/app_update.dart';
import '../theme.dart';

/// "A new version is ready · Later · Restart": an update to the app itself,
/// offered as the web build offers its own, never applied under the reader.
/// The Kindle's (eink/kindle_update.dart) or the desktop's and Android's
/// (state/app_update.dart), whichever this copy has; a store's copy has none.
class UpdateBanner extends StatelessWidget {
  const UpdateBanner({super.key, this.safeTop = true});

  /// Whether it is the first thing on the screen (and so clear of a notch).
  final bool safeTop;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final kindle = context.watch<KindleUpdate?>();
    if (kindle != null && kindle.showBanner) return _bar(context, t.updateReady, t.updateRestart, kindle.restart, kindle.later);
    final app = context.watch<AppUpdate?>();
    if (app == null || !app.showBanner) return const SizedBox.shrink();
    // On Android the app asks to be installed over itself, and is reopened.
    final ready = app.state == AppUpdateState.ready && app.automatic;
    return _bar(context, ready ? t.updateReady : t.updateAvailable(app.availableVersion), ready ? t.updateRestart : t.updateInstall, app.install, app.later);
  }

  Widget _bar(BuildContext context, String text, String action, VoidCallback act, VoidCallback later) {
    final paper = Paper.of(context);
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
              Expanded(child: Text(text, style: TextStyle(color: paper.fg, fontSize: 14, fontWeight: FontWeight.w500))),
              TextButton(onPressed: later, child: Text(context.t.updateLater)),
              const SizedBox(width: 4),
              FilledButton(onPressed: act, child: Text(action)),
            ],
          ),
        ),
      ),
    );
  }
}
