import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../core/reminders.dart';

/// Local notifications for the daily reminders: the thin edge between the
/// plan (core/reminders.dart) and the platform.
///
/// Android and iOS only. The web cannot schedule a notification for a page
/// that is closed, and on the desktop scheduling is not supported on Linux
/// and untested elsewhere, so the settings are hidden there and this does
/// nothing.
class ReminderService {
  ReminderService();

  static bool get supported =>
      !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

  final _plugin = FlutterLocalNotificationsPlugin();
  Future<bool>? _ready;

  /// Hears a tapped reminder's link while the app is running.
  void Function(String link)? onOpen;

  Future<bool> _init() async {
    if (!supported) return false;
    try {
      // Times are scheduled as instants (see [apply]), so the zone only has
      // to be right for iOS to show them in the device's own; a zone the
      // database lacks falls back to UTC without moving any reminder.
      tz_data.initializeTimeZones();
      try {
        tz.setLocalLocation(tz.getLocation((await FlutterTimezone.getLocalTimezone()).identifier));
      } catch (_) {}
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('ic_stat_openscroll'),
          // Not at launch: permission is asked for only when a reminder is
          // turned on ([requestPermission]).
          iOS: DarwinInitializationSettings(requestAlertPermission: false, requestBadgePermission: false, requestSoundPermission: false),
        ),
        onDidReceiveNotificationResponse: (r) {
          final link = r.payload;
          if (link != null && link.isNotEmpty) onOpen?.call(link);
        },
      );
      return true;
    } catch (e) {
      debugPrint('OpenScroll: notifications unavailable ($e)');
      return false;
    }
  }

  Future<bool> get ready => _ready ??= _init();

  /// The link of the reminder whose tap launched the app, if one did.
  Future<String?> launchLink() async {
    if (!await ready) return null;
    try {
      final details = await _plugin.getNotificationAppLaunchDetails();
      if (details == null || !details.didNotificationLaunchApp) return null;
      return details.notificationResponse?.payload;
    } catch (_) {
      return null;
    }
  }

  /// Asks to show notifications: Android 13's POST_NOTIFICATIONS prompt, or
  /// iOS's. True when they may be shown.
  Future<bool> requestPermission() async {
    if (!await ready) return false;
    try {
      final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      if (android != null) return await android.requestNotificationsPermission() ?? false;
      final ios = _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();
      if (ios != null) return await ios.requestPermissions(alert: true, sound: true) ?? false;
    } catch (e) {
      debugPrint('OpenScroll: notification permission ($e)');
    }
    return false;
  }

  /// Replaces every pending reminder with [plan].
  ///
  /// One replacement at a time: a tick while the last plan is still being
  /// scheduled would otherwise cancel under it, and the older loop would go
  /// on to schedule the reminder just silenced. A plan arriving meanwhile
  /// waits, and only the newest of those is applied.
  Future<void> apply(List<PlannedReminder> plan, {required String channelName}) async {
    _next = (plan, channelName);
    if (_applying) return;
    _applying = true;
    try {
      for (var job = _next; job != null; job = _next) {
        _next = null;
        await _replace(job.$1, job.$2);
      }
    } finally {
      _applying = false;
    }
  }

  bool _applying = false;
  (List<PlannedReminder>, String)? _next;

  Future<void> _replace(List<PlannedReminder> plan, String channelName) async {
    if (!await ready) return;
    try {
      await _plugin.cancelAllPendingNotifications();
    } catch (e) {
      debugPrint('OpenScroll: reminders not cancelled ($e)');
      return;
    }
    for (var i = 0; i < plan.length; i++) {
      final r = plan[i];
      // Planned a moment ago; one that has since come due is let go (the
      // plugin refuses a time in the past).
      if (!r.at.isAfter(DateTime.now())) continue;
      final details = NotificationDetails(
        android: AndroidNotificationDetails(
          'reminders',
          channelName,
          category: AndroidNotificationCategory.reminder,
          // The whole list, when "not learned yet" names several readings.
          styleInformation: BigTextStyleInformation(r.body),
        ),
        iOS: const DarwinNotificationDetails(),
      );
      // Each on its own: one refused must not cost the rest.
      try {
        await _plugin.zonedSchedule(
          id: i + 1,
          // The wall-clock time was resolved on the device, so it is already
          // the right instant whatever zone the database thinks is local.
          scheduledDate: tz.TZDateTime.from(r.at, tz.local),
          notificationDetails: details,
          // Inexact: a reminder a few minutes late is fine, and an exact
          // alarm would need SCHEDULE_EXACT_ALARM, which Android 14 no longer
          // grants by default and Play reviews.
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          title: r.title,
          body: r.body,
          payload: r.link,
        );
      } catch (e) {
        debugPrint('OpenScroll: reminder not scheduled ($e)');
      }
    }
  }
}
