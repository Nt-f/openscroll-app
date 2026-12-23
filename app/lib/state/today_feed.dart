import 'dart:async';

import 'package:flutter/widgets.dart';

import '../core/app_links.dart' show deviceLink;
import '../core/daily_learning.dart';
import '../core/reminders.dart';
import '../core/schedules.dart' show dateOnly;
import '../core/seder.dart';
import '../core/widget_payload.dart';
import '../l10n/strings.dart';
import '../ui/chazarah.dart' show reviewsOn;
import '../ui/widgets/bookshelf.dart' show referenceIn;
import 'learning_log.dart';
import 'library.dart';
import 'reminder_service.dart';
import 'schedules.dart';
import 'session.dart';
import 'settings.dart';
import 'today_widget.dart';

/// Carries the Today page's state out of the app: to the home-screen widget
/// and to the day's reminders.
///
/// Both are remade from the same stores the Today page reads, whenever one
/// of them changes (a tick, a followed programme, a schedule, a setting, a
/// chazarah plan), when the app comes back to the foreground, and at
/// midnight if it is still open. Each is handed over only when what it would
/// show differs from what it last showed: the learning log notifies on every
/// minute of reading time, which changes neither.
class TodayFeed with WidgetsBindingObserver {
  TodayFeed({
    required this.settings,
    required this.session,
    required this.library,
    required this.schedules,
    required this.log,
    ReminderService? reminders,
    DateTime Function()? clock,
  })  : reminders = reminders ?? ReminderService(),
        _clock = clock ?? DateTime.now;

  final Settings settings;
  final Session session;
  final LibraryState library;
  final ScheduleStore schedules;
  final LearningLog log;
  final ReminderService reminders;
  final DateTime Function() _clock;

  /// Days of the widget sent ahead (see core/widget_payload.dart).
  static const widgetDays = 3;

  Timer? _debounce, _midnight;
  String? _sentWidget, _sentPlan;
  bool _started = false;

  static bool get supported => TodayWidget.supported || ReminderService.supported;

  List<Listenable> get _sources => [settings, library, schedules, log];

  void start() {
    if (!supported || _started) return;
    _started = true;
    for (final s in _sources) {
      s.addListener(_changed);
    }
    WidgetsBinding.instance.addObserver(this);
    _changed();
  }

  void stop() {
    if (!_started) return;
    _started = false;
    for (final s in _sources) {
      s.removeListener(_changed);
    }
    WidgetsBinding.instance.removeObserver(this);
    _debounce?.cancel();
    _midnight?.cancel();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from the background: the day may have turned, or the zone moved.
    if (state == AppLifecycleState.resumed) _changed();
  }

  /// Several stores change together (a tick reaches the library and the
  /// log): one refresh for all of them.
  void _changed() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), refresh);
  }

  S get _t => S.forSetting(settings.uiLanguage);

  List<SederEntry> _seder(DateTime day, DateTime today) => sederFor(
        table: session.learning,
        followed: settings.followed,
        schedules: schedules.active,
        isDone: library.isDone,
        day: day,
        today: today,
      );

  String _name(SederEntry e) => switch (e) {
        ProgrammeEntry(:final reading) => _t.program(reading.calendar, reading.label),
        ScheduleEntry(:final schedule) => schedule.displayName,
      };

  /// The Hebrew date in letters, as the masthead sets it.
  String _hebrew(DateTime day) {
    final p = hebrewParts(session.learning.hebrewDate(day));
    return p == null ? '' : '${p.day} ${p.month} ${p.year}';
  }

  Future<void> refresh() async {
    if (!_started) return;
    final now = _clock();
    final today = dateOnly(now);
    _armMidnight(now);
    // Before anything is sent out: what goes out must have them in it.
    await TodayWidget.takeTicks((t) => library.setDone(t.calendar, t.done, t.day));
    if (!_started) return;
    if (TodayWidget.supported) await _pushWidget(today);
    if (ReminderService.supported) await _pushReminders(now, today);
  }

  void _armMidnight(DateTime now) {
    _midnight?.cancel();
    final next = DateTime(now.year, now.month, now.day + 1, 0, 0, 5);
    _midnight = Timer(next.difference(now), _changed);
  }

  Future<void> _pushWidget(DateTime today) async {
    final t = _t;
    final reviews = reviewsOn(log: log, library: library, schedules: schedules, table: session.learning, today: today)
        .where((r) => !log.isSettled(r.id))
        .length;
    final days = [
      for (var i = 0; i < widgetDays; i++)
        if (DateTime(today.year, today.month, today.day + i) case final d)
          WidgetDay(
            day: d,
            hebrew: _hebrew(d),
            civil: t.mastheadDate(d),
            reviews: i == 0 ? reviews : 0,
            items: [
              for (final e in _seder(d, today))
                WidgetItem(
                  name: _name(e),
                  reference: referenceIn(t, e.reference),
                  done: library.isDone(e.calendar, d),
                  link: learnLink(e.calendar, d),
                  calendar: e.calendar,
                ),
            ],
          ),
    ];
    final json = encodeWidgetPayload(buildWidgetPayload(
      days: days,
      rtl: t.rtl,
      place: switch (library.recents.firstOrNull) {
        // By section alone: the reader goes to where it was left in it, and
        // the widget is not redrawn at every paragraph read.
        final r? => WidgetPlace(title: r.title, book: r.book, link: deviceLink(Place(sku: r.place.sku, file: r.place.file, cat: r.place.cat).route)),
        _ => null,
      },
      words: WidgetWords(
        heading: t.dailyLearning,
        learnedOf: t.learnedOf,
        allLearned: t.allLearnedToday,
        nothingScheduled: t.nothingScheduled,
        reviews: t.reviewsOwed,
        openApp: t.widgetOpenApp,
        markLearned: t.markLearned,
        continueReading: t.continueReading,
      ),
    ));
    if (json == _sentWidget) return;
    _sentWidget = json;
    await TodayWidget.push(json, turns: [
      for (var i = 1; i <= widgetDays; i++) DateTime(today.year, today.month, today.day + i, 0, 0, 5),
    ]);
  }

  Future<void> _pushReminders(DateTime now, DateTime today) async {
    final t = _t;
    final plan = planReminders(
      now: now,
      times: settings.reminderTimes,
      catchAll: settings.remindIfNotLearnedBy,
      quietOnRestDays: settings.quietOnRestDays,
      readingsOn: (d) => [
        for (final e in _seder(d, today)) DueReading(calendar: e.calendar, name: _name(e), reference: referenceIn(t, e.reference)),
      ],
      isDone: library.isDone,
      hebrewDate: session.learning.hebrewDate,
      words: ReminderWords(tapToOpen: t.reminderTapToOpen, notYetLearned: t.notYetLearned),
    );
    // Instants, not wall-clock times: a new time zone moves every reminder.
    final key = [for (final r in plan) '${r.at.millisecondsSinceEpoch}|${r.title}|${r.body}|${r.link}'].join('\n');
    // Never sent anything and nothing to send: leave the plugin alone, so a
    // reader who never turns a reminder on never initialises it.
    if (key == _sentPlan || (_sentPlan == null && plan.isEmpty)) return;
    _sentPlan = key;
    await reminders.apply(plan, channelName: t.remindersChannel);
  }
}
