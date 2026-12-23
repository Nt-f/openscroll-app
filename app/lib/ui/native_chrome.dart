// The iOS app's chrome, drawn by iOS itself.
//
// On the native iOS build (not the iOS home-screen web app, which stays
// Material), the tab bar, back buttons and the reader's bar glass are real
// UIKit views with iOS 26 Liquid Glass, hosted as platform views by
// cupertino_native_better (pinned in pubspec.yaml). Every other platform,
// iOS before 26 and the Settings switch off keep the Material chrome.
//
// Why that package: it hosts the real controls (UITabBar, UIButton with
// UIGlassEffect, a UIGlassEffect view) rather than imitating glass in
// Flutter; it is the most actively kept of the candidates; it builds with
// Swift Package Manager (this project has no Podfile) and compiles with
// Xcode 26 (its iOS 27 calls sit behind SDK checks); MIT. Considered:
// native_liquid_glass (has a UINavigationBar, but slower releases and a
// Material theme lookup this app's material_ui theme does not answer),
// native_glass_navbar (tab bar only, needs Xcode 27), adaptive_platform_ui
// (wants its own AdaptiveApp/AdaptiveScaffold around everything),
// real_liquid_glass and native_liquid_glass_flutter (glass panels only, or
// young and little used).
//
// The package is imported here only, so one file knows its names and its
// theme bridge (see [NativeTheme]).
import 'package:cupertino_native_better/cupertino_native_better.dart'
    show CNButton, CNPopupMenuButton, CNPopupMenuDivider, CNPopupMenuEntry, CNPopupMenuItem, CNSymbol, CNTabBar, CNTabBarItem, CNTabBarRouteObserver, CNGlassEffectShape, LiquidGlassConfig, LiquidGlassContainer, PlatformVersion;
// The package reads brightness and tint from the framework's own Cupertino
// theme, which this app (on material_ui/cupertino_ui) does not provide; see
// [NativeTheme].
// ignore: deprecated_member_use
import 'package:flutter/cupertino.dart' as legacy show CupertinoLocalizations, CupertinoTheme, CupertinoThemeData, DefaultCupertinoLocalizations;
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoSwitch;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../state/settings.dart';
import 'theme.dart';
import 'widgets/menus.dart' show MenuAction;
import 'widgets/popover.dart' show rectOf;

/// Whether this build and device get the native chrome.
abstract final class NativeChrome {
  /// `--dart-define=OPENSCROLL_MATERIAL_IOS=true` builds an iOS app with the
  /// Material chrome throughout, without the Settings switch.
  static const forceMaterial = bool.fromEnvironment('OPENSCROLL_MATERIAL_IOS');

  /// Stands in for the device check in tests: the package reads the iOS
  /// version from dart:io, which a test host never is.
  @visibleForTesting
  static bool? debugLiquidGlass;

  /// The native iOS app, as built: never the web, whatever its browser.
  static bool get platform => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS && !forceMaterial;

  /// iOS 26 or later, where the controls are Liquid Glass. Before it the
  /// package draws Cupertino imitations, so the Material chrome stays.
  static bool get liquidGlass => platform && (debugLiquidGlass ?? PlatformVersion.shouldUseNativeGlass);

  /// The native chrome, unless the reader has turned it off.
  static bool of(BuildContext context) => liquidGlass && (context.select<Settings?, bool>((s) => s?.nativeChrome ?? true));

  /// iOS's own switches and the like, drawn by Flutter: on any iOS version
  /// of the app, as they cost no platform view.
  static bool controls(BuildContext context) => platform && (context.select<Settings?, bool>((s) => s?.nativeChrome ?? true));

  /// A tap on iOS chrome answers with the system's selection tick.
  static void tick() {
    if (platform) HapticFeedback.selectionClick();
  }

  /// Keeps native glass out from over sheets, dialogs and pages pushed over
  /// it. One per navigator: the package counts modals in shared state, so
  /// the root's and the shell's observers agree.
  static NavigatorObserver observer() => CNTabBarRouteObserver();
}

