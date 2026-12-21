import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show StringCharacters, FocusManager;

import 'eink.dart';

// ── Editing ─────────────────────────────────────────────────────────────────
//
// Pure functions of the field's value, so they can be tested on their own.

/// The selection to edit at: the field's own, or the end of the text when
/// it has none.
TextSelection _selectionOf(TextEditingValue v) {
  final s = v.selection;
  final n = v.text.length;
  if (!s.isValid) return TextSelection.collapsed(offset: n);
  return TextSelection(baseOffset: s.baseOffset.clamp(0, n), extentOffset: s.extentOffset.clamp(0, n));
}

/// [text] typed into [v]: it replaces the selection (or goes in at the
/// caret), and the caret follows it. Any composing region is finished.
TextEditingValue insertText(TextEditingValue v, String text) {
  final s = _selectionOf(v);
  final next = v.text.replaceRange(s.start, s.end, text);
  return TextEditingValue(
    text: next,
    selection: TextSelection.collapsed(offset: s.start + text.length),
  );
}

/// Backspace on [v]: deletes the selection, or else the character (the
/// whole grapheme: a letter with its vowel points) before the caret.
TextEditingValue deleteBackward(TextEditingValue v) {
  final s = _selectionOf(v);
  if (!s.isCollapsed) {
    return TextEditingValue(
      text: v.text.replaceRange(s.start, s.end, ''),
      selection: TextSelection.collapsed(offset: s.start),
    );
  }
  if (s.start == 0) return TextEditingValue(text: v.text, selection: const TextSelection.collapsed(offset: 0));
  final before = v.text.substring(0, s.start);
  final last = before.characters.isEmpty ? 1 : before.characters.last.length;
  final at = s.start - last;
  return TextEditingValue(
    text: v.text.replaceRange(at, s.start, ''),
    selection: TextSelection.collapsed(offset: at),
  );
}

// ── Layouts ─────────────────────────────────────────────────────────────────

enum KeyboardLayout { english, hebrew, symbols }

enum KeyKind { char, shift, backspace, space, enter, symbols, language, hide }

@immutable
class KbKey {
  const KbKey.char(this.text) : kind = KeyKind.char, flex = 2;
  const KbKey(this.kind, {this.flex = 3}) : text = '';

  final KeyKind kind;
  final String text;

  /// Width in half-letter units: a letter is 2.
  final int flex;
}

List<KbKey> _chars(String s) => [for (final c in s.characters) KbKey.char(c)];

/// The rows of [layout]. The Hebrew rows are the Israeli standard
/// (SI-1452) letter rows, as xkb's `il` layout has them.
List<List<KbKey>> keyboardRows(KeyboardLayout layout) {
  const shift = KbKey(KeyKind.shift);
  const back = KbKey(KeyKind.backspace);
  final bottom = <KbKey>[
    const KbKey(KeyKind.symbols),
    const KbKey(KeyKind.language),
    if (layout == KeyboardLayout.hebrew) const KbKey.char(','),
    KbKey(KeyKind.space, flex: layout == KeyboardLayout.hebrew ? 8 : 10),
    if (layout == KeyboardLayout.hebrew) const KbKey.char('.'),
    const KbKey(KeyKind.enter),
    const KbKey(KeyKind.hide),
  ];
  return switch (layout) {
    KeyboardLayout.english => [
      _chars('qwertyuiop'),
      _chars('asdfghjkl'),
      [shift, ..._chars('zxcvbnm'), back],
      bottom,
    ],
    KeyboardLayout.hebrew => [
      _chars("/'קראטוןםפ"),
      _chars('שדגכעיחלךף'),
      [..._chars('זסבהנמצתץ'), back],
      bottom,
    ],
    KeyboardLayout.symbols => [
      _chars('1234567890'),
      _chars('-/:;()&@"'),
      [..._chars(".,?!'#%*+="), back],
      bottom,
    ],
  };
}

// ── The control ─────────────────────────────────────────────────────────────

/// The on-screen keyboard: Flutter's text input, answered in Dart. The
/// Kindle's embedder has no input method, so on e-ink this is registered
/// as the [TextInputControl] (see [Eink.init]); the panel itself is drawn
/// by `EinkKeyboardHost`.
class EinkKeyboard extends ChangeNotifier with TextInputControl {
  EinkKeyboard();

  static final instance = EinkKeyboard();

  /// Whether it is the app's input control (set by [Eink.init]).
  static bool registered = false;

