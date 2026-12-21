// Menus that feel at home on each platform, drawn by Flutter.
//
// iOS: the pull-down menu iOS draws for a button (rounded, frosted, the
// checkmark leading and the symbol trailing), grown from the button that
// opened it. Drawn here rather than as UIKit's own menu because the rows of
// a scrolling list (a shelf's spines, a settings page) would each need a
// platform view of their own (native_chrome.dart says why that is avoided).
// Android: a choice of one is a dialog of radio buttons, as the system's own
// settings ask it; an action menu is Material's. Everywhere else (desktop,
// the web, the Kindle) the Material dropdown stays.
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../eink/eink.dart';
import '../../eink/eink_theme.dart';
import '../../state/settings.dart';
import '../native_chrome.dart';
import '../theme.dart';

/// One entry of an action menu.
class MenuAction<T> {
  const MenuAction({required this.value, required this.label, required this.icon, this.destructive = false, this.checked = false, this.badge, this.subtitle});
  final T value;
  final String label;
  final IconData icon;
  final bool destructive;
  final bool checked;
  final String? badge;
  final String? subtitle;
}

/// Whether menus take iOS's look here: the iOS app, unless the reader has
/// turned its native chrome off. Read, not watched, as menus open from taps;
/// the pages that draw with it rebuild with the settings anyway.
bool iosMenus(BuildContext context) => NativeChrome.platform && (Provider.of<Settings?>(context, listen: false)?.nativeChrome ?? true);

/// Whether a choice of one is asked as Android asks it.
bool get _androidDialogs => !kIsWeb && defaultTargetPlatform == TargetPlatform.android && !Eink.enabled;

/// Picks one of [options] (value → its name), [value] being the current one.
/// [anchor] is what was tapped, for the menus that grow from it.
Future<T?> pickChoice<T>({
  required BuildContext context,
  required String title,
  required Map<T, String> options,
  required T value,
  Rect? anchor,
}) async {
  if (iosMenus(context)) {
    return showActionMenu<T>(
      context: context,
      anchor: anchor,
      groups: [
        [for (final e in options.entries) MenuAction<T>(value: e.key, label: e.value, icon: Icons.check, checked: e.key == value)],
      ],
      choice: true,
    );
  }
  if (_androidDialogs) {
    return showDialog<T>(
      context: context,
      builder: (context) => _ChoiceDialog<T>(title: title, options: options, value: value),
    );
  }
  final paper = Paper.of(context);
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
  final at = anchor ?? Rect.fromLTWH(overlay.size.width - 48, 0, 48, 48);
  final rtl = Directionality.of(context) == TextDirection.rtl;
  return showMenu<T>(
    context: context,
    position: rtl
        ? RelativeRect.fromLTRB(at.left + 12, at.top + 8, overlay.size.width - at.left - 200, 0)
        : RelativeRect.fromLTRB(at.right - 200, at.top + 8, overlay.size.width - at.right + 12, 0),
    color: paper.panel,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    items: [for (final e in options.entries) CheckedPopupMenuItem<T>(value: e.key, checked: e.key == value, child: Text(e.value))],
    popUpAnimationStyle: einkNoAnimation,
  );
}

/// A menu of actions in [groups], set apart from each other. On iOS the
/// pull-down menu; elsewhere Material's, every entry with its icon.
Future<T?> showActionMenu<T>({
  required BuildContext context,
  required List<List<MenuAction<T>>> groups,
  Rect? anchor,
  double minWidth = 230,
  bool choice = false,
  String? header,
}) {
  final groupsShown = [for (final g in groups) if (g.isNotEmpty) g];
  if (iosMenus(context)) {
    NativeChrome.tick();
    return Navigator.of(context).push<T>(_IosMenuRoute<T>(anchor: anchor, groups: groupsShown, choice: choice, header: header, capturedThemes: InheritedTheme.capture(from: context, to: Navigator.of(context).context)));
  }
  final paper = Paper.of(context);
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
  final at = anchor ?? Rect.fromLTWH(overlay.size.width - 48, 0, 48, 48);
  return showMenu<T>(
    context: context,
    // Hung from under the button, clear of it.
    position: RelativeRect.fromRect(Rect.fromLTWH(at.left, at.bottom + 4, at.width, 0), Offset.zero & overlay.size),
    color: paper.panel,
    constraints: BoxConstraints(minWidth: minWidth),
    popUpAnimationStyle: einkNoAnimation,
    items: [
      if (header != null) PopupMenuItem<T>(enabled: false, height: 36, child: Text(header, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: paper.muted))),
      for (final (i, g) in groupsShown.indexed) ...[
        if (i > 0) const PopupMenuDivider(height: 9),
        for (final a in g)
          PopupMenuItem<T>(
            value: a.value,
            height: 46,
            child: Row(
              children: [
                Icon(a.icon, size: 22, color: a.destructive ? Theme.of(context).colorScheme.error : (a.checked ? paper.accent : paper.muted)),
                const SizedBox(width: 14),
                Expanded(child: Text(a.label, style: TextStyle(fontSize: 15, color: a.destructive ? Theme.of(context).colorScheme.error : null))),
                if (a.badge != null) _Badge(a.badge!),
              ],
            ),
          ),
      ],
    ],
  );
}

class _Badge extends StatelessWidget {
  const _Badge(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
      decoration: BoxDecoration(color: paper.accent, borderRadius: BorderRadius.circular(10)),
      child: Text(text, style: TextStyle(fontSize: 11.5, color: paper.accentContrast, fontWeight: FontWeight.w600)),
    );
  }
}

