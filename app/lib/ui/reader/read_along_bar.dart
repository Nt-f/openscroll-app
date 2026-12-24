import 'dart:async' show unawaited;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/readalong/tracker.dart' show ReadStatus, TrackerParams;
import '../../core/save_file.dart';
import '../../core/readalong/daf_words.dart';
import '../../core/readalong/segment_follow.dart';
import '../../core/readalong/words.dart';
import '../../eink/eink.dart';
import '../../l10n/strings.dart';
import '../../render/model.dart';
import '../../state/read_along.dart';
import '../../state/reader.dart';
import '../theme.dart';
import '../widgets/popover.dart' show rectOf;
import 'page_views.dart' show DafSteps;
import 'read_along_marks.dart';

/// The kinds of block that are read aloud. Titles and headings are left out:
/// the tracker cannot skip a word the reader does not say.
const _readKinds = {BlockKind.paragraph, BlockKind.prayer, BlockKind.parallel, BlockKind.hadran};

class _Loc {
  _Loc(this.section, this.index, Block this.block, this.word, this.phrase) : spoken = null;
  _Loc.daf(this.section, DafSpoken this.spoken)
      : index = 0,
        block = null,
        phrase = spoken.phrase,
        word = spoken.word;
  final int section, index;

  /// The block it is in, in the text; the printed word on a traditional page.
  final Block? block;
  final DafSpoken? spoken;
  final ReadWord word;

  /// The phrase it is in: the printed page's own, or the text's.
  final String? phrase;
}

/// Read-along in the reader: the words from the top of the screen on, the
/// lit word, the scrolling that keeps it in view, and taps that resync. In
/// the text and on the traditional pages alike; those are printed without
/// vowels, and are listened for as the elucidation vowels them
/// (core/readalong/daf_words.dart).
class ReadAlongSession extends ChangeNotifier {
  /// [daf] is the reader's traditional pages, and [viewport] where the text
  /// is on screen.
  ReadAlongSession(this.reader, {this.daf, this.viewport, this.onPhrase, ReadAlong? engine}) : engine = engine ?? makeEngine() {
    this.engine.addListener(_onEngine);
    reader.addListener(_onReader);
    _text = reader.textSerial;
  }

  @visibleForTesting
  static ReadAlong Function() makeEngine = ReadAlong.new;

  final ReaderController reader;
  final DafSteps? daf;
  final Rect? Function()? viewport;

  /// Told as the reader comes into each phrase, to select it, so that its
  /// translation goes along with the reading: the file it is in, its id, and
  /// whether that is a traditional page's.
  final void Function(String file, String phrase, {required bool onDaf})? onPhrase;
  var _phrases = SegmentFollow<(int, String)>();
  final ReadAlong engine;
  final List<_Loc> _locs = [];

  /// The last block taken (section, block index), to read on from.
  (int, int)? _lastBlock;
  bool noText = false;

  /// Asked for, and not stopped since: the bar shows only then (a download
  /// left running after a stop goes on out of sight).
  bool _wanted = false;
  bool get on => _wanted && (engine.phase != ReadAlongPhase.idle || readAlongActive.value);
  bool _disposed = false;

  /// Bumped by each start: one still waiting for its page gives way.
  int _starts = 0;

  List<Block> _readable(Block b) =>
      b.kind == BlockKind.parallel ? b.hebrew.where((x) => x.kind == BlockKind.paragraph || x.kind == BlockKind.prayer).toList() : [b];

  static bool _isText(ReaderItem it) => it.kind == ItemKind.block || it.kind == ItemKind.daf;

  /// The words read aloud in the row [it]; null for a traditional page not
  /// open yet.
  List<_Loc>? _wordsOf(ReaderItem it) {
    if (it.kind == ItemKind.daf) {
      final page = daf?.pages[reader.files[it.section]];
      return page == null ? null : [for (final w in page.spoken) _Loc.daf(it.section, w)];
    }
    final doc = it.kind == ItemKind.block ? reader.docAt(it.section) : null;
    if (doc == null || it.index >= doc.blocks.length || !_readKinds.contains(doc.blocks[it.index].kind)) return const [];
    return [
      for (final b in _readable(doc.blocks[it.index]))
        for (final w in readWords(readAlongText(b))) _Loc(it.section, it.index, b, w, _phraseAt(b, w.start)),
    ];
  }

