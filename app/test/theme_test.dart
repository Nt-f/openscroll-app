import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openscroll/state/settings.dart';
import 'package:openscroll/ui/settings_page.dart';
import 'package:openscroll/ui/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('custom theme', () {
    test('derives a dark palette from a dark page', () {
      final paper = Paper.custom(bg: const Color(0xFF101010), fg: const Color(0xFFEEEEEE), accent: const Color(0xFFFFD54F), accent2: const Color(0xFF7C3AED));
      expect(Paper.brightnessOn(paper.bg), Brightness.dark);
      expect(customThemeBrightness(paper), Brightness.dark);
      // A yellow accent carries black text; the muted ink sits between.
      expect(paper.accentContrast, const Color(0xFF000000));
      expect(paper.muted.computeLuminance(), inExclusiveRange(paper.bg.computeLuminance(), paper.fg.computeLuminance()));
      expect(paper.border.a, lessThan(0.5));
    });

    test('a light page is a light theme', () {
      final paper = Paper.custom(bg: const Color(0xFFFFFFFF), fg: const Color(0xFF0F172A), accent: const Color(0xFF2563EB), accent2: const Color(0xFF7C3AED));
      expect(customThemeBrightness(paper), Brightness.light);
      expect(paper.accentContrast, const Color(0xFFFFFFFF));
    });

    test('contrast ratio', () {
      expect(Paper.contrast(const Color(0xFF000000), const Color(0xFFFFFFFF)), closeTo(21, 0.01));
      expect(Paper.contrast(const Color(0xFF777777), const Color(0xFF777777)), closeTo(1, 0.01));
      expect(Paper.contrast(const Color(0xFF0F172A), const Color(0xFFFFFFFF)), greaterThan(Paper.minContrast));
      expect(Paper.contrast(const Color(0xFF999999), const Color(0xFFFFFFFF)), lessThan(Paper.minContrast));
    });

    test('hex codes', () {
      expect(parseHex('#1d1a16'), const Color(0xFF1D1A16));
      expect(parseHex('fff'), const Color(0xFFFFFFFF));
      expect(parseHex('#12345'), isNull);
      expect(parseHex('zzzzzz'), isNull);
      expect(hexOf(const Color(0xFF0A0B0C)), '#0A0B0C');
    });

    test('stored colours are read one by one, opaque, defaults for the rest', () async {
      SharedPreferences.setMockInitialValues({
        'openscroll.settings.v2': jsonEncode({
          'theme': 'custom',
          'customColors': {'bg': 'red', 'fg': 0x00112233, 'accent2': 0xFF445566},
        }),
      });
      final settings = Settings(await SharedPreferences.getInstance());
      expect(settings.theme, AppTheme.custom);
      expect(settings.customColors['bg'], Settings.defaultCustomColors['bg']);
      expect(settings.customColors['fg'], 0xFF112233);
      expect(settings.customColors['accent'], Settings.defaultCustomColors['accent']);
      expect(settings.customColors['accent2'], 0xFF445566);
    });
  });
}

Brightness customThemeBrightness(Paper paper) => buildTheme(paper, Paper.brightnessOn(paper.bg)).brightness;
