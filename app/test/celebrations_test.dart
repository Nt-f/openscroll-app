import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openscroll/ui/reader/siyum.dart';
import 'package:openscroll/ui/theme.dart';
import 'package:openscroll/ui/widgets/confetti.dart';
import 'package:openscroll/ui/widgets/fireworks.dart';

Widget _app(Widget child) => MaterialApp(theme: buildTheme(Paper.light(0), Brightness.light), home: Scaffold(body: child));

void main() {
  testWidgets('a fireworks display runs to the end and reports it', (tester) async {
    var done = false;
    await tester.pumpWidget(_app(SizedBox(width: 800, height: 600, child: FireworksView(duration: const Duration(seconds: 2), onDone: () => done = true))));
    for (var i = 0; i < 600 && !done; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(done, isTrue);
  });

  testWidgets('a confetti burst draws and clears', (tester) async {
    final controller = ConfettiController();
    await tester.pumpWidget(_app(ConfettiOverlay(controller: controller)));
    controller.burst();
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.byType(CustomPaint), findsWidgets);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the siyum card names the mesechta and Continue puts it away', (tester) async {
    await tester.pumpWidget(_app(Builder(
      builder: (context) => TextButton(onPressed: () => showSiyum(context, title: 'Berachos', sections: 126, volumes: 2), child: const Text('go')),
    )));
    await tester.tap(find.text('go'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));
    expect(find.text('Berachos'), findsOneWidget);
    expect(find.text('126'), findsOneWidget);
    await tester.tap(find.text('Continue'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Berachos'), findsNothing);
    // Let the display's ticker wind down with the route.
    await tester.pump(const Duration(seconds: 20));
  });
}
