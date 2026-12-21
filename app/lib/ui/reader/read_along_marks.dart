import 'package:flutter/foundation.dart';

import '../../render/model.dart';

/// The word read-along has lit: a character range of a block's text, in the
/// block's own coordinates (its runs' text one after another, a widget run
/// counting as one character; badges not counted).
@immutable
class ReadAlongMark {
  const ReadAlongMark(this.block, this.start, this.end);
  final Block block;
  final int start, end;

  /// Whether this mark is drawn by the view of [b] (itself, or a side of a
  /// parallel pair that [b] draws).
  bool concerns(Block b) => identical(block, b) || b.hebrew.any((x) => identical(x, block)) || b.english.any((x) => identical(x, block));
}

/// The lit word, null while read-along is off. One reader reads along at a
/// time, so one notifier serves every block view.
final readAlongMark = ValueNotifier<ReadAlongMark?>(null);

/// Read-along is listening: a tap on a word moves it there (and taps do not
/// select phrases meanwhile).
final readAlongActive = ValueNotifier<bool>(false);

/// Called with the block and the character offset (block coordinates) of a
/// tap while [readAlongActive].
void Function(Block block, int offset)? readAlongTap;

/// The text of [b] in mark coordinates.
String readAlongText(Block b) => b.runs.map((r) => r.isWidget ? '￼' : r.text).join();
