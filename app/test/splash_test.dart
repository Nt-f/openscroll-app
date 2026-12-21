import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openscroll/state/settings.dart';
import 'package:openscroll/ui/splash.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Settings settings;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = Settings(await SharedPreferences.getInstance());
  });

  testWidgets('the splash plays until the app is ready, then fades into it', (tester) async {
    final ready = Completer<Widget>();
    await tester.pumpWidget(BootSplash(settings: settings, app: ready.future));

    // Several seconds in, into the rewrite loop: still the splash, still animating.
    await tester.pump(const Duration(seconds: 5));
    expect(find.byType(SplashScreen), findsOneWidget);
    expect(find.text('OpenScroll'), findsOneWidget);
    expect(tester.hasRunningAnimations, isTrue);

    ready.complete(const MaterialApp(home: Text('the app')));
    await tester.pump();
    // Both, while the splash fades over the app.
    expect(find.text('the app'), findsOneWidget);
    expect(find.byType(SplashScreen), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.byType(SplashScreen), findsNothing);
    expect(find.text('the app'), findsOneWidget);
  });

  testWidgets('a failed start is said, not spun on for ever', (tester) async {
    final failed = Completer<Widget>();
    await tester.pumpWidget(BootSplash(settings: settings, app: failed.future));
    failed.completeError(StateError('no storage'));
    await tester.pump();
    expect(tester.takeException(), isA<StateError>());
    expect(find.textContaining('could not start'), findsOneWidget);
  });
}