  static String? _phraseAt(Block b, int offset) {
    var at = 0;
    for (final r in b.runs) {
      at += r.isWidget ? 1 : r.text.length;
      if (offset < at) return r.phraseId;
    }
    return null;
  }

  /// The words before row [row], as many rows of them as it takes for a
  /// reader who begins there to be followed back as far as one is anywhere.
  List<_Loc> _before(int row) {
    var out = <_Loc>[];
    for (var r = row - 1; r >= 0 && out.length < const TrackerParams.app().back; r--) {
      final words = _wordsOf(reader.items[r]);
      if (words == null || reader.items[r].kind == ItemKind.loading) break;
      out = [...words, ...out];
    }
    return out;
  }

  /// Words from row [fromRow] on (or after [_lastBlock]), up to [limit].
  List<_Loc> _collect({int? fromRow, int limit = 400}) {
    final out = <_Loc>[];
    final items = reader.items;
    var row = fromRow ?? 0;
    if (fromRow == null) {
      final last = _lastBlock;
      if (last == null) return out;
      row = items.indexWhere((it) => _isText(it) && it.section == last.$1 && it.index == last.$2);
      if (row < 0) return out;
      row++;
    }
    for (; row < items.length && out.length < limit; row++) {
      final it = items[row];
      if (!_isText(it)) continue;
      final words = _wordsOf(it);
      // Not open yet: gone on with once it is, never passed over.
      if (words == null) break;
      _lastBlock = (it.section, it.index);
      out.addAll(words);
    }
    return out;
  }

  /// Where the reader most likely starts: the first block whose top is on
  /// screen; else the block filling the screen. (A tap on a word moves it.)
  int _firstVisibleRow() {
    final items = reader.items;
    final vis = reader.positions.itemPositions.value.where((p) => p.itemTrailingEdge > 0.05 && p.itemLeadingEdge < 0.95 && p.index < items.length).toList()
      ..sort((a, b) => a.index.compareTo(b.index));
    if (vis.isEmpty) return 0;
    // On traditional pages, the one the zoomed page shows, or the first with
    // more than its foot on screen.
    final zoomed = daf?.viewing;
    if (zoomed != null) {
      final row = items.indexWhere((it) => it.kind == ItemKind.daf && reader.files[it.section] == zoomed);
      if (row >= 0) return row;
    }
    for (final p in vis) {
      if (items[p.index].kind == ItemKind.daf && p.itemTrailingEdge > 0.25) return p.index;
      if (items[p.index].kind == ItemKind.block) break;
    }
    final topOnScreen = vis.where((p) => p.itemLeadingEdge >= -0.02).firstOrNull;
    final first = vis.first;
    // a block mostly above the screen is likely read already
    if (topOnScreen != null && first.itemTrailingEdge < 0.5) return topOnScreen.index;
    return first.index;
  }

  /// Which of the words taken to begin at: on a traditional page, the phrase
  /// selected, or the first word on screen. The first [lead] are only what
  /// comes before.
  int _firstWord(int lead) {
    final first = _locs[lead];
    final pages = daf;
    if (first.spoken == null || pages == null) {
      // In the text, the phrase selected, when it is about here.
      final i = reader.selectedPhrase == null ? -1 : _locs.indexWhere((l) => l.section == reader.selectedSection && l.phrase == reader.selectedPhrase);
      return i >= lead && i < lead + 150 ? i : lead;
    }
    final file = reader.files[first.section];
    if (pages.file == file && pages.phrase != null) {
      final i = _locs.indexWhere((l) => l.section == first.section && l.spoken?.phrase == pages.phrase);
      if (i >= 0) return i;
    }
    final view = viewport?.call();
    final at = pages.pages[file]?.wordRect;
    if (view == null || at == null) return lead;
    final i = _locs.indexWhere((l) {
      if (l.section != first.section || l.spoken == null) return false;
      final r = at(l.spoken!);
      return r != null && r.top >= view.top && r.center.dx >= view.left && r.center.dx <= view.right;
    });
    return i < 0 ? lead : i;
  }

  Future<void> start() async {
    final serial = ++_starts;
    _wanted = true;
    noText = false;
    notifyListeners();
    if (!await _pageOpen(serial)) return;
    await _begin(serial, _firstVisibleRow());
  }

