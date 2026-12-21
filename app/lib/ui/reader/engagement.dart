import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/stats.dart';
import '../../state/learning_log.dart';
import '../../state/reader.dart';

/// Counts engaged reading time for the book open in the reader, into the
/// learning log.
///
/// Counting runs only while the reader is on screen (its route not covered:
/// TickerMode goes off under an opaque page) and the app is in the
/// foreground; within that, [EngagementClock] stops counting two minutes
/// after the last scroll, tap or key. What has been counted is written when
/// the reader leaves the screen and every half-minute of reading in between,
/// so the preferences are not rewritten on every scroll.
class EngagementTracker extends StatefulWidget {
  const EngagementTracker({super.key, required this.child, this.source, this.bookOf, this.now});
  final Widget child;

  /// What says the book may have changed, and the book: by default the
  /// reader's controller and its book. (Given directly in tests.)
  final Listenable? source;
  final ({String key, String title})? Function()? bookOf;

  /// The clock; the wall clock but in tests.
  final DateTime Function()? now;

  @override
  State<EngagementTracker> createState() => _EngagementTrackerState();
}

class _EngagementTrackerState extends State<EngagementTracker> {
  final _clock = EngagementClock();
  late final AppLifecycleListener _lifecycle;
  bool _foreground = true;
  bool _visible = true;
  static const _flushEvery = Duration(seconds: 30);

  /// The book being read, captured while it is known: on dispose the
  /// controller may already be gone.
  ({String key, String title})? _book;
  Listenable? _source;
  LearningLog? _log;

  DateTime _now() => (widget.now ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed;
    _lifecycle = AppLifecycleListener(onStateChange: (s) {
      _foreground = s == AppLifecycleState.resumed;
      _update();
    });
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = TickerMode.valuesOf(context).enabled;
    _log = context.read<LearningLog?>();
    final source = widget.source ?? context.read<ReaderController?>();
    if (!identical(source, _source)) {
      _source?.removeListener(_noteBook);
      _source = source?..addListener(_noteBook);
    }
    _noteBook();
    _update();
  }

  @override
  void dispose() {
    _stop();
    _source?.removeListener(_noteBook);
    _lifecycle.dispose();
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  /// Time belongs to the mesechta, not the volume or edition: Berachos I
  /// and II, English or Hebrew, are one book (as in the web app's log).
  void _noteBook() {
    final book = widget.bookOf != null ? widget.bookOf!() : _readerBook();
    if (book == null || _book?.key == book.key) return;
    // Moving into another book: what was counted belongs to the last one.
    _flush();
    _book = book;
  }

  ({String key, String title})? _readerBook() {
    final source = _source;
    final book = source is ReaderController ? source.book : null;
    return book == null ? null : (key: '${book.category}:${book.slug}', title: book.title);
  }

  void _update() {
    final now = _now();
    if (_foreground && _visible) {
      _clock.start(now);
    } else {
      _stop();
    }
  }

  void _stop() {
    _clock.stop(_now());
    _flush();
  }

  void _flush() {
    final book = _book, log = _log;
    if (book == null || log == null) {
      _clock.take();
      return;
    }
    log.addTime(book.key, book.title, _clock.take());
  }

  void _activity() {
    if (!_clock.running) return;
    _clock.activity(_now());
    if (_clock.pending >= _flushEvery) _flush();
  }

  bool _onKey(KeyEvent e) {
    _activity();
    return false;
  }

  @override
  Widget build(BuildContext context) {
    // Watching only: every gesture still goes to the reader.
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _activity(),
      onPointerMove: (_) => _activity(),
      onPointerSignal: (_) => _activity(),
      onPointerPanZoomUpdate: (_) => _activity(),
      child: widget.child,
    );
  }
}