  TextInputClient? _client;
  TextInputConfiguration? _config;
  TextEditingValue value = TextEditingValue.empty;

  bool _visible = false;
  bool get visible => _visible;

  KeyboardLayout layout = KeyboardLayout.english;

  /// The letters last used, for coming back from the symbols.
  KeyboardLayout letters = KeyboardLayout.english;

  /// Whether a layout has been picked yet (else the first show picks one
  /// from the interface's language).
  bool chosen = false;

  bool shift = false;
  bool capsLock = false;
  DateTime _lastShift = DateTime(0);

  bool get attached => _client != null;
  TextInputAction get action => _config?.inputAction ?? TextInputAction.done;

  /// For tests: the client and configuration, as `attach` would give them.
  @visibleForTesting
  void debugAttach(TextInputClient? client, TextInputConfiguration config) {
    _client = client;
    _config = config;
  }

  @override
  void attach(TextInputClient client, TextInputConfiguration configuration) {
    _client = client;
    _config = configuration;
    if (configuration.inputType == TextInputType.number || configuration.inputType == TextInputType.phone) {
      layout = KeyboardLayout.symbols;
    }
    notifyListeners();
  }

  @override
  void detach(TextInputClient client) {
    // Hiding follows (TextInput schedules it): leave the panel up so moving
    // between fields does not make it bounce.
    if (_client == client) _client = null;
  }

  @override
  void updateConfig(TextInputConfiguration configuration) {
    _config = configuration;
    notifyListeners();
  }

  @override
  void setEditingState(TextEditingValue value) => this.value = value;

  @override
  void show() {
    if (_visible) return;
    _visible = true;
    notifyListeners();
  }

  @override
  void hide() {
    _idle?.cancel();
    Eink.fast(false);
    if (!_visible) return;
    _visible = false;
    notifyListeners();
  }

  /// The hide key: put the panel away and let the field go, as a closed
  /// keyboard does.
  void dismiss() {
    hide();
    FocusManager.instance.primaryFocus?.unfocus();
  }

  Timer? _idle;

  /// Keys were typed in the last moment (the fast waveform is still on for them).
  bool get typing => _idle?.isActive ?? false;

  /// Fast waveform while keys are being typed; quality again once they stop.
  void _typing() {
    Eink.fast(true);
    _idle?.cancel();
    _idle = Timer(const Duration(milliseconds: 1200), () => Eink.fast(false));
  }

  void _edit(TextEditingValue next) {
    value = next;
    if (_client == null) return;
    TextInput.updateEditingValue(next);
  }

  /// One key.
  void press(KbKey key) {
    switch (key.kind) {
      case KeyKind.char:
        _typing();
        var text = key.text;
        if (layout == KeyboardLayout.english && (shift || capsLock)) text = text.toUpperCase();
        _edit(insertText(value, text));
        if (shift && !capsLock) {
          shift = false;
          notifyListeners();
        }
      case KeyKind.space:
        _typing();
        _edit(insertText(value, ' '));
      case KeyKind.backspace:
        _typing();
        _edit(deleteBackward(value));
      case KeyKind.enter:
        enter();
      case KeyKind.shift:
        final now = DateTime.now();
        if (capsLock) {
          capsLock = false;
          shift = false;
        } else if (shift && now.difference(_lastShift) < const Duration(milliseconds: 450)) {
          capsLock = true;
        } else {
          shift = !shift;
        }
        _lastShift = now;
        notifyListeners();
      case KeyKind.symbols:
        layout = layout == KeyboardLayout.symbols ? letters : KeyboardLayout.symbols;
        chosen = true;
        notifyListeners();
      case KeyKind.language:
        letters = layout == KeyboardLayout.english || (layout == KeyboardLayout.symbols && letters == KeyboardLayout.english)
            ? KeyboardLayout.hebrew
            : KeyboardLayout.english;
        layout = letters;
        shift = capsLock = false;
        chosen = true;
        notifyListeners();
      case KeyKind.hide:
        dismiss();
    }
  }

  /// Enter: a new line in a multi-line field, else the field's action
  /// (search, done, go…).
  void enter() {
    final config = _config;
    final multiline = config?.inputType == TextInputType.multiline;
    final a = action;
    if (a == TextInputAction.newline || (multiline && a == TextInputAction.unspecified)) {
      _typing();
      _edit(insertText(value, '\n'));
      return;
    }
    Eink.fast(false);
    _client?.performAction(a);
  }
}
