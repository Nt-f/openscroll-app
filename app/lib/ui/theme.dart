import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../eink/eink.dart';
import '../state/settings.dart';

/// The reading palette. Light paper runs from plain white (warmth 0) through
/// the scribe's parchment (0.7) to ember (1); dark is one fixed night palette;
/// custom is whatever four colours the reader picked (see [Paper.custom]).
@immutable
class Paper extends ThemeExtension<Paper> {
  const Paper({
    required this.bg,
    required this.bgSoft,
    required this.panel,
    required this.panelStrong,
    required this.fg,
    required this.muted,
    required this.border,
    required this.accent,
    required this.accent2,
    required this.accentContrast,
    required this.highlight,
  });

  final Color bg, bgSoft, panel, panelStrong, fg, muted, border, accent, accent2, accentContrast, highlight;

  // The brand kit's black, white and gold. The page is plain paper and the
  // chrome plain ink, so the colour on a screen is the books' own cloth; gold
  // is what is done, chosen or pressed. The gold is the antique one, deep
  // enough to carry text on white (WCAG AA).
  static const _cool = Paper(
    bg: Color(0xFFFFFFFF),
    bgSoft: Color(0xFFF4F4F2),
    panel: Color(0xFFF4F4F2),
    panelStrong: Color(0xFFE8E8E5),
    fg: Color(0xFF000000),
    muted: Color(0xFF5F5E5A),
    border: Color(0x1F000000),
    accent: Color(0xFF7A5A08),
    accent2: Color(0xFF7A2E2A),
    accentContrast: Color(0xFFFFFFFF),
    highlight: Color(0xFF00E5FF),
  );

  static const _warm = Paper(
    bg: Color(0xFFFBF2DC),
    bgSoft: Color(0xFFF4E7C8),
    panel: Color(0xFFFFF8E7),
    panelStrong: Color(0xFFF6E8C8),
    fg: Color(0xFF2A1C0A),
    muted: Color(0xFF6B4B2A),
    border: Color(0x292A1C0A),
    accent: Color(0xFFA16207),
    accent2: Color(0xFFB91C1C),
    accentContrast: Color(0xFFFFF8E7),
    highlight: Color(0xFF00E5FF),
  );

  // Ember: the far end of the warmth slider, pushed from tan toward a
  // candlelit yellow.
  static const _ember = Paper(
    bg: Color(0xFFF6E5A0),
    bgSoft: Color(0xFFEEDA8C),
    panel: Color(0xFFFAEDB8),
    panelStrong: Color(0xFFEDDC96),
    fg: Color(0xFF2B2104),
    muted: Color(0xFF66521A),
    border: Color(0x332B2104),
    accent: Color(0xFF8A520B),
    accent2: Color(0xFF991B1B),
    accentContrast: Color(0xFFFAEDB8),
    highlight: Color(0xFF00E5FF),
  );

  static const night = Paper(
    bg: Color(0xFF000000),
    bgSoft: Color(0xFF141413),
    panel: Color(0xFF1A1A18),
    panelStrong: Color(0xFF282825),
    fg: Color(0xFFEDEBE6),
    muted: Color(0xFFA3A19B),
    border: Color(0x2EFFFFFF),
    accent: Color(0xFFE3BC4A),
    accent2: Color(0xFFD98C7C),
    accentContrast: Color(0xFF000000),
    highlight: Color(0xFF00E5FF),
  );

  static const scribeWarmth = 0.7;

  static Paper light(double warmth) {
    final w = warmth.clamp(0.0, 1.0);
    if (w <= scribeWarmth) return _cool.lerp(_warm, w / scribeWarmth);
    return _warm.lerp(_ember, (w - scribeWarmth) / (1 - scribeWarmth));
  }