  /// Waits (briefly) for the traditional page on screen to be open.
  Future<bool> _pageOpen(int serial) async {
    for (var i = 0; i < 100; i++) {
      if (_disposed || !_wanted || serial != _starts) return false;
      if (reader.ready && !reader.landing && reader.items.isNotEmpty) {
        final item = reader.items[_firstVisibleRow()];
        if (item.kind != ItemKind.loading && (item.kind != ItemKind.daf || (daf?.pages.containsKey(reader.files[item.section]) ?? false))) return true;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return true;
  }

  /// Listens from row [row]: from the word [from] picks, or where the reader
  /// most likely starts.
  Future<void> _begin(int serial, int row, {int Function()? from}) async {
    _locs.clear();
    _phrases = SegmentFollow();
    _lastBlock = null;
    _text = reader.textSerial;
    _locs.addAll(_collect(fromRow: row));
    if (_locs.isEmpty) {
      noText = true;
      await engine.stop();
      readAlongActive.value = false;
      readAlongMark.value = null;
      readAlongDafMark.value = null;
      notifyListeners();
      return;
    }
    final before = _before(row);
    _locs.insertAll(0, before);
    readAlongTap = _onTap;
    readAlongDafTap = _onDafTap;
    notifyListeners();
    final asked = from?.call() ?? -1;
    final first = asked < 0 ? _firstWord(before.length) : asked;
    await engine.start([for (final l in _locs) l.word.slots], from: first, texts: [for (final l in _locs) l.word.text]);
    if (_disposed || serial != _starts) return;
    if (_wanted && engine.active) {
      readAlongActive.value = true;
      _show(engine.word);
    }
    notifyListeners();
  }

  /// The words taken are gone when the text is rendered again or the view is
  /// changed: listening goes on, from where the reader now is.
  int _text = 0;
  void _onReader() {
    if (!_wanted || _text == reader.textSerial || !readAlongActive.value) return;
    _text = reader.textSerial;
    readAlongMark.value = null;
    readAlongDafMark.value = null;
    unawaited(start());
  }

  Future<void> stop() async {
    _wanted = false;
    _starts++;
    await engine.stop();
    readAlongActive.value = false;
    readAlongMark.value = null;
    readAlongDafMark.value = null;
    readAlongTap = null;
    readAlongDafTap = null;
    noText = false;
    notifyListeners();
  }

  void dismissError() {
    _wanted = false;
    _starts++;
    engine.phase = ReadAlongPhase.idle;
    engine.error = null;
    noText = false;
    notifyListeners();
  }

  void _onEngine() {
    // The words are being taken afresh (see [_onReader]): the engine still
    // counts in the old ones.
    if (engine.active && _text == reader.textSerial) {
      _show(engine.word);
      // Near the end of what was taken: take more (sections load as the list
      // scrolls).
      if (engine.word > _locs.length - 40) {
        final more = _collect();
        if (more.isNotEmpty) {
          _locs.addAll(more);
          engine.append([for (final l in more) l.word.slots], texts: [for (final l in more) l.word.text]);
        }
      }
    }
    notifyListeners();
  }

  /// [asked] when the reader put it there.
  void _show(int i, {bool asked = false}) {
    if (i < 0 || i >= _locs.length) return;
    final l = _locs[i];
    final was = _phrases.shown;
    final phrase = _phrases.at(i, (w) => switch (_locs[w]) { _Loc(phrase: final p?, :final section) => (section, p), _ => null }, sure: asked);
    if (phrase != null && phrase != was) {
      // Its page's, or the text's: the word lit may be in the next section.
      onPhrase?.call(reader.files[phrase.$1], phrase.$2, onDaf: l.spoken != null);
    }
    if (l.spoken case final spoken?) {
      final file = reader.files[l.section];
      final m = readAlongDafMark.value;
      if (m != null && m.file == file && identical(m.word, spoken)) return;
      readAlongMark.value = null;
      readAlongDafMark.value = ReadAlongDafMark(file, spoken);
      _followOnDaf(l.section, file, spoken);
      return;
    }
    final m = readAlongMark.value;
    if (m != null && identical(m.block, l.block) && m.start == l.word.start) return;
    readAlongDafMark.value = null;
    readAlongMark.value = ReadAlongMark(l.block!, l.word.start, l.word.end);
    _follow(l);
  }

  bool _gliding = false;

  /// Keeps the lit word on screen: the zoomed page panned to it (or on to
  /// the next amud with it), the list scrolled by as much as it takes.
  void _followOnDaf(int section, String file, DafSpoken word) {
    final pages = daf;
    if (pages == null || reader.userScrolling) return;
    final page = pages.pages[file];
    if (pages.viewing == file) {
      page?.revealWord?.call(word);
      return;
    }
    if (pages.viewing != null) {
      pages.carryTo(file, phrase: word.phrase);
      unawaited(reader.moveTo(file));
      return;
    }
    if (_gliding) return;
    final view = viewport?.call();
    final rect = page?.wordRect?.call(word);
    if (rect == null || view == null) {
      final row = reader.items.indexWhere((it) => it.kind == ItemKind.daf && it.section == section);
      if (row >= 0 && page == null) reader.glideToRow(row, 0, duration: const Duration(milliseconds: 350));
      return;
    }
    if (rect.top >= view.top + 8 && rect.bottom <= view.top + view.height * 0.72) return;
    final by = rect.top - (view.top + view.height * 0.25);
    if (Eink.enabled) return;
    _gliding = true;
    reader.offsets.animateScroll(offset: by, duration: const Duration(milliseconds: 400), curve: Curves.easeInOut).whenComplete(() => _gliding = false);
  }

  /// Keeps the lit word's block on screen, in the upper part.
  void _follow(_Loc l) {
    final row = reader.items.indexWhere((it) => it.kind == ItemKind.block && it.section == l.section && it.index == l.index);
    if (row < 0) return;
    final pos = reader.positions.itemPositions.value.where((p) => p.index == row).firstOrNull;
    final visible = pos != null && pos.itemLeadingEdge >= 0 && pos.itemLeadingEdge < 0.7;
    final tall = pos != null && pos.itemTrailingEdge - pos.itemLeadingEdge > 0.7;
    if (visible || (tall && pos.itemLeadingEdge < 0.3 && pos.itemTrailingEdge > 0.3)) return;
    reader.glideToRow(row, 0.15, duration: const Duration(milliseconds: 350), curve: Curves.easeInOut);
  }

  void _onTap(Block block, int offset) {
    int find() {
      var best = -1;
      for (var i = 0; i < _locs.length; i++) {
        final l = _locs[i];
        if (!identical(l.block, block)) continue;
        if (best < 0 || (l.word.start <= offset)) best = i;
        if (l.word.end >= offset) break;
      }
      return best;
    }

    final row = reader.items.indexWhere((it) {
      if (it.kind != ItemKind.block) return false;
      final b = reader.docAt(it.section)?.blocks[it.index];
      return b != null && (identical(b, block) || b.hebrew.any((x) => identical(x, block)));
    });
    _moveTo(find, row);
  }

  void _onDafTap(String file, String phrase, String? word) {
    final section = reader.files.indexOf(file);
    int find() {
      bool here(_Loc l) => l.section == section && l.spoken?.phrase == phrase;
      final exact = word == null ? -1 : _locs.indexWhere((l) => here(l) && l.spoken!.words.contains(word));
      return exact >= 0 ? exact : _locs.indexWhere(here);
    }

    _moveTo(find, reader.items.indexWhere((it) => it.kind == ItemKind.daf && it.section == section));
  }

  /// Moves the reading to the word [find] finds; one before all those taken,
  /// or well after them, by taking them afresh from its row on.
  void _moveTo(int Function() find, int row) {
    final i = find();
    if (i >= 0) {
      engine.resync(i);
      _show(i, asked: true);
    } else if (row >= 0) {
      unawaited(_begin(++_starts, row, from: find));
    }
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    engine.removeListener(_onEngine);
    reader.removeListener(_onReader);
    if (readAlongTap == _onTap) readAlongTap = null;
    if (readAlongDafTap == _onDafTap) readAlongDafTap = null;
    readAlongActive.value = false;
    readAlongMark.value = null;
    readAlongDafMark.value = null;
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
      // live: loading the Neural Engine writes into it as it goes
      builder: (c) => ListenableBuilder(
        listenable: e,
        builder: (c, _) {
          final report = e.report();
          return AlertDialog(
            title: Text(c.t.readAlongEngine),
            content: SingleChildScrollView(
              reverse: e.aneBusy,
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
              // the CPU goes on listening meanwhile
              if (e.units != null)
                TextButton(
                  onPressed: e.aneBusy ? null : (e.units == 'ane' ? e.dropAne : e.tryAne),
                  child: e.aneBusy
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : Text(e.units == 'ane' ? c.t.readAlongUseCpu : c.t.readAlongUseAne),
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
