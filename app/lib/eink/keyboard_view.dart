import 'dart:async';

import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:material_ui/material_ui.dart';

import '../ui/theme.dart' show sans, sansFallback;
import 'eink.dart';
import 'keyboard.dart';

/// Puts the on-screen keyboard under everything (every route, dialogs
/// too) when e-ink mode is on, and tells the app it is there: the content
/// gets the keyboard's height as `viewInsets.bottom`, as it would from a
/// phone's keyboard, so Scaffolds and dialogs move their fields above it.
///
/// Also asks the panel for its fast waveform while a finger drags.
class EinkKeyboardHost extends StatefulWidget {
  const EinkKeyboardHost({super.key, required this.child, this.keyboard});

  final Widget child;

  /// For tests; the app uses [EinkKeyboard.instance].
  final EinkKeyboard? keyboard;

  @override
  State<EinkKeyboardHost> createState() => _EinkKeyboardHostState();
}

class _EinkKeyboardHostState extends State<EinkKeyboardHost> {
  EinkKeyboard get _kb => widget.keyboard ?? EinkKeyboard.instance;

  // Drags: the fast waveform from the moment a finger has moved, until
  // it lifts.
  final Map<int, Offset> _down = {};
  final Set<int> _dragging = {};
  bool _localeApplied = false;

  void _onDown(PointerDownEvent e) => _down[e.pointer] = e.position;

  void _onMove(PointerMoveEvent e) {
    final from = _down[e.pointer];
    if (from == null || _dragging.contains(e.pointer)) return;
    if ((e.position - from).distance > kTouchSlop) {
      _dragging.add(e.pointer);
      Eink.fast(true);
    }
  }

  void _onUp(PointerEvent e) {
    _down.remove(e.pointer);
    if (_dragging.remove(e.pointer) && _dragging.isEmpty && !_kb.typing) Eink.fast(false);
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return Listener(
      onPointerDown: _onDown,
      onPointerMove: _onMove,
      onPointerUp: _onUp,
      onPointerCancel: _onUp,
      child: ListenableBuilder(
        listenable: _kb,
        builder: (context, child) {
          // The interface's language picks the first letters, once: a number
          // field's symbols (chosen in attach) are not overruled later.
          if (!_kb.chosen && !_localeApplied) {
            _localeApplied = true;
            final lang = Localizations.maybeLocaleOf(context)?.languageCode;
            _kb.letters = _kb.layout = lang == 'he' || lang == 'yi' ? KeyboardLayout.hebrew : KeyboardLayout.english;
          }
          final height = _kb.visible ? EinkKeyboardPanel.heightFor(media.padding.bottom) : 0.0;
          return Stack(
            children: [
              Positioned.fill(
                child: MediaQuery(
                  data: media.copyWith(viewInsets: media.viewInsets.copyWith(bottom: height)),
                  child: child!,
                ),
              ),
              if (_kb.visible)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: height,
                  child: EinkKeyboardPanel(keyboard: _kb),
                ),
            ],
          );
        },
        child: widget.child,
      ),
    );
  }
}

/// The keys: black outlines on white; a key held down is drawn inverted,
/// at once, with no animation.
class EinkKeyboardPanel extends StatelessWidget {
  const EinkKeyboardPanel({super.key, required this.keyboard});

  final EinkKeyboard keyboard;

  static const rowHeight = 50.0;
  static const gap = 6.0;
  static const pad = 6.0;

  static double heightFor(double bottomPadding) => 4 * rowHeight + 3 * gap + 2 * pad + 2 + bottomPadding;

  @override
  Widget build(BuildContext context) {
    final rows = keyboardRows(keyboard.layout);
    final keys = Column(
      children: [
        for (final (i, row) in rows.indexed) ...[
          if (i > 0) const SizedBox(height: gap),
          SizedBox(
            height: rowHeight,
            child: Row(
              children: [
                // A short row sits centred, as on a real keyboard.
                if (_units(row) < 20) Spacer(flex: 20 - _units(row)),
                for (final (j, key) in row.indexed) ...[
                  if (j > 0) const SizedBox(width: gap),
                  Expanded(
                    flex: key.flex * 2,
                    child: _Key(keyboard: keyboard, k: key),
                  ),
                ],
                if (_units(row) < 20) Spacer(flex: 20 - _units(row)),
              ],
            ),
          ),
        ],
      ],
    );
    // Taps here are taps "inside" the field: on desktop platforms (and the
    // Kindle is Linux) a tap outside a field unfocuses it.
    return TextFieldTapRegion(
      child: Directionality(
        textDirection: TextDirection.ltr,
        // Above the navigator, so outside any page's Material: its own.
        child: Material(
          color: Colors.white,
          shape: const Border(top: BorderSide(color: Colors.black, width: 2)),
          child: DefaultTextStyle.merge(
            style: const TextStyle(fontFamily: sans, fontFamilyFallback: sansFallback),
            child: Padding(padding: EdgeInsets.fromLTRB(pad, pad + 2, pad, pad + MediaQuery.paddingOf(context).bottom), child: keys),
          ),
        ),
      ),
    );
  }

