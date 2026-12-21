import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openscroll/eink/eink.dart';
import 'package:openscroll/eink/eink_scroll.dart';
import 'package:openscroll/eink/keyboard.dart';
import 'package:openscroll/eink/keyboard_view.dart';

TextEditingValue v(String text, int base, [int? extent]) =>
    TextEditingValue(text: text, selection: TextSelection(baseOffset: base, extentOffset: extent ?? base));

/// A field that only records the actions it is asked to perform.
class _Client implements TextInputClient {
  final actions = <TextInputAction>[];

  @override
  void performAction(TextInputAction action) => actions.add(action);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  group('editing', () {
    test('insert at the caret, and the caret follows', () {
      final r = insertText(v('shalom', 3), 'X');
      expect(r.text, 'shaXlom');
      expect(r.selection, const TextSelection.collapsed(offset: 4));
    });

    test('insert replaces the selection and ends composing', () {
      final r = insertText(
        const TextEditingValue(text: 'hello world', selection: TextSelection(baseOffset: 6, extentOffset: 11), composing: TextRange(start: 6, end: 11)),
        'there',
      );
      expect(r.text, 'hello there');
      expect(r.selection.baseOffset, 11);
      expect(r.composing, TextRange.empty);
    });

    test('a field with no selection is typed into at the end', () {
      final r = insertText(const TextEditingValue(text: 'ab'), 'c');
      expect(r.text, 'abc');
      expect(r.selection.baseOffset, 3);
    });

    test('backspace deletes a backwards selection', () {
      final r = deleteBackward(v('abcdef', 4, 1));
      expect(r.text, 'aef');
      expect(r.selection, const TextSelection.collapsed(offset: 1));
    });

    test('backspace deletes one character before the caret', () {
      expect(deleteBackward(v('abc', 2)).text, 'ac');
      expect(deleteBackward(v('abc', 0)).text, 'abc');
    });

    test('backspace takes a Hebrew letter with its points as one', () {
      const word = 'שָׁלוֹם';
      final r = deleteBackward(v(word, 3)); // after שָׁ
      expect(r.text, 'לוֹם');
      expect(r.selection.baseOffset, 0);
    });
  });

  group('layouts', () {
    test('Hebrew rows follow SI-1452', () {
      final rows = keyboardRows(KeyboardLayout.hebrew);
      String letters(int i) => rows[i].where((k) => k.kind == KeyKind.char).map((k) => k.text).join();
      expect(letters(0), "/'קראטוןםפ");
      expect(letters(1), 'שדגכעיחלךף');
      expect(letters(2), 'זסבהנמצתץ');
      expect(rows[2].last.kind, KeyKind.backspace);
    });

    test('every layout has backspace, space, enter, a layout switch and hide', () {
      for (final layout in KeyboardLayout.values) {
        final kinds = keyboardRows(layout).expand((r) => r).map((k) => k.kind).toSet();
        expect(kinds, containsAll([KeyKind.backspace, KeyKind.space, KeyKind.enter, KeyKind.language, KeyKind.symbols, KeyKind.hide]));
      }
    });
  });

  group('keyboard', () {
    test('shift capitalises one letter', () {
      final kb = EinkKeyboard();
      kb.press(const KbKey(KeyKind.shift));
      kb.press(const KbKey.char('a'));
      kb.press(const KbKey.char('b'));
      expect(kb.value.text, 'Ab');
    });

    test('the language key types Hebrew', () {
      final kb = EinkKeyboard();
      kb.press(const KbKey(KeyKind.language));
      expect(kb.layout, KeyboardLayout.hebrew);
      final rows = keyboardRows(kb.layout);
      kb.press(rows[1][0]); // ש
      kb.press(rows[0][2]); // ק
      expect(kb.value.text, 'שק');
      kb.press(const KbKey(KeyKind.symbols));
      kb.press(const KbKey(KeyKind.symbols));
      expect(kb.layout, KeyboardLayout.hebrew, reason: 'back from the symbols to the letters last used');
    });

    test('enter performs the field action', () {
      final kb = EinkKeyboard();
      final client = _Client();
      kb.debugAttach(client, const TextInputConfiguration(inputAction: TextInputAction.search));
      kb.press(const KbKey.char('x'));
      kb.press(const KbKey(KeyKind.enter));
      expect(client.actions, [TextInputAction.search]);
      expect(kb.value.text, 'x');
    });

    test('enter in a multi-line field is a new line', () {
      final kb = EinkKeyboard();
      final client = _Client();
      kb.debugAttach(client, const TextInputConfiguration(inputType: TextInputType.multiline, inputAction: TextInputAction.newline));
      kb.value = v('ab', 1);
      kb.press(const KbKey(KeyKind.enter));
      expect(kb.value.text, 'a\nb');
      expect(client.actions, isEmpty);
    });
  });

