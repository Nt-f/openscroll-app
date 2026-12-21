import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/readalong/tracker.dart' show ReadStatus;
import '../../core/save_file.dart';
import '../../core/readalong/words.dart';
import '../../l10n/strings.dart';
import '../../render/model.dart';
import '../../state/read_along.dart';
import '../../state/reader.dart';
import '../theme.dart';
import '../widgets/popover.dart' show rectOf;
import 'read_along_marks.dart';

/// The kinds of block that are read aloud. Titles and headings are left out:
/// the tracker cannot skip a word the reader does not say.
const _readKinds = {BlockKind.paragraph, BlockKind.prayer, BlockKind.parallel, BlockKind.hadran};

class _Loc {
  _Loc(this.section, this.index, this.block, this.word);
  final int section, index;
  final Block block;
  final ReadWord word;
}

/// Read-along in the reader: the words from the top of the screen on, the
/// lit word, the scrolling that keeps it in view, and taps that resync.
class ReadAlongSession extends ChangeNotifier {
  ReadAlongSession(this.reader) {
    engine.addListener(_onEngine);
  }

  final ReaderController reader;
  final engine = ReadAlong();
  final List<_Loc> _locs = [];

  /// The last block taken (section, block index), to read on from.
  (int, int)? _lastBlock;
  bool noText = false;

  /// Asked for, and not stopped since: the bar shows only then (a download
  /// left running after a stop goes on out of sight).
  bool _wanted = false;
  bool get on => _wanted && (engine.phase != ReadAlongPhase.idle || readAlongActive.value);

  List<Block> _readable(Block b) =>
      b.kind == BlockKind.parallel ? b.hebrew.where((x) => x.kind == BlockKind.paragraph || x.kind == BlockKind.prayer).toList() : [b];

  /// Words from row [fromRow] on (or after [_lastBlock]), up to [limit].
  List<_Loc> _collect({int? fromRow, int limit = 400}) {
    final out = <_Loc>[];
    final items = reader.items;
    var row = fromRow ?? 0;
    if (fromRow == null) {
      final last = _lastBlock;
      if (last == null) return out;
      row = items.indexWhere((it) => it.kind == ItemKind.block && it.section == last.$1 && it.index == last.$2);
      if (row < 0) return out;
      row++;
    }
    for (; row < items.length && out.length < limit; row++) {
      final it = items[row];
      if (it.kind != ItemKind.block) continue;
      final doc = reader.docAt(it.section);
      if (doc == null || it.index >= doc.blocks.length) continue;
      final block = doc.blocks[it.index];
      _lastBlock = (it.section, it.index);
      if (!_readKinds.contains(block.kind)) continue;
      for (final b in _readable(block)) {
        for (final w in readWords(readAlongText(b))) {
          out.add(_Loc(it.section, it.index, b, w));
        }
      }
    }
    return out;
  }

  /// Where the reader most likely starts: the first block whose top is on
  /// screen; else the block filling the screen. (A tap on a word moves it.)
  int _firstVisibleRow() {
    final vis = reader.positions.itemPositions.value.where((p) => p.itemTrailingEdge > 0.05 && p.itemLeadingEdge < 0.95).toList()
      ..sort((a, b) => a.index.compareTo(b.index));
    if (vis.isEmpty) return 0;
    final topOnScreen = vis.where((p) => p.itemLeadingEdge >= -0.02).firstOrNull;
    final first = vis.first;
    // a block mostly above the screen is likely read already
    if (topOnScreen != null && first.itemTrailingEdge < 0.5) return topOnScreen.index;
    return first.index;
  }

  Future<void> start() async {
    _wanted = true;
    noText = false;
    _locs.clear();
    _lastBlock = null;
    _locs.addAll(_collect(fromRow: _firstVisibleRow()));
    if (_locs.isEmpty) {
      noText = true;
      notifyListeners();
      return;
    }
    readAlongTap = _onTap;
    notifyListeners();
    await engine.start([for (final l in _locs) l.word.slots], texts: [for (final l in _locs) l.word.text]);
    if (_wanted && engine.active) {
      readAlongActive.value = true;
      _show(engine.word);
    }
    notifyListeners();
  }

  Future<void> stop() async {
    _wanted = false;
    await engine.stop();
    readAlongActive.value = false;
    readAlongMark.value = null;
    readAlongTap = null;
    noText = false;
    notifyListeners();
  }

  void dismissError() {
    _wanted = false;
    engine.phase = ReadAlongPhase.idle;
    engine.error = null;
    noText = false;
    notifyListeners();
  }

  void _onEngine() {
    if (engine.active) _show(engine.word);
    // Near the end of what was taken: take more (sections load as the list scrolls).
    if (engine.active && engine.word > _locs.length - 40) {
      final more = _collect();
      if (more.isNotEmpty) {
        _locs.addAll(more);
        engine.append([for (final l in more) l.word.slots], texts: [for (final l in more) l.word.text]);
      }
    }
    notifyListeners();
  }

  void _show(int i) {
    if (i < 0 || i >= _locs.length) return;
    final l = _locs[i];
    final m = readAlongMark.value;
    if (m != null && identical(m.block, l.block) && m.start == l.word.start) return;
    readAlongMark.value = ReadAlongMark(l.block, l.word.start, l.word.end);
    _follow(l);
  }

