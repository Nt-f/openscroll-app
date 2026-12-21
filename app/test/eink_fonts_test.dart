import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openscroll/eink/eink.dart';
import 'package:openscroll/eink/eink_theme.dart';

/// The families the app bundles. On the Kindle there are no system fonts, so
/// a run of text whose effective family is anything else (or none: some
/// Material components build label styles without one) is drawn blank.
const _bundled = {'Inter', 'FrankRuhlLibre', 'Literata', 'NotoRashiHebrew', 'MaterialIcons'};

/// Every non-empty run of text under [root] with no bundled family.
List<String> _unbundled(WidgetTester tester) {
  final bad = <String>[];
  for (final p in tester.renderObjectList<RenderParagraph>(find.byType(RichText))) {
    void visit(InlineSpan span, String? family) {
      final f = span.style?.fontFamily ?? family;
      if (span is TextSpan) {
        final text = span.text ?? '';
        if (text.trim().isNotEmpty && !_bundled.contains(f)) bad.add('"$text" → ${f ?? 'no family'}');
        for (final child in span.children ?? const <InlineSpan>[]) {
          visit(child, f);
        }
      }
    }

    visit(p.text, null);
  }
  return bad;
}

void main() {
  setUp(() => Eink.debugEnabled = true);
  tearDown(() => Eink.debugEnabled = false);

  testWidgets('every e-ink component draws its text in a bundled font', (tester) async {
    // Tall enough that the whole list is built.
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: buildEinkTheme(),
      home: Builder(
        builder: (context) => Scaffold(
          appBar: AppBar(title: const Text('Title'), actions: [PopupMenuButton<int>(itemBuilder: (_) => const [PopupMenuItem(value: 1, child: Text('Item'))])]),
          body: ListView(children: [
            ActionChip(label: const Text('Action chip'), onPressed: () {}),
            FilterChip(label: const Text('Filter chip'), selected: true, onSelected: (_) {}),
            ChoiceChip(label: const Text('Choice chip'), selected: false, onSelected: (_) {}),
            InputChip(label: const Text('Input chip'), onDeleted: () {}),
            SegmentedButton<int>(
              segments: const [ButtonSegment(value: 1, label: Text('Seg one')), ButtonSegment(value: 2, label: Text('Seg two'))],
              selected: const {1},
              onSelectionChanged: (_) {},
            ),
            TextButton(onPressed: () {}, child: const Text('Text button')),
            OutlinedButton(onPressed: () {}, child: const Text('Outlined')),
            FilledButton(onPressed: () {}, child: const Text('Filled')),
            ElevatedButton(onPressed: () {}, child: const Text('Elevated')),
            const ListTile(title: Text('Tile title'), subtitle: Text('Tile subtitle')),
            const TextField(decoration: InputDecoration(labelText: 'Label', hintText: 'Hint', helperText: 'Helper')),
            const SwitchListTile(value: true, onChanged: null, title: Text('Switch')),
            const Text('Plain'),
            Builder(
              builder: (context) => TextButton(
                onPressed: () => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: const Text('Toast'), action: SnackBarAction(label: 'Undo', onPressed: () {}))),
                child: const Text('Show toast'),
              ),
            ),
            Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => AlertDialog(title: const Text('Dialog title'), content: const Text('Dialog body'), actions: [TextButton(onPressed: () {}, child: const Text('OK'))]),
                ),
                child: const Text('Show dialog'),
              ),
            ),
          ]),
          bottomNavigationBar: NavigationBar(destinations: const [
            NavigationDestination(icon: Icon(Icons.today), label: 'Today'),
            NavigationDestination(icon: Icon(Icons.book), label: 'Library'),
          ]),
        ),
      ),
    ));
    expect(_unbundled(tester), isEmpty);

    await tester.tap(find.text('Show toast'));
    await tester.pump();
    expect(find.text('Toast'), findsOneWidget);
    expect(_unbundled(tester), isEmpty);

    await tester.tap(find.text('Show dialog'));
    await tester.pump();
    expect(find.text('Dialog body'), findsOneWidget);
    expect(_unbundled(tester), isEmpty);
  });
}
