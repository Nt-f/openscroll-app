import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openscroll/ui/theme.dart';
import 'package:openscroll/ui/widgets/menus.dart';

/// Which menu each platform gets, and that each hands back what was picked.
void main() {
  Future<Future<String?>> open(WidgetTester tester, Future<String?> Function(BuildContext) show) async {
    late BuildContext ctx;
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Paper.light(0), Brightness.light),
      home: Scaffold(body: Builder(builder: (c) {
        ctx = c;
        return const SizedBox.expand();
      })),
    ));
    final result = show(ctx);
    await tester.pumpAndSettle();
    return result;
  }

  Future<String?> choice(BuildContext c) => pickChoice<String>(
        context: c,
        title: 'Theme',
        options: const {'light': 'Light', 'sepia': 'Sepia', 'dark': 'Dark'},
        value: 'sepia',
        anchor: const Rect.fromLTWH(300, 100, 60, 44),
      );

  testWidgets('Android asks a choice of one in a dialog of radio buttons', (tester) async {
    final result = await open(tester, choice);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('Theme'), findsOneWidget);
    expect(find.byType(RadioListTile<String>), findsNWidgets(3));
    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    expect(await result, 'dark');
    expect(find.byType(AlertDialog), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('iOS shows its pull-down menu, the current choice ticked', (tester) async {
    final result = await open(tester, choice);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(PopupMenuItem<String>), findsNothing);
    expect(find.text('Sepia'), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    await tester.tap(find.text('Light'));
    await tester.pumpAndSettle();
    expect(await result, 'light');
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('the desktop keeps the dropdown', (tester) async {
    final result = await open(tester, choice);
    expect(find.byType(CheckedPopupMenuItem<String>), findsNWidgets(3));
    await tester.tap(find.text('Light').last);
    await tester.pumpAndSettle();
    expect(await result, 'light');
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('an action menu sets its groups apart and reports the action', (tester) async {
    final result = await open(
      tester,
      (c) => showActionMenu<String>(context: c, groups: const [
        [MenuAction(value: 'open', label: 'Open', icon: Icons.book)],
        [MenuAction(value: 'remove', label: 'Remove', icon: Icons.delete_outline, destructive: true)],
        [],
      ]),
    );
    expect(find.text('Open'), findsOneWidget);
    expect(find.text('Remove'), findsOneWidget);
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(await result, 'remove');
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('a tap outside the menu closes it with nothing chosen', (tester) async {
    final result = await open(tester, choice);
    await tester.tapAt(const Offset(20, 580));
    await tester.pumpAndSettle();
    expect(await result, isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
