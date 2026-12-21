import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/bnh.dart';
import '../../l10n/strings.dart';
import '../../render/model.dart';
import '../../render/tzuras_hadaf.dart';

/// What a screen reader says for a Gemara phrase: its Hebrew, then its
/// English when the elucidation is loaded.
String phraseSemanticsLabel(String hebrew, PhrasePair? pair) {
  final english = pair == null ? '' : pair.translation.map((r) => r.text).join().trim();
  return [hebrew.replaceAll(RegExp(r'\s+'), ' ').trim(), english].where((s) => s.isNotEmpty).join('\n');
}

/// The traditional page's structure for screen readers.
///
/// The page itself is a picture (a PDF) with invisible tap targets over it,
/// none of which says anything; left to Flutter, a screen reader found a
/// page of unlabelled buttons, visited in the order they sit on the sheet —
/// Rashi's lines, then a Gemara line, then Tosafos', as the eye never reads
/// a daf. So the page's own targets are kept out of the tree, and this layer
/// puts in what the page *is*, in the order it is learned:
///
/// 1. the Gemara, phrase by phrase, each a button that opens its popover;
/// 2. the commentaries, a region per commentary named as the page heads it,
///    each comment read by its dibur hamaschil;
/// 3. the margin notes, a region per apparatus;
/// 4. the reader's own highlights, notes and bookmarks.
///
/// Each node sits over the words it stands for, so a finger exploring the
/// page lands on the right one, but the order is set explicitly, not left to
/// geometry. The same filter as the interactive layer applies: a commentary
/// switched off is neither lit nor read out.
///
/// Draws nothing and takes no taps: it is laid over the page in the scene's
/// unscaled coordinates ([sx], [sy] points to pixels).
class DafSemantics extends StatelessWidget {
  const DafSemantics({
    super.key,
    required this.layout,
    required this.pairs,
    required this.filter,
    required this.sx,
    required this.sy,
    this.selected = const {},
    this.marks = const [],
    required this.onPhrase,
    required this.onComment,
    this.onRecord,
  });

  final DafLayout layout;
  final Map<String, PhrasePair> pairs;
  final DafFilter filter;
  final double sx, sy;

  /// The phrases lit now, said as selected.
  final Set<String> selected;
  final List<(BnhRecord, List<PageWord>)> marks;
  final void Function(PagePhrase phrase) onPhrase;
  final void Function(PageComment comment, PagePhrase citing) onComment;
  final void Function(BnhRecord record)? onRecord;

  /// The order of the page's regions, Gemara first.
  static const gemaraOrder = 0.0, commentariesOrder = 1.0, notesOrder = 2.0, marksOrder = 3.0;

  Rect _bounds(List<PageRect> rects) {
    var r = Rect.fromLTRB(rects.first.left, rects.first.top, rects.first.right, rects.first.bottom);
    for (final x in rects.skip(1)) {
      r = r.expandToInclude(Rect.fromLTRB(x.left, x.top, x.right, x.bottom));
    }
    return Rect.fromLTRB(r.left * sx, r.top * sy, r.right * sx, r.bottom * sy);
  }

  Widget _node(List<PageRect> rects, Widget Function(Widget child) wrap) => Positioned.fromRect(rect: _bounds(rects), child: wrap(const SizedBox.expand()));

