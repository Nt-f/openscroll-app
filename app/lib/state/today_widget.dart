import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';

import '../core/widget_payload.dart';

/// The home-screen widgets' edge: saves the payload (core/widget_payload.dart)
/// where the native widgets read it, asks them to redraw, and takes in the
/// ticks made on them.
///
/// Android: android/…/TodayWidget.kt. iPhone and iPad: ios/OpenScrollWidgets,
/// which shares [appGroup] with the app.
class TodayWidget {
  TodayWidget._();

  static bool get _android => defaultTargetPlatform == TargetPlatform.android;
  static bool get supported => !kIsWeb && (_android || defaultTargetPlatform == TargetPlatform.iOS);

  /// The providers in android/…/TodayWidget.kt: today, small and medium, and
  /// the place last read.
  static const providers = ['ink.openscroll.TodayWidgetSmall', 'ink.openscroll.TodayWidgetMedium', 'ink.openscroll.ContinueWidget'];

  /// The widgets of ios/OpenScrollWidgets, by kind.
  static const kinds = ['OpenScrollToday', 'OpenScrollContinue'];
  static const appGroup = 'group.ink.openscroll';

  /// The keys both sides share: the payload; the ticks made outside the app,
  /// which only the native side writes; and the last of them taken in, which
  /// only the app does.
  static const key = 'openscroll.today', ticksKey = 'openscroll.ticks', takenKey = 'openscroll.ticks.taken';

  static bool _grouped = false;
  static Future<void> _ready() async {
    if (_android || _grouped) return;
    await HomeWidget.setAppGroupId(appGroup);
    _grouped = true;
  }

  /// Saves [json] and redraws every placed widget. [turns] are the coming
  /// midnights, when Android's widgets redraw themselves to show the next
  /// day's entry with no help from the app (iOS's plan their own).
  static Future<void> push(String json, {required List<DateTime> turns}) async {
    if (!supported) return;
    try {
      await _ready();
      await HomeWidget.saveWidgetData<String>(key, json);
      if (!_android) {
        for (final k in kinds) {
          await HomeWidget.updateWidget(iOSName: k);
        }
        return;
      }
      for (final p in providers) {
        await HomeWidget.updateWidget(qualifiedAndroidName: p);
        await HomeWidget.scheduleWidgetUpdates(turns, qualifiedAndroidName: p);
      }
    } catch (e) {
      // Under test, or a launcher without widgets: nothing to draw.
      debugPrint('OpenScroll: widget not updated ($e)');
    }
  }

  /// Hands [apply] each tick made outside the app since the last time, in
  /// order, and notes how far it got.
  static Future<void> takeTicks(void Function(WidgetTick tick) apply) async {
    if (!supported) return;
    try {
      await _ready();
      final taken = int.tryParse(await HomeWidget.getWidgetData<String>(takenKey) ?? '') ?? 0;
      final ticks = WidgetTick.parse(await HomeWidget.getWidgetData<String>(ticksKey), taken: taken);
      if (ticks.isEmpty) return;
      ticks.forEach(apply);
      await HomeWidget.saveWidgetData<String>(takenKey, '${ticks.last.id}');
    } catch (e) {
      debugPrint('OpenScroll: widget ticks not read ($e)');
    }
  }
}