  static int _units(List<KbKey> row) => row.fold(0, (a, k) => a + k.flex);
}

class _Key extends StatefulWidget {
  const _Key({required this.keyboard, required this.k});
  final EinkKeyboard keyboard;
  final KbKey k;

  @override
  State<_Key> createState() => _KeyState();
}

class _KeyState extends State<_Key> {
  bool _pressed = false;
  Timer? _repeat;
  bool _repeated = false;

  @override
  void dispose() {
    _repeat?.cancel();
    super.dispose();
  }

  void _down(PointerDownEvent e) {
    setState(() => _pressed = true);
    _repeated = false;
    // Backspace held: keep deleting.
    if (widget.k.kind == KeyKind.backspace) {
      _repeat = Timer(const Duration(milliseconds: 500), () {
        _repeat = Timer.periodic(const Duration(milliseconds: 110), (_) {
          _repeated = true;
          widget.keyboard.press(widget.k);
        });
      });
    }
  }

  void _up(PointerUpEvent e) {
    final repeated = _repeated;
    _repeat?.cancel();
    _repeat = null;
    if (!mounted) return;
    setState(() => _pressed = false);
    final box = context.findRenderObject() as RenderBox?;
    // Lifted off the key: no key.
    if (box == null || !(Offset.zero & box.size).contains(box.globalToLocal(e.position))) return;
    if (repeated) return;
    widget.keyboard.press(widget.k);
  }

  void _cancel(PointerCancelEvent e) {
    _repeat?.cancel();
    _repeat = null;
    if (mounted) setState(() => _pressed = false);
  }

  @override
  Widget build(BuildContext context) {
    final kb = widget.keyboard;
    final k = widget.k;
    final on = _pressed || (k.kind == KeyKind.shift && (kb.shift || kb.capsLock));
    final fg = on ? Colors.white : Colors.black;
    final Widget label = switch (k.kind) {
      KeyKind.char => Text(
        kb.layout == KeyboardLayout.english && (kb.shift || kb.capsLock) ? k.text.toUpperCase() : k.text,
        style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600, color: fg, fontFamily: sans, fontFamilyFallback: sansFallback),
      ),
      KeyKind.shift => Icon(kb.capsLock ? Icons.keyboard_capslock : Icons.arrow_upward, color: fg, semanticLabel: 'Shift'),
      KeyKind.backspace => Icon(Icons.backspace_outlined, color: fg, semanticLabel: 'Backspace'),
      KeyKind.space => Text(switch (kb.layout) {
        KeyboardLayout.hebrew => 'רווח',
        _ => 'space',
      }, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: fg)),
      KeyKind.enter => Icon(_enterIcon(kb.action), color: fg, semanticLabel: kb.action.name),
      KeyKind.symbols => Text(
        kb.layout == KeyboardLayout.symbols ? (kb.letters == KeyboardLayout.hebrew ? 'אב' : 'ABC') : '123',
        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: fg),
      ),
      KeyKind.language => Text(
        kb.letters == KeyboardLayout.hebrew ? 'EN' : 'עב',
        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: fg),
      ),
      KeyKind.hide => Icon(Icons.keyboard_hide_outlined, color: fg, semanticLabel: 'Hide keyboard'),
    };
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: _down,
      onPointerUp: _up,
      onPointerCancel: _cancel,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: on ? Colors.black : Colors.white,
          border: Border.all(color: Colors.black, width: 1.5),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Center(child: label),
      ),
    );
  }

  static IconData _enterIcon(TextInputAction a) => switch (a) {
    TextInputAction.search => Icons.search,
    TextInputAction.send => Icons.send,
    TextInputAction.next => Icons.arrow_forward,
    TextInputAction.go => Icons.arrow_forward,
    TextInputAction.done => Icons.check,
    _ => Icons.keyboard_return,
  };
}