/// Hands the app's brightness and accent to the native views.
///
/// The package asks the framework's CupertinoTheme, which this app does not
/// build (its theme is material_ui's), and would otherwise fall back to the
/// device's appearance: a dark bar on a light page when the app's theme is
/// set apart from the system's.
class NativeTheme extends StatelessWidget {
  const NativeTheme({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return legacy.CupertinoTheme(
      data: legacy.CupertinoThemeData(brightness: theme.brightness, primaryColor: Paper.of(context).accent),
      // Should a native view fail to start, the package falls back to the
      // framework's Cupertino widgets, which need its localizations (this
      // app's are cupertino_ui's, another type). They hold only accessibility
      // phrases; the labels shown are ours.
      child: Localizations.override(context: context, delegates: const [_FallbackCupertinoLocalizations()], child: child),
    );
  }
}

/// The framework's English Cupertino phrases, whatever the locale: the
/// framework's own delegate declines Hebrew and Yiddish, and would leave the
/// fallback without any.
class _FallbackCupertinoLocalizations extends LocalizationsDelegate<legacy.CupertinoLocalizations> {
  const _FallbackCupertinoLocalizations();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<legacy.CupertinoLocalizations> load(Locale locale) => legacy.DefaultCupertinoLocalizations.load(locale);

  @override
  bool shouldReload(_FallbackCupertinoLocalizations old) => false;
}

/// A tab of the app shell's bar, for [NativeTabBar].
class NativeTab {
  const NativeTab({required this.label, required this.symbol, this.badge});
  final String label;

  /// The SF Symbol's name, in its filled form: iOS fills every tab's symbol,
  /// lit or not, and tells the lit one by its ink and the glass over it. An
  /// outline that fills as the glass slides across shows both at once.
  final String symbol;
  final String? badge;
}

/// A tab's symbol at the size and weight UITabBar itself gives one.
///
/// Zero is how the package is told to leave that to iOS. Its default is a
/// fixed 24 points, which a symbol is not drawn at in a tab bar: the book came
/// out some 34 points wide, thin, and down on its label.
CNSymbol _tabSymbol(String name) => CNSymbol(name, size: 0);

/// The Liquid Glass tab bar: a UITabBar floating over the page.
class NativeTabBar extends StatelessWidget {
  const NativeTabBar({super.key, required this.tabs, required this.index, required this.onSelect});
  final List<NativeTab> tabs;
  final int index;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    return NativeTheme(
      child: CNTabBar(
        items: [for (final t in tabs) CNTabBarItem(label: t.label, icon: _tabSymbol(t.symbol), badge: t.badge)],
        currentIndex: index,
        // Ink, not the accent: over colourful content a tab bar stays
        // monochrome (HIG, Tab bars), and the shelves are all cloth.
        tint: Paper.of(context).fg,
        // Hebrew and Yiddish lay the tabs out from the right, as the
        // Material bar does.
        textDirection: Directionality.of(context),
        onTap: (i) {
          // UIKit reports taps only, never the selection Flutter sets, so
          // every call is the reader's. The lit tab is passed on too: from a
          // page pushed within it, it goes back to the tab's root, as the
          // Material bar does.
          if (i != index) NativeChrome.tick();
          onSelect(i);
        },
      ),
    );
  }
}

/// Back, as a pushed page's app bar shows it: a Liquid Glass circle on iOS,
/// Material's arrow elsewhere.
class ChromeBackButton extends StatelessWidget {
  const ChromeBackButton({super.key, required this.onPressed});
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    if (!NativeChrome.of(context)) return BackButton(onPressed: onPressed);
    return Center(
      child: NativeTheme(
        child: CNButton.icon(
          // "backward" points the way back in either direction: right in
          // Hebrew and Yiddish, as the system mirrors it.
          icon: const CNSymbol('chevron.backward', size: 18),
          semanticLabel: MaterialLocalizations.of(context).backButtonTooltip,
          onPressed: onPressed,
        ),
      ),
    );
  }
}

