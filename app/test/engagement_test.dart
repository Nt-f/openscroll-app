import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openscroll/state/learning_log.dart';
import 'package:openscroll/ui/reader/engagement.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late LearningLog log;
  var now = DateTime(2026, 11, 19, 9);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    now = DateTime(2026, 11, 19, 9);
    log = LearningLog(prefs, clock: () => now);
  });

  /// The reader's stand-in, under a page that watches the log (as the stats
  /// and Today pages do), so time arriving mid-build would trip Flutter.
  Widget app({required bool reader, GlobalKey<NavigatorState>? navigator}) => ChangeNotifierProvider.value(
        value: log,
        child: MaterialApp(
          navigatorKey: navigator,
          home: Builder(
            builder: (context) {
              final seconds = context.watch<LearningLog>().secondsOn(now);
              return Scaffold(
                body: Column(
                  children: [
                    Text('$seconds s'),
                    if (reader)
                      Expanded(
                        child: EngagementTracker(
                          now: () => now,
                          bookOf: () => (key: 'talmud-bavli:berachos', title: 'Berachos'),
                          child: const ColoredBox(color: Colors.white, child: SizedBox.expand(key: Key('page'))),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      );

  testWidgets('time read is written when the reader goes, without rebuilding mid-dispose', (tester) async {
    await tester.pumpWidget(app(reader: true));
    now = now.add(const Duration(seconds: 20));
    await tester.tap(find.byKey(const Key('page')));
    now = now.add(const Duration(seconds: 25));
    await tester.pumpWidget(app(reader: false));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(log.secondsOn(now), 45);
    expect(find.text('45 s'), findsOneWidget);
  });

  testWidgets('covered by another page, it stops counting', (tester) async {
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(app(reader: true, navigator: navigator));
    now = now.add(const Duration(seconds: 30));
    navigator.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('settings'))));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(log.secondsOn(now), 30);
    // An hour on another page counts nothing.
    now = now.add(const Duration(hours: 1));
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    now = now.add(const Duration(seconds: 10));
    await tester.pumpWidget(app(reader: false, navigator: navigator));
    await tester.pump();
    expect(log.secondsOn(now), 40);
  });

  testWidgets('a reader left alone counts two minutes, not the hour', (tester) async {
    await tester.pumpWidget(app(reader: true));
    now = now.add(const Duration(hours: 1));
    await tester.pumpWidget(app(reader: false));
    await tester.pump();
    expect(log.secondsOn(now), 120);
  });
}
