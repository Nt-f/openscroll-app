import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

import '../../eink/eink.dart';
import '../../eink/eink_theme.dart';
import '../../core/daily_learning.dart' show dafOf;
import '../../state/reader.dart';
import '../theme.dart';
import '../../l10n/strings.dart';

/// How far through the day's reading the page is: from where the reading
/// opened to the end of its last file, as the share of those rows that has
/// passed the bottom of the screen. [finished] once the end is on screen.
({double ratio, bool finished})? readingProgress(ReaderController reader, String start) {
  final learning = reader.learning;
  if (learning == null) return null;
  return spanProgress(reader, start, learning.until);
}

/// How far through the files from [start] to [until] the page is, as
/// [readingProgress] measures it.
({double ratio, bool finished})? spanProgress(ReaderController reader, String start, String until) {
  final s0 = reader.files.indexOf(start);
  var s1 = reader.files.indexOf(until);
  if (s0 < 0) return null;
  if (s1 < s0) s1 = s0;
  final finished = reader.sectionEndVisible(until);
  if (finished) return (ratio: 1.0, finished: true);

  final items = reader.items;
  var first = -1, last = -1;
  for (var i = 0; i < items.length; i++) {
    final s = items[i].section;
    if (s == s0 && first < 0) first = i;
    if (s == s1) last = i;
  }
  final shown = reader.positions.itemPositions.value;
  if (shown.isEmpty) return (ratio: 0.0, finished: false);
  // The lowest row with any of itself on screen, and how much of it is.
  final bottom = shown.reduce((a, b) => a.itemLeadingEdge < 1 && a.index > b.index ? a : (b.itemLeadingEdge < 1 ? b : a));
  final span = bottom.itemTrailingEdge - bottom.itemLeadingEdge;
  final within = span <= 0 ? 1.0 : ((1 - bottom.itemLeadingEdge) / span).clamp(0.0, 1.0);

  if (first < 0 || last < 0) {
    // The end is not loaded yet: count sections instead of rows.
    final current = items.isEmpty || bottom.index >= items.length ? s0 : items[bottom.index].section;
    final ratio = ((current - s0) + within) / (s1 - s0 + 1);
    return (ratio: ratio.clamp(0.0, 0.99), finished: false);
  }
  // Scrolled clear past the reading's last row: done, even if the end went
  // by between two frames.
  if (bottom.index > last && shown.every((p) => p.index > last || p.itemTrailingEdge <= 0)) return (ratio: 1.0, finished: true);
  final ratio = ((bottom.index - first) + within) / (last - first + 1);
  return (ratio: ratio.clamp(0.0, 0.99), finished: false);
}

/// The daily-learning strip under the top bar, ported from the web reader's
/// `YomiProgress.svelte`: a thin track filling as the reading goes by, the
/// program and reference, a percentage, and a flag that goes up at the end.
class ReadingBar extends StatefulWidget {
  const ReadingBar({super.key, required this.reader, this.onFinished});
  final ReaderController reader;

  /// Called once, the first time the reading is finished after having been
  /// seen unfinished — so a page that opens already scrolled to its end, or
  /// whose layout settles past it while loading, does not count.
  final VoidCallback? onFinished;

  @override
  State<ReadingBar> createState() => _ReadingBarState();
}

class _ReadingBarState extends State<ReadingBar> with SingleTickerProviderStateMixin {
  String? _start;
  double _ratio = 0;
  bool _finished = false;
  bool _hidden = false;
  bool _seenUnfinished = false;
  bool _reported = false;
  ItemPositionsListener? _attached;
  late final AnimationController _wave = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void initState() {
    super.initState();
    widget.reader.addListener(_measure);
    _measure();
  }

  @override
  void dispose() {
    widget.reader.removeListener(_measure);
    _attached?.itemPositions.removeListener(_measure);
    _wave.dispose();
    super.dispose();
  }

