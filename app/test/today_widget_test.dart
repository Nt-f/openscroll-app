import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openscroll/core/widget_payload.dart';
import 'package:openscroll/state/today_widget.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final saved = <String, Object?>{};
  final calls = <MethodCall>[];

  setUp(() {
    saved.clear();
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('home_widget'), (c) async {
      calls.add(c);
      final a = c.arguments is Map ? c.arguments as Map : const {};
      if (c.method == 'saveWidgetData') saved['${a['id']}'] = a['data'];
      return c.method == 'getWidgetData' ? saved['${a['id']}'] ?? a['defaultValue'] : true;
    });
  });
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('ticks made on a widget are taken in once each, and only noted as taken', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final ticks = jsonEncode([{'id': 10, 'cal': 'dafyomi', 'day': '2026-12-22', 'done': true}, {'id': 11, 'cal': 'dafyomi', 'day': '2026-12-22', 'done': false}]);
    saved[TodayWidget.ticksKey] = ticks;
    final got = <WidgetTick>[];
    await TodayWidget.takeTicks(got.add);
    await TodayWidget.takeTicks(got.add);
    expect([for (final t in got) (t.id, t.done)], [(10, true), (11, false)]);
    expect(saved[TodayWidget.takenKey], '11');
    expect(saved[TodayWidget.ticksKey], ticks, reason: 'the native side\'s to rewrite');
    expect(calls.first.method, 'setAppGroupId', reason: 'nothing is shared on iOS without it');
  });

  test('each platform redraws its own widgets', () async {
    for (final (platform, expected) in [(TargetPlatform.iOS, TodayWidget.kinds), (TargetPlatform.android, TodayWidget.providers)]) {
      debugDefaultTargetPlatformOverride = platform;
      calls.clear();
      await TodayWidget.push('{}', turns: [DateTime(2026, 12, 23)]);
      expect([for (final c in calls) if (c.method == 'updateWidget') (c.arguments as Map)[platform == TargetPlatform.iOS ? 'ios' : 'qualifiedAndroidName']], expected);
      expect(calls.any((c) => c.method == 'scheduleWidgetUpdates'), platform == TargetPlatform.android);
    }
  });
}