  group('refresh', () {
    test('a full refresh every N turns', () {
      var refreshes = 0;
      final c = PageTurnCounter(every: 3, onRefresh: () => refreshes++);
      final fired = [for (var i = 0; i < 7; i++) c.turn()];
      expect(fired, [false, false, true, false, false, true, false]);
      expect(refreshes, 2);
      c.reset();
      expect(c.count, 0);
    });

    test('0 never refreshes', () {
      var refreshes = 0;
      final c = PageTurnCounter(every: 0, onRefresh: () => refreshes++);
      for (var i = 0; i < 20; i++) {
        c.turn();
      }
      expect(refreshes, 0);
    });

    test('page turns go a screen less the overlap, within the content', () {
      expect(pageTurnTarget(pixels: 100, viewport: 700, min: 0, max: 5000, direction: 1, overlap: 60), 740);
      expect(pageTurnTarget(pixels: 100, viewport: 700, min: 0, max: 5000, direction: -1, overlap: 60), 0);
      expect(pageTurnTarget(pixels: 4800, viewport: 700, min: 0, max: 5000, direction: 1, overlap: 60), 5000);
    });

    test('the channel is told, and a missing embedder is no error', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      Eink.debugEnabled = true;
      addTearDown(() => Eink.debugEnabled = false);
      Eink.debugCalls.clear();
      Eink.turns.every = 2;
      Eink.pageTurned();
      Eink.pageTurned();
      Eink.fast(true);
      expect(Eink.debugCalls.map((c) => c.$1), ['refresh', 'mode']);
      expect(Eink.debugCalls[0].$2, {'full': true});
      expect(Eink.debugCalls[1].$2, {'fast': true});
      Eink.fast(false);
    });
  });

  testWidgets('a key typed into a field keeps it focused, and enter searches', (tester) async {
    final kb = EinkKeyboard();
    TextInput.setInputControl(kb);
    addTearDown(TextInput.restorePlatformInputControl);
    final controller = TextEditingController();
    final submitted = <String>[];
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => EinkKeyboardHost(keyboard: kb, child: child!),
      home: Scaffold(
        body: Column(children: [TextField(controller: controller, textInputAction: TextInputAction.search, onSubmitted: submitted.add)]),
      ),
    ));
    expect(find.byType(EinkKeyboardPanel), findsNothing);
    await tester.tap(find.byType(TextField));
    await tester.pump();
    expect(find.byType(EinkKeyboardPanel), findsOneWidget);

    // The page above the keyboard is told it is there.
    final insets = MediaQuery.viewInsetsOf(tester.element(find.byType(Scaffold)));
    expect(insets.bottom, EinkKeyboardPanel.heightFor(0));

    for (final letter in ['b', 'e', 'r']) {
      await tester.tap(find.descendant(of: find.byType(EinkKeyboardPanel), matching: find.text(letter)));
      await tester.pump();
    }
    expect(controller.text, 'ber');
    expect(FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<TextField>(), isNotNull, reason: 'still in the field');

    await tester.tap(find.byIcon(Icons.backspace_outlined));
    await tester.pump();
    expect(controller.text, 'be');

    await tester.tap(find.byIcon(Icons.keyboard_hide_outlined));
    await tester.pump();
    expect(find.byType(EinkKeyboardPanel), findsNothing);

    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.tap(find.byIcon(Icons.search));
    await tester.pump();
    expect(submitted, ['be']);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
}
