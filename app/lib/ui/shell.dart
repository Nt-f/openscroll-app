import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../eink/eink.dart';
import '../eink/eink_theme.dart' show einkInk;
import '../state/downloads.dart';
import '../state/session.dart';
import 'native_chrome.dart';
import 'theme.dart';
import 'widgets/common.dart';
import 'widgets/kindle_update_banner.dart';
import 'widgets/subscription_banner.dart';
import '../l10n/strings.dart';

class _Destination {
  const _Destination(this.path, this.label, this.icon, this.selectedIcon, this.symbol, this.selectedSymbol);
  final String path;
  final String label;
  final IconData icon;
  final IconData selectedIcon;

  /// The SF Symbols drawn by the iOS tab bar, as near the Material icons as
  /// the system has: the sun, the open book, the bookmark, the gear.
  final String symbol, selectedSymbol;
}

const _destinations = [
  _Destination('/', 'Today', Icons.wb_sunny_outlined, Icons.wb_sunny, 'sun.max', 'sun.max.fill'),
  _Destination('/library', 'Library', Icons.auto_stories_outlined, Icons.auto_stories, 'book', 'book.fill'),
  _Destination('/saved', 'Saved', Icons.bookmark_border, Icons.bookmark, 'bookmark', 'bookmark.fill'),
  _Destination('/settings', 'Settings', Icons.settings_outlined, Icons.settings, 'gearshape', 'gearshape.fill'),
];

/// The tabs' own pages, which scroll under the floating iOS tab bar. Pages
/// pushed within the shell keep their content above it: their lists set
/// their own padding and would hide their last rows under the glass.
@visibleForTesting
bool scrollsUnderTabBar(String location) => const {'/', '/library', '/saved', '/settings', '/downloads'}.contains(location);

/// Offline lives in the Library ("On this device"), so the bar holds the
/// three places a reader goes and Settings: on a phone Settings is the last
/// tab, beside Saved; on the rail it stands apart, at the foot.
const _library = 1;
const _settings = 3;

String _label(BuildContext context, int i) => switch (i) {
      0 => context.t.navToday,
      1 => context.t.navLibrary,
      2 => context.t.navSaved,
      _ => context.t.settings,
    };

/// Bottom navigation on a phone, a rail on anything wider.
class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.location, required this.child});
  final String location;
  final Widget child;

  /// The tab last shown, kept lit on pages that are not tabs themselves
  /// (On this device).
  static int _lastTab = 0;

  int get _index {
    if (location.startsWith('/downloads')) return _lastTab;
    if (location.startsWith('/schedules')) return _lastTab = 0;
    for (var i = _destinations.length - 1; i > 0; i--) {
      if (location.startsWith(_destinations[i].path)) return _lastTab = i;
    }
    return _lastTab = 0;
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 840;
    final paper = Paper.of(context);
    final downloads = context.watch<Downloads>();
    final active = downloads.jobs.where((j) => j.running).length;

    Widget icon(int i, bool selected) {
      final d = _destinations[i];
      final glyph = Icon(selected ? d.selectedIcon : d.icon);
      if (i == _library && active > 0) return Badge(label: Text('$active'), child: glyph);
      return glyph;
    }

    void go(int i) => context.go(_destinations[i].path);

    final body = Column(
      children: [
        const _ConnectionBanner(),
        const SubscriptionGraceBanner(),
        const KindleUpdateBanner(),
        Expanded(child: child),
      ],
    );

    if (wide) {
      return Scaffold(
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: _index == _settings ? null : _index,
              onDestinationSelected: go,
              labelType: NavigationRailLabelType.all,
              leading: Padding(
                padding: const EdgeInsets.only(top: 12, bottom: 20),
                child: _Logo(color: paper.fg),
              ),
              trailing: Expanded(
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 20),
                    child: _RailFoot(
                      destination: _destinations[_settings],
                      label: _label(context, _settings),
                      selected: _index == _settings,
                      onTap: () => go(_settings),
                    ),
                  ),
                ),
              ),
              destinations: [
                for (var i = 0; i < _settings; i++)
                  NavigationRailDestination(icon: icon(i, false), selectedIcon: icon(i, true), label: Text(_label(context, i))),
              ],
            ),
            VerticalDivider(width: 1, color: paper.border),
            Expanded(child: body),
          ],
        ),
      );
    }
    if (NativeChrome.of(context)) {
      return Scaffold(
        extendBody: scrollsUnderTabBar(location),
        body: body,
        bottomNavigationBar: NativeTabBar(
          index: _index,
          onSelect: go,
          tabs: [
            for (var i = 0; i < _destinations.length; i++)
              NativeTab(
                label: _label(context, i),
                symbol: _destinations[i].symbol,
                selectedSymbol: _destinations[i].selectedSymbol,
                badge: i == _library && active > 0 ? '$active' : null,
              ),
          ],
        ),
      );
    }
    return Scaffold(
      body: body,
      bottomNavigationBar: DecoratedBox(
        // On e-ink, with no shadow or tint to set it apart, a rule divides
        // the menu from the page.
        // In front: the bar's own opaque background would hide it behind.
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(border: Eink.enabled ? const Border(top: BorderSide(color: einkInk, width: 2)) : null),
        child: NavigationBar(
          selectedIndex: _index,
          onDestinationSelected: go,
          height: 64,
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          destinations: [
            for (var i = 0; i < _destinations.length; i++)
              NavigationDestination(icon: icon(i, false), selectedIcon: icon(i, true), label: _label(context, i)),
          ],
        ),
      ),
    );
  }
}

