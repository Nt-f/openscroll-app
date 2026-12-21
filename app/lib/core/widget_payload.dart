import 'dart:convert';

import 'schedules.dart' show dayKey;

/// What the home-screen widget shows, built in Dart and handed over as one
/// JSON string (state/today_widget.dart).
///
/// Display-ready: every word is already in the interface's language and
/// every reference already as the Today page prints it, so the widget's
/// native side holds no rules of its own, only layout. Several days are sent,
/// keyed by civil date, because the app is seldom running at midnight: the
/// widget picks today's entry when it redraws, and the luach turns over on
/// time even if the app was last opened yesterday. Days ahead show their
/// readings unticked, which is what they will be when they arrive unless
/// learned ahead (and then the app, which did the ticking, sends a new one).

/// One reading on the widget.
class WidgetItem {
  const WidgetItem({required this.name, required this.reference, required this.done, required this.link});
  final String name, reference;
  final bool done;

  /// What tapping the row opens (core/reminders.dart: learnLink).
  final String link;

  Map<String, Object> toJson() => {'name': name, 'ref': reference, 'done': done, 'link': link};
}

/// One day of the widget.
class WidgetDay {
  const WidgetDay({required this.day, required this.hebrew, required this.civil, required this.items, this.reviews = 0});
  final DateTime day;

  /// "כ״ח חשון תשפ״ז"; '' outside the luach's range.
  final String hebrew;

  /// "THURSDAY · 19 NOVEMBER", as the masthead prints it.
  final String civil;
  final List<WidgetItem> items;

  /// Chazarah reviews still owed (today's only: a review's due day is only
  /// known once the day's ticks are).
  final int reviews;
}

/// The widget's fixed words, in the interface's language.
class WidgetWords {
  const WidgetWords({
    required this.heading,
    required this.learnedOf,
    required this.allLearned,
    required this.nothingScheduled,
    required this.reviews,
    required this.openApp,
  });

  /// "Daily learning".
  final String heading;

  /// ' of 5 learned' for 5: what follows the count, as the Today page has it.
  final String Function(int total) learnedOf;
  final String allLearned;
  final String nothingScheduled;

  /// "Chazarah · 3".
  final String Function(int n) reviews;

  /// Shown when the widget has no entry for today (the app not opened for
  /// days): a prompt to open it, which refreshes everything.
  final String openApp;
}

/// The payload's format; the widget ignores one it does not know.
const widgetPayloadVersion = 1;

/// The payload for [days], as the JSON the widget reads.
Map<String, Object?> buildWidgetPayload({required List<WidgetDay> days, required WidgetWords words, required bool rtl}) => {
      'v': widgetPayloadVersion,
      'rtl': rtl,
      'heading': words.heading,
      'openApp': words.openApp,
      'days': {
        for (final d in days)
          dayKey(d.day): {
            'hebrew': d.hebrew,
            'civil': d.civil,
            'done': d.items.where((i) => i.done).length,
            'total': d.items.length,
            'count': d.items.isEmpty ? '' : '${d.items.where((i) => i.done).length}${words.learnedOf(d.items.length)}',
            // The small widget's one line: the first reading still to learn,
            // or, all done, a word saying so.
            'next': () {
              final next = d.items.where((i) => !i.done).firstOrNull;
              return next?.toJson();
            }(),
            'status': d.items.isEmpty ? words.nothingScheduled : (d.items.every((i) => i.done) ? words.allLearned : ''),
            'items': [for (final i in d.items) i.toJson()],
            'reviews': d.reviews > 0 ? words.reviews(d.reviews) : '',
          },
      },
    };

String encodeWidgetPayload(Map<String, Object?> payload) => jsonEncode(payload);
