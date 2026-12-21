import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';

/// The home-screen widget's edge: saves the payload (core/widget_payload.dart)
/// where the native widget reads it, and asks it to redraw.
///
/// Android only. iOS would need a WidgetKit extension, an Xcode target of its
/// own with an app group, which cannot be built or signed from here; until it
/// exists nothing is saved there (home_widget would ask for the app group).
class TodayWidget {
  TodayWidget._();

  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// The providers in android/…/TodayWidget.kt, small and medium.
  static const providers = ['ink.openscroll.TodayWidgetSmall', 'ink.openscroll.TodayWidgetMedium'];

  /// The key the native side reads.
  static const key = 'openscroll.today';

  /// Saves [json] and redraws every placed widget. [turns] are the coming
  /// midnights, when the widget redraws itself to show the next day's entry
  /// with no help from the app.
  static Future<void> push(String json, {required List<DateTime> turns}) async {
    if (!supported) return;
    try {
      await HomeWidget.saveWidgetData<String>(key, json);
      for (final p in providers) {
        await HomeWidget.updateWidget(qualifiedAndroidName: p);
        await HomeWidget.scheduleWidgetUpdates(turns, qualifiedAndroidName: p);
      }
    } catch (e) {
      // Under test, or a launcher without widgets: nothing to draw.
      debugPrint('OpenScroll: widget not updated ($e)');
    }
  }
}