  /// A region: one node covering the page that holds its members, named.
  Widget _region(String label, double order, List<Widget> members) => Positioned.fill(
    child: Semantics(
      container: true,
      explicitChildNodes: true,
      sortKey: OrdinalSortKey(order),
      label: label,
      child: Stack(children: members),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final phraseById = {for (final p in layout.phrases) p.id: p};

    final gemara = <Widget>[
      for (final (i, p) in layout.phrases.indexed)
        if (p.rects.isNotEmpty)
          _node(
            p.rects,
            (child) => Semantics(
              sortKey: OrdinalSortKey(i.toDouble()),
              button: true,
              selected: selected.contains(p.id),
              textDirection: TextDirection.rtl,
              label: phraseSemanticsLabel(p.text, pairs[p.rid]),
              onTap: () => onPhrase(p),
              child: child,
            ),
          ),
    ];

    // By kind, in the order the file lists them (Rashi, then Tosafos…).
    final byKind = <String, List<PageComment>>{};
    for (final c in layout.comments.values) {
      if (!filter.comment(c.kind) || c.rects.isEmpty) continue;
      byKind.putIfAbsent(c.kind, () => []).add(c);
    }
    final commentaries = <Widget>[
      for (final (k, MapEntry(key: kind, value: comments)) in byKind.entries.indexed)
        _region(commentaryName(kind), k.toDouble(), [
          for (final (i, c) in comments.indexed)
            _node(c.rects, (child) {
              final citing = layout.citedBy[c.id];
              final phrase = citing == null || citing.isEmpty ? null : phraseById[citing.first];
              return Semantics(
                sortKey: OrdinalSortKey(i.toDouble()),
                button: phrase != null,
                textDirection: TextDirection.rtl,
                label: c.startingWords.isEmpty ? commentaryName(kind) : c.startingWords,
                onTap: phrase == null ? null : () => onComment(c, phrase),
                child: child,
              );
            }),
        ]),
    ];

    final byApparatus = <String, List<PageNote>>{};
    for (final n in layout.notes.values) {
      if (!filter.note(n.kind) || n.rects.isEmpty) continue;
      byApparatus.putIfAbsent(n.kind, () => []).add(n);
    }
    final notes = <Widget>[
      for (final (k, MapEntry(key: kind, value: list)) in byApparatus.entries.indexed)
        _region(apparatusName(kind), k.toDouble(), [
          for (final (i, n) in list.indexed)
            _node(
              n.rects,
              (child) => Semantics(
                sortKey: OrdinalSortKey(i.toDouble()),
                textDirection: TextDirection.rtl,
                label: [n.label, n.text].where((s) => s.isNotEmpty).join(' '),
                child: child,
              ),
            ),
        ]),
    ];

    final yours = <Widget>[
      for (final (i, (record, words)) in marks.indexed)
        if (words.isNotEmpty && words.first.rects.isNotEmpty)
          _node(
            [for (final w in words) ...w.rects],
            (child) => Semantics(
              sortKey: OrdinalSortKey(i.toDouble()),
              button: record.kind != BnhKind.highlight && onRecord != null,
              label: [
                switch (record.kind) {
                  BnhKind.highlight => t.highlight,
                  BnhKind.note => t.noteLabel,
                  _ => t.bookmark,
                },
                if (record.kind == BnhKind.note && record.text.isNotEmpty) record.text,
                words.map((w) => w.text).join(' '),
              ].join(': '),
              onTap: record.kind == BnhKind.highlight || onRecord == null ? null : () => onRecord!(record),
              child: child,
            ),
          ),
    ];

    return Stack(
      children: [
        _region(t.gemaraRegion, gemaraOrder, gemara),
        if (commentaries.isNotEmpty) _region(t.dafCommentaries, commentariesOrder, commentaries),
        if (notes.isNotEmpty) _region(t.dafAnnotations, notesOrder, notes),
        if (yours.isNotEmpty) _region(t.yourMarks, marksOrder, yours),
      ],
    );
  }
}

/// Says the page's name when the reader moves to another one.
///
/// Scrolling from one amud into the next changes nothing a screen reader
/// notices on its own: the list just goes on. Sighted readers see the daf
/// change in the header; this tells everyone else, politely, so it does not
/// cut off what is being read.
class PageAnnouncer extends StatefulWidget {
  const PageAnnouncer({super.key, required this.page, required this.label, required this.child});

  /// What identifies the page (its file); the announcement is [label].
  final String page;
  final String label;
  final Widget child;

  @override
  State<PageAnnouncer> createState() => _PageAnnouncerState();
}

class _PageAnnouncerState extends State<PageAnnouncer> {
  @override
  void didUpdateWidget(PageAnnouncer old) {
    super.didUpdateWidget(old);
    if (old.page != widget.page && widget.page.isNotEmpty && widget.label.isNotEmpty) {
      SemanticsService.sendAnnouncement(View.of(context), widget.label, Directionality.of(context));
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
