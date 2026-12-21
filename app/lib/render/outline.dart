import 'model.dart';

/// One line of a sugya outline.
class OutlineEntry {
  OutlineEntry(this.statement, {this.depth = 0, this.sugyaStart = false});
  final StatementInfo statement;

  /// 1 for an answer set under the question it follows; 0 otherwise.
  final int depth;

  /// The publisher marks a new sugya beginning here.
  final bool sugyaStart;
}

/// A section's statements as an outline: in order, an answer that directly
/// follows a question or an inquiry set in under it, and the publisher's own
/// `new-sugya` marks as the breaks.
///
/// Nothing more is inferred. Which question a later answer answers, or where
/// a sugya turns when the publisher has not said, is a reading of the Gemara;
/// adjacency is the only thing the data itself shows.
List<OutlineEntry> buildOutline(List<StatementInfo> statements) {
  final out = <OutlineEntry>[];
  StatementType? previous;
  for (final st in statements) {
    final answers = st.type == StatementType.answer && (previous == StatementType.question || previous == StatementType.inquiry);
    out.add(OutlineEntry(st, depth: answers ? 1 : 0, sugyaStart: st.newSugya && out.isNotEmpty));
    previous = st.type;
  }
  return out;
}