/// Android's way of asking for one of a few: a dialog of radio buttons that
/// closes on the choice.
class _ChoiceDialog<T> extends StatelessWidget {
  const _ChoiceDialog({required this.title, required this.options, required this.value});
  final String title;
  final Map<T, String> options;
  final T value;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(title),
      contentPadding: const EdgeInsets.only(top: 12, bottom: 8),
      content: SingleChildScrollView(
        child: RadioGroup<T>(
          groupValue: value,
          onChanged: (v) => Navigator.of(context).pop(v),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [for (final e in options.entries) RadioListTile<T>(value: e.key, title: Text(e.value), contentPadding: const EdgeInsets.symmetric(horizontal: 24))],
          ),
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(MaterialLocalizations.of(context).cancelButtonLabel))],
    );
  }
}

class _IosMenuRoute<T> extends PopupRoute<T> {
  _IosMenuRoute({required this.anchor, required this.groups, required this.choice, required this.capturedThemes, this.header});
  final String? header;
  final Rect? anchor;
  final List<List<MenuAction<T>>> groups;
  final bool choice;
  final CapturedThemes capturedThemes;

  @override
  Color? get barrierColor => Colors.black.withValues(alpha: 0.06);

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => 'Close';

  @override
  Duration get transitionDuration => const Duration(milliseconds: 260);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 160);

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
    final media = MediaQuery.of(context);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final at = anchor ?? Rect.fromLTWH(rtl ? 0 : media.size.width - 48, media.padding.top, 48, 48);
    return capturedThemes.wrap(
      CustomSingleChildLayout(
        delegate: _IosMenuLayout(anchor: at, padding: media.padding, rtl: rtl),
        child: _IosMenu<T>(groups: groups, choice: choice, header: header, animation: animation, growFromEnd: !rtl, below: true),
      ),
    );
  }
}

/// Under the anchor and lined up with its trailing edge, or above it when
/// the screen has no room below; kept inside the screen.
class _IosMenuLayout extends SingleChildLayoutDelegate {
  _IosMenuLayout({required this.anchor, required this.padding, required this.rtl});
  final Rect anchor;
  final EdgeInsets padding;
  final bool rtl;
  static const margin = 10.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => BoxConstraints(
        minWidth: 0,
        maxWidth: (constraints.maxWidth - margin * 2).clamp(0, 280),
        maxHeight: constraints.maxHeight - padding.top - padding.bottom - margin * 2,
      );

  @override
  Offset getPositionForChild(Size size, Size child) {
    var x = rtl ? anchor.left : anchor.right - child.width;
    x = x.clamp(margin, size.width - child.width - margin);
    final roomBelow = size.height - padding.bottom - margin - (anchor.bottom + 6);
    var y = roomBelow >= child.height ? anchor.bottom + 6 : anchor.top - 6 - child.height;
    y = y.clamp(padding.top + margin, size.height - padding.bottom - margin - child.height);
    return Offset(x, y);
  }

  @override
  bool shouldRelayout(_IosMenuLayout old) => old.anchor != anchor || old.padding != padding || old.rtl != rtl;
}

class _IosMenu<T> extends StatelessWidget {
  const _IosMenu({required this.groups, required this.choice, required this.animation, required this.growFromEnd, required this.below, this.header});
  final String? header;
  final List<List<MenuAction<T>>> groups;
  final bool choice;
  final Animation<double> animation;
  final bool growFromEnd;
  final bool below;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final red = dark ? const Color(0xFFFF6961) : const Color(0xFFD70015);
    final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutBack, reverseCurve: Curves.easeIn);
    final rows = <Widget>[
      // What the menu is about, small and grey, as iOS heads a menu.
      if (header != null)
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 6, 16, 6),
          child: Text(header!, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: paper.muted)),
        ),
    ];
    for (final (i, g) in groups.indexed) {
      if (i > 0) rows.add(Container(height: 8, color: paper.fg.withValues(alpha: 0.06)));
      for (final a in g) {
        final color = a.destructive ? red : paper.fg;
        rows.add(
          InkWell(
            onTap: () => Navigator.of(context).pop(a.value),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 46),
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 16, 10),
                child: Row(
                  children: [
                    if (choice) ...[
                      SizedBox(width: 20, child: a.checked ? Icon(Icons.check_rounded, size: 20, color: paper.fg) : null),
                      const SizedBox(width: 10),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(a.label, style: TextStyle(fontSize: 16.5, color: color)),
                          if (a.subtitle != null) Text(a.subtitle!, style: TextStyle(fontSize: 13, color: paper.muted)),
                        ],
                      ),
                    ),
                    if (a.badge != null) ...[const SizedBox(width: 8), _Badge(a.badge!)],
                    if (!choice) ...[const SizedBox(width: 12), Icon(a.icon, size: 21, color: color)],
                  ],
                ),
              ),
            ),
          ),
        );
      }
    }
    return FadeTransition(
      opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
      child: ScaleTransition(
        scale: Tween(begin: 0.6, end: 1.0).animate(curved),
        alignment: below ? (growFromEnd ? Alignment.topRight : Alignment.topLeft) : (growFromEnd ? Alignment.bottomRight : Alignment.bottomLeft),
        child: IntrinsicWidth(
          stepWidth: 8,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 230),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(24),
                boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: dark ? 0.5 : 0.22), blurRadius: 40, offset: const Offset(0, 14))],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(24),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 30, sigmaY: 30),
                  child: Material(
                    color: paper.panel.withValues(alpha: 0.86),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24), side: BorderSide(color: Colors.white.withValues(alpha: dark ? 0.12 : 0.6))),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: rows),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
