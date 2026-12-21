import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

import '../../eink/progress.dart';
import '../../l10n/strings.dart';
import '../../render/model.dart';
import '../../render/tzuras_hadaf.dart';
import '../theme.dart';

/// One phrase of the whole amud's elucidation: a Gemara phrase of the Vilna
/// page and the English its `rid` names, the same link the page's tooltip
/// follows.
class AmudEntry {
  AmudEntry(this.phraseId, this.hebrew, this.english);

  /// The Vilna page's phrase, which is what is lit on the page.
  final String phraseId;

  /// The Gemara, as the elucidation quotes it; the printed words when the
  /// English is not loaded (the free Vilna edition, a volume not owned).
  final String hebrew;
  final List<Run> english;
}

/// The amud's phrases in the page's reading order, each with its English.
///
/// One entry per Gemara phrase, so the panel and the page count alike and a
/// position in one is a position in the other. Over the Bavli the Vilna
/// `rid`s are one-to-one with the English phrases (none repeats, none of the
/// English is left unreferenced), so nothing is lost or doubled this way.
List<AmudEntry> amudEntries(DafLayout layout, Map<String, PhrasePair> pairs) => [
  for (final p in layout.phrases)
    AmudEntry(
      p.id,
      switch (pairs[p.rid]?.original) {
        final runs? when runs.isNotEmpty => runs.map((r) => r.text).join().trim(),
        _ => p.text,
      },
      pairs[p.rid]?.translation ?? const [],
    ),
];

/// Keeps the whole-amud panel and the page in step.
///
/// Scrolling the panel lights, on the page, the phrase being read in it (and
/// asks for that phrase to be brought into view); tapping a phrase on the
/// page scrolls the panel to its English. Either side moving the other could
/// loop — the panel scrolled to a tapped phrase passes through every phrase
/// on the way, and each would re-light the page and scroll it again — so
/// while the panel is being moved for the page ([guided]), its positions are
/// not taken as the reader's.
class AmudFollow extends ChangeNotifier {
  /// The amud being followed; null until one is tapped or scrolled to, when
  /// the panel shows the reader's current amud.
  String? file;

  /// The phrase being read in the panel, lit on [file]'s page.
  String? phrase;

  /// A page tap's phrase for the panel to scroll to; [scrollSerial] counts
  /// requests, so tapping the same phrase twice still scrolls.
  String? scrollTarget;
  int scrollSerial = 0;

  /// Counts requests from the panel to bring [phrase] into view on the page.
  int revealSerial = 0;

  bool _guided = false;

  /// Whether the panel is being scrolled for the page, not by the reader.
  bool get guided => _guided;

  /// The reader moved on to [f]: follow it, with nothing yet lit there.
  void show(String? f) {
    if (f == file) return;
    file = f;
    phrase = null;
    _guided = false;
    notifyListeners();
  }

  /// A phrase on [f]'s page tapped: light it and bring its English up.
  void pageTapped(String f, String id) {
    file = f;
    phrase = id;
    scrollTarget = id;
    scrollSerial++;
    _guided = true;
    notifyListeners();
  }

  /// The panel's scroll to a page tap has ended (or could not start).
  void guidedDone() => _guided = false;

  /// An entry in the panel tapped: light its phrase and show it on the page.
  void entryTapped(String f, String id) {
    file = f;
    phrase = id;
    revealSerial++;
    notifyListeners();
  }

  /// The panel was scrolled: the entry now at its top is the one being read.
  void panelScrolled(String f, List<AmudEntry> entries, Iterable<ItemPosition> positions) {
    if (_guided) return;
    final i = leadingIndex(positions);
    if (i == null || i >= entries.length) return;
    final id = entries[i].phraseId;
    if (f == file && id == phrase) return;
    file = f;
    phrase = id;
    revealSerial++;
    notifyListeners();
  }

  /// A page's layout arrived: a panel waiting for its entries can show them.
  void arrived() => notifyListeners();

  /// The entry being read: the first one more than a sliver of which is
  /// still in view at the top (a line's tail scrolled almost away is
  /// finished, and the next is being read).
  static int? leadingIndex(Iterable<ItemPosition> positions, {double sliver = 0.15}) {
    final visible = positions.where((p) => p.itemTrailingEdge > 0 && p.itemLeadingEdge < 1).toList()..sort((a, b) => a.index.compareTo(b.index));
    if (visible.isEmpty) return null;
    return visible.firstWhere((p) => p.itemTrailingEdge > sliver, orElse: () => visible.first).index;
  }
}

/// The whole amud's elucidation, phrase by phrase, built only as it scrolls
/// into view (an amud runs to a hundred phrases and more).
///
/// Beside the page on a wide screen, docked under it on a phone; either way
/// it follows the reader's amud, and it and the page light each other
/// through [follow].
class AmudPanel extends StatefulWidget {
  const AmudPanel({super.key, required this.file, required this.label, required this.entries, required this.follow, required this.onClose});
  final String file, label;

  /// Null while the page's layout is still loading.
  final List<AmudEntry>? entries;
  final AmudFollow follow;
  final VoidCallback onClose;

  @override
  State<AmudPanel> createState() => _AmudPanelState();
}

class _AmudPanelState extends State<AmudPanel> {
  // A list per amud: the list is re-keyed when the panel moves to another
  // one, and a controller cannot be attached to the new list while the old
  // one still holds it, so each gets its own.
  var _scroll = ItemScrollController();
  var _positions = ItemPositionsListener.create();
  int _serialSeen = 0;

  /// Whether the list is moving. Its positions change on layout too (the
  /// panel opening, an entry arriving), which is not the reader reading on.
  bool _moving = false;