/// Settings at the foot of the rail, drawn as one of the rail's own
/// destinations (indicator, icon, label), apart from the places above it.
class _RailFoot extends StatelessWidget {
  const _RailFoot({required this.destination, required this.label, required this.selected, required this.onTap});
  final _Destination destination;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rail = theme.navigationRailTheme;
    final scheme = theme.colorScheme;
    final iconTheme = (selected ? rail.selectedIconTheme : rail.unselectedIconTheme) ??
        IconThemeData(color: selected ? scheme.onSecondaryContainer : scheme.onSurfaceVariant, size: 24);
    final labelStyle = (selected ? rail.selectedLabelTextStyle : rail.unselectedLabelTextStyle) ??
        theme.textTheme.labelMedium?.copyWith(color: selected ? scheme.onSurface : scheme.onSurfaceVariant);
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        customBorder: const StadiumBorder(),
        child: SizedBox(
          width: 72,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 56,
                height: 32,
                decoration: ShapeDecoration(
                  shape: rail.indicatorShape ?? const StadiumBorder(),
                  color: selected ? (rail.indicatorColor ?? scheme.secondaryContainer) : null,
                ),
                child: IconTheme(data: iconTheme, child: Icon(selected ? destination.selectedIcon : destination.icon)),
              ),
              const SizedBox(height: 4),
              Text(label, style: labelStyle, maxLines: 1, overflow: TextOverflow.ellipsis),
            ],
          ),
        ),
      ),
    );
  }
}

/// The OpenScroll mark: the scroll.
class _Logo extends StatelessWidget {
  const _Logo({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'OpenScroll',
        child: Image.asset(
          // The mark as drawn, or its light variant on the night palette, so
          // it reads on its own without a tile behind it.
          Theme.of(context).brightness == Brightness.dark ? 'assets/brand/logo-light.png' : 'assets/brand/logo.png',
          width: 48,
          height: 48,
          filterQuality: FilterQuality.medium,
        ),
      );
}

/// Says, once, when there is no session — and why reading still works.
class _ConnectionBanner extends StatelessWidget {
  const _ConnectionBanner();

  @override
  Widget build(BuildContext context) {
    final session = context.watch<Session>();
    if (session.state != SessionState.offline && session.state != SessionState.failed) return const SizedBox.shrink();
    final paper = Paper.of(context);
    return Material(
      color: paper.panelStrong,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 8, 8),
          child: Row(
            children: [
              Icon(Icons.cloud_off_outlined, size: 18, color: paper.muted),
              const SizedBox(width: 10),
              Expanded(child: Text(sessionProblem(context, session), style: TextStyle(color: paper.muted, fontSize: 13))),
              TextButton(onPressed: session.connect, child: Text(context.t.retry)),
            ],
          ),
        ),
      ),
    );
  }
}
