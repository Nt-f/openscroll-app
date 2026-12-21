import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show compute;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/pdf_pages.dart';
import '../../render/model.dart';
import '../../render/xml_renderer.dart';
import '../../state/session.dart';
import '../../state/settings.dart';
import '../reader/block_view.dart';
import '../theme.dart';
import 'offscreen.dart';
import 'sheets.dart';

/// How finely a printout is photographed: dots an inch.
const printDpi = 200.0;
const _ratio = printDpi / 72;

/// White paper and black ink, for the reader's own text in print.
final printPaper = Paper.custom(bg: Colors.white, fg: Colors.black, accent: const Color(0xFF2A2A2A), accent2: const Color(0xFF4A4A4A), highlight: const Color(0xFFDDDDDD));

/// A finished printout: the PDF, and a small picture of each page to show.
class Printout {
  Printout(this.pdf, this.thumbnails);
  final Uint8List pdf;
  final List<ui.Image> thumbnails;
  int get pages => thumbnails.length;

  void dispose() {
    for (final t in thumbnails) {
      t.dispose();
    }
  }
}

/// The widgets' surroundings, off the screen: the app's providers, a white
/// theme, and the reader's language.
Offscreen offscreenFor(BuildContext context) {
  final session = context.read<Session>();
  final settings = context.read<Settings>();
  final locale = Localizations.maybeLocaleOf(context) ?? const Locale('en');
  final direction = Directionality.of(context);
  final theme = buildTheme(printPaper, Brightness.light);
  return Offscreen(
    View.of(context),
    wrap: (child) => MultiProvider(
      providers: [
        ChangeNotifierProvider<Session>.value(value: session),
        ChangeNotifierProvider<Settings>.value(value: settings),
      ],
      child: Localizations(
        locale: locale,
        delegates: const [DefaultWidgetsLocalizations.delegate, DefaultMaterialLocalizations.delegate],
        child: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.noScaling, disableAnimations: true),
          child: Theme(
            data: theme,
            child: Directionality(
              textDirection: direction,
              // Inside the Material, which sets a text style of its own.
              child: Material(
                type: MaterialType.transparency,
                child: DefaultTextStyle(
                  style: const TextStyle(color: Colors.black, fontFamily: serif, fontFamilyFallback: serifFallback),
                  child: child,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// A small copy of a grey page, to show before it is saved.
Future<ui.Image> _thumbnail(Uint8List grey, int width, int height) {
  const step = 6;
  final w = width ~/ step, h = height ~/ step;
  final rgba = Uint8List(w * h * 4);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final g = grey[(y * step) * width + x * step];
      final o = (y * w + x) * 4;
      rgba[o] = rgba[o + 1] = rgba[o + 2] = g;
      rgba[o + 3] = 255;
    }
  }
  final done = Completer<ui.Image>();
  ui.decodeImageFromPixels(rgba, w, h, ui.PixelFormat.rgba8888, done.complete);
  return done.future;
}

/// Sheets that are each a whole page (a schedule's), photographed as they
/// are. [progress] hears each one done.
Future<Printout> printSheets(Offscreen stage, List<Widget> sheets, {void Function(int done, int total)? progress}) async {
  final pdf = PdfPages();
  final thumbs = <ui.Image>[];
  for (var i = 0; i < sheets.length; i++) {
    final shot = await stage.capture(sheets[i], width: letterSheet.width, height: letterSheet.height, pixelRatio: _ratio, patience: Duration.zero);
    final w = shot.image.width, h = shot.image.height;
    final grey = await greyPixels(shot.image);
    pdf.add(GreyPage(width: w, height: h, pixels: grey, pointsWide: letterSheet.width, pointsHigh: letterSheet.height));
    thumbs.add(await _thumbnail(grey, w, h));
    progress?.call(i + 1, sheets.length);
  }
  return Printout(pdf.build(), thumbs);
}

// ── Text ────────────────────────────────────────────────────────────────────

/// One section of text to print: a file of a volume, rendered as the reader
/// would for its shelf.
class PrintSection {
  PrintSection({required this.file, this.title});
  final String file;

  /// Its contents label ("2a"), set over it; none when not known.
  final String? title;
}

/// One reading to print: what it is, for the head of its pages, and its
/// sections.
class PrintReading {
  PrintReading({required this.heading, required this.sections, required this.options, required this.hebrewView});
  final String heading;
  final List<PrintSection> sections;
  final RenderOptions options;
  final bool hebrewView;
}

SectionDoc _render((String, String, RenderOptions) a) => renderSection(a.$1, a.$2, a.$3);

/// Whether [b] shows a picture anywhere in it (its own text, either side of
/// a pair, a table's cells, the notes under it): one that is fetched and
/// decoded as it builds, to be waited for before it is photographed.
bool _hasFigure(Block b) =>
    b.runs.any((r) => r.image != null) ||
    [...b.hebrew, ...b.english].any(_hasFigure) ||
    b.rows.any((row) => row.any((cell) => cell.any((r) => r.image != null))) ||
    b.notes.any((n) => n.paragraphs.any((p) => p.any((r) => r.image != null)));

/// Margins and the type size of a page of text, in points.
const _side = 50.0, _top = 56.0, _bottom = 52.0;
const _bodyPoints = 10.5;

/// A page being filled, in pixels: blocks are copied onto it top down, and
/// it is handed on when full.
class _Pager {
  _Pager(this.onPage);
  final Future<void> Function(Uint8List grey, int width, int height) onPage;

  static final int width = (letterSheet.width * _ratio).round();
  static final int height = (letterSheet.height * _ratio).round();
  static final int left = (_side * _ratio).round();
  static final int top = (_top * _ratio).round();
  static final int bottom = height - (_bottom * _ratio).round();

  Uint8List? _page;
  int _y = 0;
  bool get empty => _page == null || _y == top;

  void _start() {
    _page = Uint8List(width * height)..fillRange(0, width * height, 255);
    _y = top;
  }

  /// Hands on the page as it is, held headings and all.
  Future<void> flush() async {
    await _release();
    await _hand();
  }

  /// Ends the page as it is and starts the next, held headings included.
  Future<void> newPage() async {
    await flush();
    _start();
  }

  Future<void> _hand() async {
    final page = _page;
    if (page == null || _y == top) return;
    _page = null;
    await onPage(page, width, height);
  }

  /// The next page, for the block being placed (and any headings held for
  /// it, which go with it rather than staying behind).
  Future<void> _turn() async {
    await _hand();
    _start();
  }

  void _copy(Uint8List grey, int w, int from, int to) {
    final page = _page!;
    final cols = w.clamp(0, width - left);
    for (var y = from; y < to; y++) {
      final dst = (_y + y - from) * width + left;
      page.setRange(dst, dst + cols, grey, y * w);
    }
    _y += to - from;
  }

  /// Where a block [h] high may be cut to end the page [room] pixels down:
  /// the lowest row in its lower part that is all one shade (paper, or a
  /// statement's band between two lines), so no line of text is cut
  /// through; [room] itself when there is none. A band's edge bar, at either
  /// side, does not count against a row.
  static int _cutAt(Uint8List grey, int w, int from, int room) {
    final edge = (w * 0.03).round();
    for (var y = from + room - 1; y > from + room * 0.4; y--) {
      final row = y * w;
      var lo = 255, hi = 0;
      for (var x = edge; x < w - edge; x += 2) {
        final v = grey[row + x];
        if (v < lo) lo = v;
        if (v > hi) hi = v;
        if (hi - lo > 14) break;
      }
      if (hi - lo <= 14) return y - from;
    }
    return room;
  }

  /// Headings waiting for what they head, to go on whichever page it does.
  final _held = <(Uint8List, int, int)>[];

  /// Puts a block's picture on the page, going on to the next where it does
  /// not fit. A [keepWithNext] block (a heading, a passage's introduction)
  /// is held until the next block comes, and goes on the page with it.
  Future<void> place(Uint8List grey, int w, int h, {bool keepWithNext = false}) async {
    if (keepWithNext) {
      _held.add((grey, w, h));
      return;
    }
    if (_page == null) _start();
    if (_held.isNotEmpty) {
      final full = bottom - top;
      final held = _held.fold<int>(0, (n, b) => n + b.$3);
      final room = bottom - _y;
      // The headings and the start of what they head (a few lines of it)
      // together, or the headings go over with it.
      final lead = math.min(h, (full * 0.15).round());
      final after = room - held;
      final moves = !empty && (held + lead > room || (h > after && h <= full && after < full * 0.3));
      if (moves) await _turn();
      final waiting = List.of(_held);
      _held.clear();
      for (final (g, hw, hh) in waiting) {
        await _put(g, hw, hh);
      }
    }
    await _put(grey, w, h);
  }

  /// Any headings still held, at the end: on the page as they are.
  Future<void> _release() async {
    if (_held.isEmpty) return;
    if (_page == null) _start();
    final waiting = List.of(_held);
    _held.clear();
    for (final (g, w, h) in waiting) {
      await _put(g, w, h);
    }
  }

  Future<void> _put(Uint8List grey, int w, int h) async {
    final full = bottom - top;
    var from = 0;
    while (from < h) {
      final room = bottom - _y;
      final rest = h - from;
      if (rest <= room) {
        _copy(grey, w, from, h);
        return;
      }
      // Whole on the next page, when it fits there and this one has little
      // left; else as much as fits here, cut between lines. A page with
      // nothing on it yet is never given up for the next: that one would be
      // no roomier.
      if (!empty && rest <= full && room < full * 0.3) {
        await _turn();
        continue;
      }
      if (!empty && room < full * 0.08) {
        await _turn();
        continue;
      }
      final cut = _cutAt(grey, w, from, room);
      _copy(grey, w, from, from + cut);
      from += cut;
      await _turn();
    }
  }

  /// Blank space of [points].
  void gap(double points) {
    if (_page == null) return;
    _y = (_y + (points * _ratio).round()).clamp(top, bottom);
  }
}

/// Fetches, renders and lays out [readings] on letter pages, each reading
/// starting on a page of its own, with its heading at the head of every page
/// and the page's number at the foot. [footnotes] puts each section's notes
/// after it. [progress] hears each section done; [skipped] hears a section
/// that could not be had.
Future<Printout> printReadings(
  BuildContext context,
  Offscreen stage,
  List<PrintReading> readings, {
  required bool footnotes,
  void Function(int done, int total)? progress,
  void Function(String file, Object error)? skipped,
}) async {
  final session = context.read<Session>();
  final settings = context.read<Settings>();
  final pdf = PdfPages();
  final thumbs = <ui.Image>[];
  final width = letterSheet.width - _side * 2;
  final scale = _bodyPoints / (18.5 * settings.fontScale);
  var heading = '';
  var number = 0;

  Future<({Uint8List grey, int w, int h})> shoot(Widget child, {Duration patience = Duration.zero}) async {
    final shot = await stage.capture(child, width: width, pixelRatio: _ratio, patience: patience);
    final w = shot.image.width, h = shot.image.height;
    return (grey: await greyPixels(shot.image), w: w, h: h);
  }

  Future<void> stamp(Uint8List page, int pw, String text, double y, {required bool head}) async {
    final shot = await shoot(
      Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: head ? TextAlign.start : TextAlign.center,
        style: TextStyle(fontFamily: serif, fontFamilyFallback: serifFallback, fontSize: head ? 7.5 : 8, color: inkSoft, letterSpacing: head ? 0.4 : 0),
      ),
    );
    final top = (y * _ratio).round();
    final left = (_side * _ratio).round();
    for (var row = 0; row < shot.h && top + row < page.length ~/ pw; row++) {
      for (var x = 0; x < shot.w && left + x < pw; x++) {
        final v = shot.grey[row * shot.w + x];
        final at = (top + row) * pw + left + x;
        if (v < page[at]) page[at] = v;
      }
    }
  }

  final pager = _Pager((page, w, h) async {
    number++;
    await stamp(page, w, heading, 30, head: true);
    await stamp(page, w, '$number', letterSheet.height - 36, head: false);
    pdf.add(GreyPage(width: w, height: h, pixels: page, pointsWide: letterSheet.width, pointsHigh: letterSheet.height));
    thumbs.add(await _thumbnail(page, w, h));
  });

  final total = readings.fold<int>(0, (n, r) => n + r.sections.length);
  var done = 0;
  for (final reading in readings) {
    await pager.flush();
    heading = reading.heading;
    final style = ReadingStyle(settings, printPaper, hebrewView: reading.hebrewView, scale: scale);
    final em = style.size;
    final title = await shoot(
      Padding(
        padding: EdgeInsets.only(bottom: em),
        child: Text(reading.heading, style: const TextStyle(fontFamily: serif, fontFamilyFallback: serifFallback, fontSize: 16, fontWeight: FontWeight.w700, color: Colors.black, height: 1.25)),
      ),
    );
    await pager.newPage();
    await pager.place(title.grey, title.w, title.h, keepWithNext: true);

    for (final section in reading.sections) {
      SectionDoc doc;
      try {
        final bytes = await session.file(section.file);
        if (!context.mounted) throw StateError('closed');
        doc = await compute(_render, (section.file, utf8.decode(bytes, allowMalformed: true), reading.options));
      } catch (e) {
        skipped?.call(section.file, e);
        progress?.call(++done, total);
        continue;
      }
      if (section.title case final t? when t.isNotEmpty && reading.sections.length > 1) {
        final head = await shoot(
          Padding(
            padding: EdgeInsets.only(top: em * 0.6, bottom: em * 0.3),
            child: Text(t, style: const TextStyle(fontFamily: serif, fontFamilyFallback: serifFallback, fontSize: 11, fontWeight: FontWeight.w700, color: inkSoft, letterSpacing: 0.8)),
          ),
        );
        await pager.place(head.grey, head.w, head.h, keepWithNext: true);
      }
      final actions = BlockActions(onPhrase: (_, _) {}, onReference: (_) {}, onNote: (_) {});
      for (final block in doc.blocks) {
        if (block.isEmpty) continue;
        final figures = _hasFigure(block);
        final shot = await shoot(
          BlockView(block: block, doc: doc, style: style, actions: actions),
          patience: figures ? const Duration(seconds: 3) : Duration.zero,
        );
        if (shot.h == 0) continue;
        // Headings, and the line that introduces a passage ("The Gemara
        // asks:"), stay with what follows them.
        final heading = const {
          BlockKind.chapterTitle,
          BlockKind.sectionTitle,
          BlockKind.subtitle,
          BlockKind.subtitleEn,
          BlockKind.h2Title,
          BlockKind.introduction,
          BlockKind.sectionIntro,
        }.contains(block.kind);
        await pager.place(shot.grey, shot.w, shot.h, keepWithNext: heading);
      }
      if (footnotes && doc.notes.isNotEmpty) {
        final rule = await shoot(
          Padding(
            padding: EdgeInsets.only(top: em * 0.6, bottom: em * 0.5),
            child: Align(alignment: AlignmentDirectional.centerStart, child: Container(width: 120, height: 0.6, color: inkFaint)),
          ),
        );
        await pager.place(rule.grey, rule.w, rule.h, keepWithNext: true);
        for (final note in doc.notes) {
          final shot = await shoot(
            Padding(
              padding: EdgeInsets.only(bottom: em * 0.35),
              child: NoteBody(note: note, style: style, actions: actions, scale: 0.85),
            ),
            patience: note.paragraphs.expand((p) => p).any((r) => r.image != null) ? const Duration(seconds: 3) : Duration.zero,
          );
          if (shot.h > 0) await pager.place(shot.grey, shot.w, shot.h);
        }
      }
      pager.gap(8);
      progress?.call(++done, total);
    }
  }
  await pager.flush();
  return Printout(pdf.build(), thumbs);
}