  @override
  void initState() {
    super.initState();
    widget.follow.addListener(_onFollow);
    _positions.itemPositions.addListener(_onPositions);
    _startAtLit();
  }

  /// A new list (the panel opened, moved to another amud, or its entries
  /// arrived) is built already at the lit phrase, so a page tap waiting for
  /// it is answered without a scroll, and nothing is left [AmudFollow.guided].
  void _startAtLit() {
    _serialSeen = widget.follow.scrollSerial;
    widget.follow.guidedDone();
  }

  /// Read after layout, not from the scroll notification: during a drag the
  /// notification comes before the frame lays the list out, when the
  /// positions are still the last frame's, and a short drag was missed.
  void _onPositions() {
    final entries = widget.entries;
    if (_moving && entries != null) widget.follow.panelScrolled(widget.file, entries, _positions.itemPositions.value);
  }

  @override
  void didUpdateWidget(AmudPanel old) {
    super.didUpdateWidget(old);
    if (old.follow != widget.follow) {
      old.follow.removeListener(_onFollow);
      widget.follow.addListener(_onFollow);
    }
    if (old.file != widget.file) {
      _positions.itemPositions.removeListener(_onPositions);
      _scroll = ItemScrollController();
      _positions = ItemPositionsListener.create()..itemPositions.addListener(_onPositions);
      _moving = false;
      _startAtLit();
    } else if (old.entries == null && widget.entries != null) {
      _startAtLit();
    }
  }

  @override
  void dispose() {
    widget.follow.removeListener(_onFollow);
    _positions.itemPositions.removeListener(_onPositions);
    // A scroll cut short by closing must not leave the page deaf to the
    // next panel.
    widget.follow.guidedDone();
    super.dispose();
  }

  void _onFollow() {
    final follow = widget.follow;
    // A tap on another amud's page is left for the panel that will show it
    // (this one, rebuilt for that amud: see [didUpdateWidget]).
    if (follow.scrollSerial != _serialSeen && follow.file == widget.file && widget.entries != null) {
      _serialSeen = follow.scrollSerial;
      final i = widget.entries!.indexWhere((e) => e.phraseId == follow.scrollTarget);
      if (i < 0 || !_scroll.isAttached) {
        follow.guidedDone();
      } else {
        _scroll.scrollTo(index: i, alignment: 0.05, duration: const Duration(milliseconds: 280), curve: Curves.easeOutCubic).whenComplete(follow.guidedDone);
      }
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    final entries = widget.entries;
    final lit = widget.follow.file == widget.file ? widget.follow.phrase : null;
    final Widget body;
    if (entries == null) {
      body = const Center(child: SizedBox(width: 22, height: 22, child: Busy(strokeWidth: 2)));
    } else if (entries.every((e) => e.english.isEmpty)) {
      body = Padding(
        padding: const EdgeInsets.all(20),
        child: Text(context.t.amudNoTranslation, style: TextStyle(color: paper.muted)),
      );
    } else {
      body = NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (n is ScrollStartNotification || n is ScrollUpdateNotification) _moving = true;
          // The last move's positions arrive with the next frame.
          if (n is ScrollEndNotification) WidgetsBinding.instance.addPostFrameCallback((_) => _moving = false);
          return false;
        },
        child: ScrollablePositionedList.builder(
          key: ValueKey(widget.file),
          itemScrollController: _scroll,
          // Used only as the list is made: see [_startAtLit].
          initialScrollIndex: lit == null ? 0 : math.max(0, entries.indexWhere((e) => e.phraseId == lit)),
          initialAlignment: lit == null ? 0 : 0.05,
          itemPositionsListener: _positions,
          itemCount: entries.length,
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 40),
          itemBuilder: (context, i) => _AmudEntryView(
            entry: entries[i],
            lit: entries[i].phraseId == lit,
            onTap: () => widget.follow.entryTapped(widget.file, entries[i].phraseId),
          ),
        ),
      );
    }
    return ColoredBox(
      color: paper.bgSoft,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 4, 0),
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      context.t.amudPanelTitle(widget.label),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, letterSpacing: 0.3, color: paper.muted),
                    ),
                  ),
                ),
                IconButton(tooltip: context.t.close, onPressed: widget.onClose, icon: const Icon(Icons.close, size: 20)),
              ],
            ),
          ),
          Expanded(child: body),
        ],
      ),
    );
  }
}

class _AmudEntryView extends StatelessWidget {
  const _AmudEntryView({required this.entry, required this.lit, required this.onTap});
  final AmudEntry entry;
  final bool lit;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final paper = Paper.of(context);
    return Semantics(
      button: true,
      selected: lit,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          margin: const EdgeInsets.symmetric(vertical: 2),
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 9),
          decoration: BoxDecoration(
            color: lit ? paper.highlight.withValues(alpha: 0.22) : null,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (entry.hebrew.isNotEmpty)
                Text(
                  entry.hebrew,
                  textDirection: TextDirection.rtl,
                  style: TextStyle(fontFamily: hebrewSerif, fontFamilyFallback: serifFallback, fontSize: 16.5, height: 1.35, color: paper.muted),
                ),
              if (entry.english.isNotEmpty) ...[
                const SizedBox(height: 3),
                Text.rich(
                  TextSpan(children: [
                    for (final r in entry.english) TextSpan(text: r.text, style: r.style & RunStyle.italic != 0 ? const TextStyle(fontStyle: FontStyle.italic) : null),
                  ]),
                  textDirection: TextDirection.ltr,
                  style: TextStyle(fontFamily: serif, fontFamilyFallback: serifFallback, fontSize: 15, height: 1.4, color: paper.fg),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