/// A Liquid Glass ⋯ button that opens iOS's own pull-down menu (a UIMenu)
/// of [groups], set apart by dividers. Only where the bar it stands in is on
/// native glass ([GlassBar.on]): one platform view, in a bar that does not
/// scroll. [onSelected] gets the action and the button's place, for a
/// popover the action opens.
class NativeMenuButton<T> extends StatelessWidget {
  const NativeMenuButton({super.key, required this.groups, required this.onSelected, required this.semanticLabel});
  final List<List<MenuAction<T>>> groups;
  final void Function(T value, Rect? anchor) onSelected;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    final entries = <CNPopupMenuEntry>[];
    final values = <T?>[];
    for (final (i, g) in [for (final g in groups) if (g.isNotEmpty) g].indexed) {
      if (i > 0) {
        entries.add(const CNPopupMenuDivider());
        values.add(null);
      }
      for (final a in g) {
        entries.add(CNPopupMenuItem(label: a.label, subtitle: a.badge ?? a.subtitle, customIcon: a.icon, checked: a.checked, isDestructive: a.destructive));
        values.add(a.value);
      }
    }
    return Builder(
      builder: (b) => Center(
        child: NativeTheme(
          child: CNPopupMenuButton.icon(
            buttonIcon: const CNSymbol('ellipsis', size: 18),
            semanticLabel: semanticLabel,
            items: entries,
            onSelected: (i) {
              final v = i >= 0 && i < values.length ? values[i] : null;
              if (v != null) onSelected(v, rectOf(b));
            },
          ),
        ),
      ),
    );
  }
}

/// Whether the reader's top bar sits on native glass: only while it shows,
/// and never over the traditional (Tzuras HaDaf) page, whose pinch, pan and
/// tap gestures stay with Flutter alone.
bool readerBarGlass({required bool native, required bool chromeVisible, required bool onDafPage}) => native && chromeVisible && !onDafPage;

/// The reader's own bar (its title, chips and buttons stay Flutter) on a
/// native Liquid Glass background when [glass]; [child] unchanged otherwise.
///
/// The glass is a platform view under the bar and takes no touches (the
/// package wraps it in IgnorePointer); the bar paints itself transparent
/// over it, see [glassBackground].
class GlassBar extends StatelessWidget {
  const GlassBar({super.key, required this.glass, required this.child});
  final bool glass;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!glass) return child;
    return NativeTheme(
      child: LiquidGlassContainer(
        config: const LiquidGlassConfig(shape: CNGlassEffectShape.rect, cornerRadius: 0),
        child: _GlassScope(child: child),
      ),
    );
  }

  /// [opaque] where the bar is not on glass, transparent where it is, so
  /// the glass shows through.
  /// Whether [context] is inside a bar drawn on native glass.
  static bool on(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_GlassScope>() != null;

  static Color glassBackground(BuildContext context, Color opaque) => context.dependOnInheritedWidgetOfExactType<_GlassScope>() == null ? opaque : Colors.transparent;
}

class _GlassScope extends InheritedWidget {
  const _GlassScope({required super.child});

  @override
  bool updateShouldNotify(_GlassScope oldWidget) => false;
}

/// A switch that is iOS's (drawn by Flutter) in the iOS app and Material's
/// everywhere else, the iOS web app included.
class AdaptiveSwitch extends StatelessWidget {
  const AdaptiveSwitch({super.key, required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    if (!NativeChrome.controls(context)) return Switch(value: value, onChanged: onChanged);
    return CupertinoSwitch(
      value: value,
      activeTrackColor: Paper.of(context).accent,
      onChanged: onChanged == null
          ? null
          : (v) {
              NativeChrome.tick();
              onChanged!(v);
            },
    );
  }
}
