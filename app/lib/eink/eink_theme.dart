import 'package:material_ui/material_ui.dart';

import '../ui/theme.dart';
import 'eink.dart';

/// Ink and paper for e-ink: pure white, pure black, and a dark grey for
/// what is secondary. No tints, no translucency.
const einkPaper = Paper(
  bg: Color(0xFFFFFFFF),
  bgSoft: Color(0xFFFFFFFF),
  panel: Color(0xFFFFFFFF),
  panelStrong: Color(0xFFFFFFFF),
  fg: Color(0xFF000000),
  muted: Color(0xFF333333),
  border: Color(0xFF000000),
  accent: Color(0xFF000000),
  accent2: Color(0xFF000000),
  accentContrast: Color(0xFFFFFFFF),
  // Painted at about 40% behind the selected phrase: a light, solid grey
  // under black text.
  highlight: Color(0xFF707070),
);

const einkInk = Color(0xFF000000);
const einkPage = Color(0xFFFFFFFF);

/// The width of an e-ink rule: thin lines break up on the panel.
const einkRule = 1.5;

/// No transition: the next page is simply there.
class EinkPageTransitionsBuilder extends PageTransitionsBuilder {
  const EinkPageTransitionsBuilder();

  @override
  Duration get transitionDuration => Duration.zero;

  @override
  Duration get reverseTransitionDuration => Duration.zero;

  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) =>
      child;
}

const _transparent = WidgetStatePropertyAll<Color?>(Colors.transparent);

ButtonStyle _button({bool outlined = false, bool filled = false}) => ButtonStyle(
  splashFactory: NoSplash.splashFactory,
  overlayColor: _transparent,
  shadowColor: _transparent,
  surfaceTintColor: _transparent,
  elevation: const WidgetStatePropertyAll(0),
  animationDuration: Duration.zero,
  foregroundColor: WidgetStateProperty.resolveWith((s) {
    if (s.contains(WidgetState.disabled)) return const Color(0xFF555555);
    return filled ? einkPage : einkInk;
  }),
  backgroundColor: filled ? WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? const Color(0xFF888888) : einkInk) : null,
  side: outlined ? const WidgetStatePropertyAll(BorderSide(color: einkInk, width: einkRule)) : null,
  textStyle: const WidgetStatePropertyAll(TextStyle(fontFamily: sans, fontFamilyFallback: sansFallback, fontWeight: FontWeight.w600)),
);