  /// The custom theme: four colours the reader picked, and the rest derived
  /// from them as the web app's custom theme derives them, so a reader who
  /// picks only a page and an ink still gets panels, rules and muted text
  /// that belong to it. The mixes are in sRGB (Color.lerp), which is close
  /// enough at these small proportions to the oklab the web app uses.
  factory Paper.custom({required Color bg, required Color fg, required Color accent, required Color accent2, Color highlight = const Color(0xFF00E5FF)}) {
    Color mix(Color a, Color b, double t) => Color.lerp(a, b, t)!;
    return Paper(
      bg: bg,
      bgSoft: mix(bg, fg, 0.08),
      // Towards white, as the web app's panel is: lifted off the page on
      // light paper and on dark alike, as the night palette's panels are.
      panel: mix(bg, const Color(0xFFFFFFFF), 0.04),
      panelStrong: mix(bg, fg, 0.12),
      fg: fg,
      muted: mix(fg, bg, 0.45),
      border: fg.withValues(alpha: 0.14),
      accent: accent,
      accent2: accent2,
      accentContrast: inkOn(accent),
      highlight: highlight,
    );
  }

  /// Whether a theme drawn on [bg] is a light one or a dark one.
  static Brightness brightnessOn(Color bg) => ThemeData.estimateBrightnessForColor(bg);

  /// Black or white, whichever carries text on [color].
  static Color inkOn(Color color) => color.computeLuminance() > 0.179 ? const Color(0xFF000000) : const Color(0xFFFFFFFF);

  /// The WCAG contrast ratio between two colours, from 1 to 21.
  static double contrast(Color a, Color b) {
    final la = a.computeLuminance(), lb = b.computeLuminance();
    return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
  }

  /// What body text needs against its page (WCAG AA).
  static const minContrast = 4.5;

  Paper withHighlight(Color color) => copyWith(highlight: color);

  @override
  Paper copyWith({Color? highlight, Color? muted}) => Paper(
        bg: bg,
        bgSoft: bgSoft,
        panel: panel,
        panelStrong: panelStrong,
        fg: fg,
        muted: muted ?? this.muted,
        border: border,
        accent: accent,
        accent2: accent2,
        accentContrast: accentContrast,
        highlight: highlight ?? this.highlight,
      );

  @override
  Paper lerp(ThemeExtension<Paper>? other, double t) {
    if (other is! Paper) return this;
    Color c(Color a, Color b) => Color.lerp(a, b, t)!;
    return Paper(
      bg: c(bg, other.bg),
      bgSoft: c(bgSoft, other.bgSoft),
      panel: c(panel, other.panel),
      panelStrong: c(panelStrong, other.panelStrong),
      fg: c(fg, other.fg),
      muted: c(muted, other.muted),
      border: c(border, other.border),
      accent: c(accent, other.accent),
      accent2: c(accent2, other.accent2),
      accentContrast: c(accentContrast, other.accentContrast),
      highlight: c(highlight, other.highlight),
    );
  }

  static Paper of(BuildContext context) => Theme.of(context).extension<Paper>()!;
}

/// The corners, by what they are on: a book's board, a control, and a panel
/// of rows. Buttons and chips are capsules.
abstract final class Corners {
  static const book = 3.0, control = 12.0, panel = 20.0;
}

/// The label over a group of rows, or a small one beside a title: a word in
/// sentence case, in the muted ink. iOS stopped setting these in capitals
/// with Liquid Glass, and Hebrew never had any.
TextStyle labelStyle(Paper paper, {double size = 13.5, Color? color}) =>
    TextStyle(fontSize: size, fontWeight: FontWeight.w600, color: color ?? paper.muted);

const serif = 'Literata';
const hebrewSerif = 'FrankRuhlLibre';

/// Rashi script, for commentaries set as the printed page sets them.
const rashiScript = 'NotoRashiHebrew';
const serifFallback = [hebrewSerif, 'Georgia', 'Times New Roman', 'serif'];

/// The interface's sans on e-ink, bundled: the Kindle has no system fonts,
/// and text set in a family it does not have is not drawn at all. Hebrew
/// falls back to the bundled Frank Ruhl Libre. Elsewhere the platform's own
/// UI font is used.
const sans = 'Inter';
const sansFallback = [hebrewSerif, serif];