  void _measure() {
    final reader = widget.reader;
    if (!identical(_attached, reader.positions)) {
      _attached?.itemPositions.removeListener(_measure);
      _attached = reader.positions..itemPositions.addListener(_measure);
    }
    if (!reader.ready || reader.currentFile.isEmpty) return;
    // The reading opens at its first line; that file is where it starts
    // (unless it was taken up on the way, when its first file is known).
    _start ??= reader.learning?.start ?? reader.currentFile;
    final measured = readingProgress(reader, _start!);
    if (measured == null || !mounted) return;
    if (!measured.finished) _seenUnfinished = true;
    // Once finished, it stays finished: scrolling back up to reread does not
    // take the flag down.
    final finished = _finished || (measured.finished && _seenUnfinished);
    final ratio = finished ? 1.0 : measured.ratio;
    if (finished && !_finished && !MediaQuery.disableAnimationsOf(context)) _wave.repeat(count: 2);
    if (finished && !_reported) {
      _reported = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => widget.onFinished?.call());
    }
    if (ratio != _ratio || finished != _finished) {
      setState(() {
        _ratio = ratio;
        _finished = finished;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final learning = widget.reader.learning;
    if (learning == null || _hidden) return const SizedBox.shrink();
    final paper = Paper.of(context);
    final width = MediaQuery.sizeOf(context).width;
    // One number sizes the strip: a hairline on a phone would vanish on a desktop.
    final scale = width >= 1280 ? 1.6 : (width >= 768 ? 1.35 : 1.0);
    final colon = learning.label.indexOf(':');
    final program = context.t.program(learning.calendar, colon < 0 ? learning.label : learning.label.substring(0, colon).trim());
    final reference = colon < 0 ? '' : learning.label.substring(colon + 1).trim();
    final muted = TextStyle(color: paper.muted, fontSize: 11.2 * scale);

    return Semantics(
      liveRegion: true,
      label: context.t.readingSemantics(program, reference, (_ratio * 100).round(), _finished),
      child: Container(
        decoration: BoxDecoration(color: paper.panel, border: Border(bottom: BorderSide(color: paper.border))),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: 3 * scale,
              child: Stack(
                children: [
                  Positioned.fill(child: ColoredBox(color: einkOr(const Color(0xFFBBBBBB), paper.border))),
                  AnimatedFractionallySizedBox(
                    duration: Eink.duration(context, const Duration(milliseconds: 120)),
                    widthFactor: _ratio,
                    heightFactor: 1,
                    alignment: AlignmentDirectional.centerStart,
                    child: DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(colors: [paper.accent, paper.accent2]))),
                  ),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsetsDirectional.fromSTEB(10, 3 * scale, 4, 4 * scale),
              child: ExcludeSemantics(
                child: Row(
                  children: [
                    Text(program.toUpperCase(), style: muted.copyWith(letterSpacing: 0.9)),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(reference, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.2 * scale, fontWeight: FontWeight.w600, color: paper.fg)),
                    ),
                    Text('${(_ratio * 100).round()}%', style: muted.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
                    const SizedBox(width: 6),
                    // The finish line: the flag goes up once the reading is done.
                    AnimatedScale(
                      scale: _finished ? 1.15 : 1,
                      duration: Eink.duration(context, const Duration(milliseconds: 260)),
                      child: AnimatedBuilder(
                        animation: _wave,
                        builder: (context, child) => Transform(
                          alignment: Alignment.topLeft,
                          transform: Matrix4.skewY(sin(_wave.value * 2 * pi) * 0.12),
                          child: child,
                        ),
                        child: Icon(_finished ? Icons.flag : Icons.outlined_flag, size: 14 * scale, color: _finished ? paper.accent : paper.muted),
                      ),
                    ),
                    IconButton(
                      tooltip: context.t.stopTracking,
                      visualDensity: VisualDensity.compact,
                      iconSize: 13 * scale,
                      color: paper.muted,
                      onPressed: () => setState(() => _hidden = true),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The daf being read: its sides' files, in order, and its number; null
/// outside a daf of the Talmud.
({int daf, List<String> files})? currentDaf(ReaderController reader) {
  final file = reader.currentFile;
  final entry = reader.entryByFile[file];
  final daf = entry == null ? null : dafOf(entry);
  if (daf == null) return null;
  final sku = reader.skuByFile[file];
  bool side(String f) {
    final e = reader.entryByFile[f];
    return reader.skuByFile[f] == sku && e != null && dafOf(e) == daf;
  }

  final files = reader.files.where(side).toList();
  return files.isEmpty ? null : (daf: daf, files: files);
}

/// A slim track for the daf on screen, when no daily reading is being
/// followed: how far through this daf (both its amudim) the page is. When
/// the daf is the day's own, the reader takes it up as the day's reading and
/// the full [ReadingBar] replaces this.
class DafBar extends StatefulWidget {
  const DafBar({super.key, required this.reader});
  final ReaderController reader;

  @override
  State<DafBar> createState() => _DafBarState();
}

class _DafBarState extends State<DafBar> {
  ({int daf, List<String> files})? _daf;
  double _ratio = 0;
  ItemPositionsListener? _attached;

  @override
  void initState() {
    super.initState();
    widget.reader.addListener(_measure);
    _measure();
  }

  @override
  void dispose() {
    widget.reader.removeListener(_measure);
    _attached?.itemPositions.removeListener(_measure);
    super.dispose();
  }

  void _measure() {
    final reader = widget.reader;
    if (!identical(_attached, reader.positions)) {
      _attached?.itemPositions.removeListener(_measure);
      _attached = reader.positions..itemPositions.addListener(_measure);
    }
    if (!mounted || !reader.ready) return;
    final daf = currentDaf(reader);
    final measured = daf == null ? null : spanProgress(reader, daf.files.first, daf.files.last);
    final ratio = measured == null ? 0.0 : (measured.finished ? 1.0 : measured.ratio);
    if (daf?.daf != _daf?.daf || ratio != _ratio || (daf == null) != (_daf == null)) {
      setState(() {
        _daf = daf;
        _ratio = ratio;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final daf = _daf;
    if (daf == null) return const SizedBox.shrink();
    final paper = Paper.of(context);
    final width = MediaQuery.sizeOf(context).width;
    final height = width >= 1280 ? 3.0 : (width >= 768 ? 2.5 : 2.0);
    final label = '${widget.reader.title} ${daf.daf}';
    return Semantics(
      label: context.t.dafSemantics(label, (_ratio * 100).round()),
      child: SizedBox(
        height: height,
        child: Stack(
          children: [
            Positioned.fill(child: ColoredBox(color: einkOr(const Color(0xFFDDDDDD), paper.border.withValues(alpha: 0.6)))),
            AnimatedFractionallySizedBox(
              duration: Eink.duration(context, const Duration(milliseconds: 120)),
              widthFactor: _ratio,
              heightFactor: 1,
              alignment: AlignmentDirectional.centerStart,
              child: ColoredBox(color: einkOr(const Color(0xFF555555), paper.accent.withValues(alpha: 0.7))),
            ),
          ],
        ),
      ),
    );
  }
}
