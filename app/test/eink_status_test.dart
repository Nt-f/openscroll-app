import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openscroll/app.dart'
    show localizationsDelegates, supportedLocales;
import 'package:openscroll/eink/eink.dart';
import 'package:openscroll/eink/eink_theme.dart';
import 'package:openscroll/eink/status_bar.dart';

void main() {
  const channel = MethodChannel('test/eink-status', JSONMethodCodec());
  final calls = <MethodCall>[];

  setUp(() {
    Eink.debugEnabled = true;
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'status') {
            return {
              'battery': 68,
              'charging': false,
              'wifi': 'CONNECTED',
              'signal': '5/5',
              'light': 11,
              'lightMax': 24,
            };
          }
          return null;
        });
  });
  tearDown(() {
    Eink.debugEnabled = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  Widget app(EinkDevice device) => MaterialApp(
    theme: buildEinkTheme(),
    supportedLocales: supportedLocales,
    localizationsDelegates: localizationsDelegates,
    builder: (context, child) => EinkStatusHost(device: device, child: child!),
    home: const Scaffold(body: Text('page')),
  );

  testWidgets(
    'shows battery and Wi-Fi, and the panel sets the light and offers exit',
    (tester) async {
      final device = EinkDevice(channel: channel);
      addTearDown(device.dispose);
      await tester.pumpWidget(app(device));
      await tester.pump();

      expect(find.text('68%'), findsOneWidget);
      expect(find.byIcon(Icons.wifi), findsOneWidget);
      expect(find.text('page'), findsOneWidget);

      await tester.tap(find.text('68%'));
      await tester.pump();
      expect(find.text('11 / 24'), findsOneWidget);
      expect(find.text('Exit OpenScroll'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.add));
      await tester.pump();
      expect(find.text('12 / 24'), findsOneWidget);
      expect(calls.where((c) => c.method == 'frontlight').single.arguments, {
        'level': 12,
      });
    },
  );

  testWidgets('stays out of the way where the embedder does not answer', (
    tester,
  ) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    final device = EinkDevice(channel: channel);
    addTearDown(device.dispose);
    await tester.pumpWidget(app(device));
    await tester.pump();
    expect(find.text('page'), findsOneWidget);
    expect(find.byIcon(Icons.wifi), findsNothing);
    expect(find.byIcon(Icons.wifi_off), findsNothing);
  });
}