/// The custom palette as a theme, light or dark as its background is.
ThemeData customTheme(Settings settings) {
  final paper = customPaper(settings);
  return buildTheme(paper, Paper.brightnessOn(paper.bg));
}

Paper customPaper(Settings settings) {
  final c = settings.customColors;
  Color pick(String key) => Color(c[key] ?? Settings.defaultCustomColors[key]!);
  return Paper.custom(bg: pick('bg'), fg: pick('fg'), accent: pick('accent'), accent2: pick('accent2'), highlight: Color(settings.highlightColor));
}

ThemeData buildTheme(Paper paper, Brightness brightness) {
  final scheme = ColorScheme(
    brightness: brightness,
    primary: paper.accent,
    onPrimary: paper.accentContrast,
    secondary: paper.accent2,
    onSecondary: paper.accentContrast,
    error: const Color(0xFFDC2626),
    onError: Colors.white,
    surface: paper.bg,
    onSurface: paper.fg,
    surfaceContainerLowest: paper.panel,
    surfaceContainerLow: paper.panel,
    surfaceContainer: paper.bgSoft,
    surfaceContainerHigh: paper.panelStrong,
    surfaceContainerHighest: paper.panelStrong,
    onSurfaceVariant: paper.muted,
    outline: paper.border,
    outlineVariant: paper.border,
    primaryContainer: paper.panelStrong,
    onPrimaryContainer: paper.fg,
    secondaryContainer: paper.panelStrong,
    onSecondaryContainer: paper.fg,
  );
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    brightness: brightness,
    scaffoldBackgroundColor: paper.bg,
    extensions: [paper],
    visualDensity: VisualDensity.standard,
    fontFamily: Eink.enabled ? sans : null,
    fontFamilyFallback: Eink.enabled ? sansFallback : null,
  );
  final text = base.textTheme.apply(bodyColor: paper.fg, displayColor: paper.fg);
  return base.copyWith(
    textTheme: text.copyWith(
      headlineLarge: text.headlineLarge?.copyWith(fontFamily: serif, fontFamilyFallback: serifFallback, fontWeight: FontWeight.w600),
      headlineMedium: text.headlineMedium?.copyWith(fontFamily: serif, fontFamilyFallback: serifFallback, fontWeight: FontWeight.w600),
      headlineSmall: text.headlineSmall?.copyWith(fontFamily: serif, fontFamilyFallback: serifFallback, fontWeight: FontWeight.w600),
      titleLarge: text.titleLarge?.copyWith(fontFamily: serif, fontFamilyFallback: serifFallback, fontWeight: FontWeight.w600),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: paper.bg,
      foregroundColor: paper.fg,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0.5,
      centerTitle: false,
      titleTextStyle: TextStyle(fontFamily: serif, fontFamilyFallback: serifFallback, fontSize: 20, fontWeight: FontWeight.w600, color: paper.fg),
    ),
    cardTheme: CardThemeData(
      color: paper.panel,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Corners.panel)),
    ),
    dividerTheme: DividerThemeData(color: paper.border, space: 1, thickness: 1),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: paper.panel,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
    ),
    dialogTheme: DialogThemeData(backgroundColor: paper.panel, surfaceTintColor: Colors.transparent),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: paper.bg,
      surfaceTintColor: Colors.transparent,
      // Ink and grey: the books behind are colourful enough.
      indicatorColor: paper.panelStrong,
      elevation: 0,
    ),
    navigationRailTheme: NavigationRailThemeData(backgroundColor: paper.bg, indicatorColor: paper.panelStrong),
    chipTheme: ChipThemeData(
      backgroundColor: paper.panel,
      side: BorderSide(color: paper.border),
      shape: const StadiumBorder(),
    ),
    snackBarTheme: SnackBarThemeData(behavior: SnackBarBehavior.floating, backgroundColor: paper.fg, contentTextStyle: TextStyle(color: paper.bg)),
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      // Android's back gesture shows the page underneath as you swipe
      // (predictive back, enabled in AndroidManifest.xml).
      TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
      TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
      TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
    }),
  );
}