  /// Keeps the lit word's block on screen, in the upper part.
  void _follow(_Loc l) {
    final row = reader.items.indexWhere((it) => it.kind == ItemKind.block && it.section == l.section && it.index == l.index);
    if (row < 0) return;
    final pos = reader.positions.itemPositions.value.where((p) => p.index == row).firstOrNull;
    final visible = pos != null && pos.itemLeadingEdge >= 0 && pos.itemLeadingEdge < 0.7;
    final tall = pos != null && pos.itemTrailingEdge - pos.itemLeadingEdge > 0.7;
    if (visible || (tall && pos.itemLeadingEdge < 0.3 && pos.itemTrailingEdge > 0.3)) return;
    if (reader.scroll.isAttached) {
      reader.scroll.scrollTo(index: row, alignment: 0.15, duration: const Duration(milliseconds: 350), curve: Curves.easeInOut);
    }
  }

  void _onTap(Block block, int offset) {
    var best = -1;
    for (var i = 0; i < _locs.length; i++) {
      final l = _locs[i];
      if (!identical(l.block, block)) continue;
      if (best < 0 || (l.word.start <= offset)) best = i;
      if (l.word.end >= offset) break;
    }
    if (best < 0) return;
    engine.resync(best);
    _show(best);
  }

  @override
  void dispose() {
    engine.removeListener(_onEngine);
    if (readAlongTap == _onTap) readAlongTap = null;
    readAlongActive.value = false;
    readAlongMark.value = null;
    engine.dispose();
    super.dispose();
  }
}

/// The bar at the foot of the reader while reading along: where it stands,
/// the engine, and stop.
class ReadAlongBar extends StatelessWidget {
  const ReadAlongBar({super.key, required this.session});
  final ReadAlongSession session;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([session, session.engine]),
      builder: (context, _) {
        final e = session.engine;
        final t = context.t;
        final paper = Paper.of(context);
        if (!session.on && !session.noText) return const SizedBox.shrink();
        Widget? lead;
        String text;
        var closeOnly = false;
        if (session.noText) {
          text = t.readAlongNoText;
          closeOnly = true;
        } else {
          switch (e.phase) {
            case ReadAlongPhase.downloading:
              text = t.readAlongDownloading((e.downloadFraction * 100).round());
              lead = SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2, value: e.downloadFraction > 0 ? e.downloadFraction : null),
              );
            case ReadAlongPhase.preparing:
              text = t.readAlongPreparing;
              lead = const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2));
            case ReadAlongPhase.error:
              text = e.error ?? '';
              lead = Icon(Icons.error_outline, color: paper.accent, size: 20);
              closeOnly = true;
            case ReadAlongPhase.listening:
            case ReadAlongPhase.idle:
              final (color, label) = switch (e.status) {
                ReadStatus.on => (const Color(0xFF2E9D57), t.readAlongFollowing),
                ReadStatus.wait => (const Color(0xFFE0A030), t.readAlongStart),
                ReadStatus.off => (const Color(0xFFD0453A), t.readAlongOffText),
                ReadStatus.pause => (paper.muted, t.readAlongPaused),
              };
              text = label;
              lead = Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              );
          }
        }
        final chip = e.units == null
            ? null
            : ActionChip(
                visualDensity: VisualDensity.compact,
                label: Text('${e.units == 'ane' ? 'ANE' : 'CPU'} ${e.runMs.round()} ms'),
                onPressed: () => _showReport(context, e),
              );
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            child: Material(
              elevation: 4,
              color: paper.bg,
              borderRadius: BorderRadius.circular(14),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                child: Row(
                  children: [
                    ?lead,
                    const SizedBox(width: 10),
                    Expanded(child: Text(text, maxLines: 2, overflow: TextOverflow.ellipsis)),
                    if (chip != null) ...[chip, const SizedBox(width: 6)],
                    if (e.log.isNotEmpty && chip == null && (e.phase == ReadAlongPhase.error || e.phase == ReadAlongPhase.preparing))
                      IconButton(icon: const Icon(Icons.info_outline), tooltip: t.readAlongEngine, onPressed: () => _showReport(context, e)),
                    IconButton(
                      icon: Icon(closeOnly ? Icons.close : Icons.stop_circle_outlined),
                      tooltip: closeOnly ? t.close : t.readAlongStop,
                      onPressed: closeOnly ? session.dismissError : session.stop,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  void _showReport(BuildContext context, ReadAlong e) {
    showDialog<void>(
      context: context,
      // live: the Neural Engine test writes into it as it goes
      builder: (c) => ListenableBuilder(
        listenable: e,
        builder: (c, _) {
          final report = e.report();
          return AlertDialog(
            title: Text(c.t.readAlongEngine),
            content: SingleChildScrollView(
              reverse: e.probing,
              child: SelectableText(report, style: const TextStyle(fontSize: 12, fontFamily: 'monospace')),
            ),
            actionsOverflowDirection: VerticalDirection.up,
            actions: [
              if (e.hasRecording)
                Builder(
                  builder: (b) => TextButton(
                    onPressed: () {
                      final zip = e.recording();
                      if (zip == null) return;
                      final at = DateTime.now().toIso8601String().substring(0, 16).replaceAll(':', '-');
                      saveFile('read-along $at.zip', 'application/zip', zip, origin: rectOf(b));
                    },
                    child: Text(c.t.readAlongShareRecording),
                  ),
                ),
              if (e.aneSkipped != null && !e.probing) TextButton(onPressed: e.retryAne, child: Text(c.t.readAlongRetryAne)),
              // stops listening first: the test and the live model would share the device
              TextButton(
                onPressed: e.probing
                    ? null
                    : () async {
                        if (e.active) await session.stop();
                        await e.probeAne();
                      },
                child: e.probing ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : Text(c.t.readAlongTestAne),
              ),
              TextButton(
                onPressed: () => Clipboard.setData(ClipboardData(text: report)),
                child: Text(c.t.readAlongCopyReport),
              ),
              TextButton(onPressed: () => Navigator.pop(c), child: Text(c.t.close)),
            ],
          );
        },
      ),
    );
  }
}