/// The app's theme, redrawn for e-ink: the same fonts and layout, in black
/// on white, with no shadows, ripples, tints or transitions.
ThemeData buildEinkTheme() {
  final base = buildTheme(einkPaper, Brightness.light);
  const side = BorderSide(color: einkInk, width: einkRule);
  final scheme = base.colorScheme.copyWith(
    primary: einkInk,
    onPrimary: einkPage,
    secondary: einkInk,
    onSecondary: einkPage,
    tertiary: einkInk,
    onTertiary: einkPage,
    error: einkInk,
    onError: einkPage,
    primaryContainer: einkPage,
    onPrimaryContainer: einkInk,
    secondaryContainer: einkPage,
    onSecondaryContainer: einkInk,
    tertiaryContainer: einkPage,
    onTertiaryContainer: einkInk,
    surfaceTint: Colors.transparent,
    shadow: Colors.transparent,
    scrim: Colors.transparent,
    outline: einkInk,
    outlineVariant: einkInk,
    inverseSurface: einkInk,
    onInverseSurface: einkPage,
  );
  final text = base.textTheme.apply(bodyColor: einkInk, displayColor: einkInk);
  return base.copyWith(
    colorScheme: scheme,
    textTheme: text,
    splashFactory: NoSplash.splashFactory,
    splashColor: Colors.transparent,
    highlightColor: Colors.transparent,
    hoverColor: Colors.transparent,
    focusColor: Colors.transparent,
    shadowColor: Colors.transparent,
    canvasColor: einkPage,
    dividerColor: einkInk,
    disabledColor: const Color(0xFF555555),
    unselectedWidgetColor: einkInk,
    pageTransitionsTheme: PageTransitionsTheme(builders: {for (final p in TargetPlatform.values) p: const EinkPageTransitionsBuilder()}),
    appBarTheme: base.appBarTheme.copyWith(
      backgroundColor: einkPage,
      foregroundColor: einkInk,
      elevation: 0,
      scrolledUnderElevation: 0,
      shadowColor: Colors.transparent,
    ),
    cardTheme: base.cardTheme.copyWith(
      color: einkPage,
      elevation: 0,
      shadowColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: side),
    ),
    dividerTheme: const DividerThemeData(color: einkInk, space: 1, thickness: 1),
    bottomSheetTheme: base.bottomSheetTheme.copyWith(
      backgroundColor: einkPage,
      modalBarrierColor: Colors.transparent,
      elevation: 0,
      modalElevation: 0,
      shadowColor: Colors.transparent,
      dragHandleColor: einkInk,
      shape: const RoundedRectangleBorder(
        side: side,
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: einkPage,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shadowColor: Colors.transparent,
      barrierColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: einkInk, width: 2),
        borderRadius: BorderRadius.all(Radius.circular(12)),
      ),
    ),
    popupMenuTheme: const PopupMenuThemeData(
      color: einkPage,
      elevation: 0,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(side: side, borderRadius: BorderRadius.all(Radius.circular(8))),
    ),
    menuTheme: const MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(einkPage),
        elevation: WidgetStatePropertyAll(0),
        shadowColor: _transparent,
        side: WidgetStatePropertyAll(side),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: einkPage,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      elevation: 0,
      indicatorColor: einkPage,
      indicatorShape: const StadiumBorder(side: BorderSide(color: einkInk, width: 2)),
      overlayColor: _transparent,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => TextStyle(fontFamily: sans, fontFamilyFallback: sansFallback, fontSize: 12, color: einkInk, fontWeight: s.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w500),
      ),
      iconTheme: const WidgetStatePropertyAll(IconThemeData(color: einkInk)),
    ),
    navigationRailTheme: const NavigationRailThemeData(
      backgroundColor: einkPage,
      indicatorColor: einkPage,
      indicatorShape: StadiumBorder(side: BorderSide(color: einkInk, width: 2)),
      elevation: 0,
    ),
    chipTheme: const ChipThemeData(
      backgroundColor: einkPage,
      selectedColor: einkPage,
      disabledColor: einkPage,
      checkmarkColor: einkInk,
      side: side,
      shape: StadiumBorder(side: side),
      elevation: 0,
      pressElevation: 0,
      shadowColor: Colors.transparent,
      selectedShadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      labelStyle: TextStyle(fontFamily: sans, fontFamilyFallback: sansFallback, color: einkInk, fontWeight: FontWeight.w500),
      iconTheme: IconThemeData(color: einkInk),
    ),
    snackBarTheme: const SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: einkPage,
      elevation: 0,
      contentTextStyle: TextStyle(fontFamily: sans, fontFamilyFallback: sansFallback, color: einkInk, fontSize: 15, fontWeight: FontWeight.w500),
      actionTextColor: einkInk,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: einkInk, width: 2),
        borderRadius: BorderRadius.all(Radius.circular(8)),
      ),
    ),
    tooltipTheme: const TooltipThemeData(
      decoration: BoxDecoration(color: einkInk),
      textStyle: TextStyle(fontFamily: sans, fontFamilyFallback: sansFallback, color: einkPage),
      waitDuration: Duration(days: 1), // no hover tooltips: there is no hover
      exitDuration: Duration.zero,
    ),
    textButtonTheme: TextButtonThemeData(style: _button()),
    outlinedButtonTheme: OutlinedButtonThemeData(style: _button(outlined: true)),
    filledButtonTheme: FilledButtonThemeData(style: _button(filled: true)),
    elevatedButtonTheme: ElevatedButtonThemeData(style: _button(outlined: true)),
    iconButtonTheme: IconButtonThemeData(style: _button()),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: _button().copyWith(
        side: const WidgetStatePropertyAll(side),
        backgroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? einkInk : einkPage),
        foregroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? einkPage : einkInk),
        iconColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? einkPage : einkInk),
      ),
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: einkPage,
      foregroundColor: einkInk,
      elevation: 0,
      focusElevation: 0,
      hoverElevation: 0,
      highlightElevation: 0,
      splashColor: Colors.transparent,
      shape: CircleBorder(side: BorderSide(color: einkInk, width: 2)),
    ),
    listTileTheme: const ListTileThemeData(iconColor: einkInk, textColor: einkInk, selectedColor: einkInk),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? einkPage : einkInk),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? einkInk : einkPage),
      trackOutlineColor: const WidgetStatePropertyAll(einkInk),
      trackOutlineWidth: const WidgetStatePropertyAll(2),
      overlayColor: _transparent,
      splashRadius: 0,
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? einkInk : einkPage),
      checkColor: const WidgetStatePropertyAll(einkPage),
      side: const BorderSide(color: einkInk, width: 2),
      overlayColor: _transparent,
      splashRadius: 0,
    ),
    radioTheme: const RadioThemeData(fillColor: WidgetStatePropertyAll(einkInk), overlayColor: _transparent, splashRadius: 0),
    sliderTheme: const SliderThemeData(
      activeTrackColor: einkInk,
      inactiveTrackColor: Color(0xFFBBBBBB),
      thumbColor: einkInk,
      overlayColor: Colors.transparent,
      valueIndicatorColor: einkInk,
      showValueIndicator: ShowValueIndicator.never,
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: einkInk, linearTrackColor: Color(0xFFDDDDDD), circularTrackColor: Colors.transparent),
    inputDecorationTheme: base.inputDecorationTheme.copyWith(
      fillColor: einkPage,
      hintStyle: const TextStyle(fontFamily: sans, fontFamilyFallback: sansFallback, color: Color(0xFF444444)),
      enabledBorder: const OutlineInputBorder(borderSide: side),
      focusedBorder: const OutlineInputBorder(borderSide: BorderSide(color: einkInk, width: 2.5)),
      border: const OutlineInputBorder(borderSide: side),
    ),
    textSelectionTheme: const TextSelectionThemeData(cursorColor: einkInk, selectionColor: Color(0xFFBBBBBB), selectionHandleColor: einkInk),
    scrollbarTheme: const ScrollbarThemeData(thumbColor: WidgetStatePropertyAll(einkInk)),
  );
}

/// [color] at [alpha], except on e-ink, where a see-through colour lands
/// as a grey: there it stays solid.
Color faded(Color color, double alpha) => Eink.enabled ? color : color.withValues(alpha: alpha);

/// One of the app's fixed colours ([normal]), or [eink] in e-ink mode.
Color einkOr(Color eink, Color normal) => Eink.enabled ? eink : normal;

/// How a snack bar, dialog or menu comes and goes: on e-ink it is simply
/// there, then gone.
AnimationStyle? get einkSnack => einkNoAnimation;
AnimationStyle? get einkNoAnimation => Eink.enabled ? AnimationStyle.noAnimation : null;
