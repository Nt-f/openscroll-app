/// Which phrase to show (lit, with its translation over it) while the words
/// are followed one by one.
///
/// It catches at the start of a phrase: the word lit there first may be a
/// step taken too soon, and a reader stopping at a phrase's end is reading
/// its translation. So the phrase before stays until the reader is really in
/// the new one, at its second word, or past it when it has only one.
library;

class SegmentFollow<S extends Object> {
  /// The phrase to show, null until there is one.
  S? shown;

  /// One entered, its second word not reached yet.
  S? _entered;
  int _word = -1;

  /// More words on than this at once is a jump, which the tracker makes only
  /// on good evidence: nothing to wait for. So is any going back.
  static const _stride = 4;

  /// The reader is at [word]; [of] says which phrase a word is in (null for
  /// none: whatever is shown stays). [sure] when the reader said so (a tap).
  S? at(int word, S? Function(int word) of, {bool sure = false}) {
    final from = _word;
    _word = word;
    final s = of(word);
    if (s == null || s == shown) {
      _entered = null;
      return shown;
    }
    final jumped = from < 0 || word < from || word - from > _stride;
    if (sure || jumped || (word > 0 && of(word - 1) == s)) {
      _entered = null;
      return shown = s;
    }
    // On into another before a second word of the last: that one was read.
    if (_entered != null && _entered != s) shown = _entered;
    _entered = s;
    return shown;
  }
}
