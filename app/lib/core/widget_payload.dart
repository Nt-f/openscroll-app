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
  const WidgetItem({required this.name, required this.reference, required this.done, required this.link, this.calendar = ''});
  final String name, reference;
  final bool done;

  /// Which learning it is, for a tick made on the widget (see [WidgetTick]).
  final String calendar;

  /// What tapping the row opens (core/reminders.dart: learnLink).
  final String link;

  Map<String, Object> toJson() => {'name': name, 'ref': reference, 'done': done, 'link': link, if (calendar.isNotEmpty) 'cal': calendar};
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
    this.markLearned = '',
    this.continueReading = '',
  });

  /// What the tick's button does, for a screen reader.
  final String markLearned;

  /// "Continue": over the place last read.
  final String continueReading;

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
///
/// What has been added since the first (`cal`, `counts`, `allDone`,
/// `continue`) is extra to it: a payload saved by an earlier version still
/// shows, until the app is next opened.
const widgetPayloadVersion = 1;

/// The payload for [days], as the JSON the widget reads.
Map<String, Object?> buildWidgetPayload({required List<WidgetDay> days, required WidgetWords words, required bool rtl, WidgetPlace? place}) => {
      'v': widgetPayloadVersion,
      'rtl': rtl,
      'heading': words.heading,
      'openApp': words.openApp,
      'allDone': words.allLearned,
      'markLearned': words.markLearned,
      'continueWord': words.continueReading,
      'continue': ?place?.toJson(),
      'days': {
        for (final d in days)
          dayKey(d.day): {
            'hebrew': d.hebrew,
            'civil': d.civil,
            'done': d.items.where((i) => i.done).length,
            'total': d.items.length,
            // The count for every number learned, so a tick made on the widget
            // can say the new one in the interface's words.
            'counts': [for (var n = 0; n <= d.items.length; n++) if (d.items.isNotEmpty) '$n${words.learnedOf(d.items.length)}'],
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

/// The place last read, for the Continue widget and the shortcut to it.
class WidgetPlace {
  const WidgetPlace({required this.title, required this.book, required this.link});
  final String title, book, link;
  Map<String, Object> toJson() => {'title': title, 'book': book, 'link': link};
}

/// A tick made outside the app: on a widget, by Siri or by an assistant. The
/// native side writes them down in order and shows them at once; the app
/// takes them into the learning log when it next runs (state/today_feed.dart).
class WidgetTick {
  const WidgetTick({required this.id, required this.calendar, required this.day, required this.done});

  /// Rises with each tick: the app keeps the last it has taken, and neither
  /// side ever rewrites what the other wrote.
  final int id;
  final String calendar;
  final DateTime day;
  final bool done;

  /// The ticks in [json] after [taken], in order. One that cannot be read is
  /// passed over.
  static List<WidgetTick> parse(String? json, {int taken = 0}) {
    if (json == null || json.isEmpty) return const [];
    try {
      final out = <WidgetTick>[];
      for (final t in jsonDecode(json) as List) {
        if (t is! Map) continue;
        final id = (t['id'] as num?)?.toInt(), cal = t['cal'], day = DateTime.tryParse('${t['day']}');
        if (id == null || id <= taken || cal is! String || cal.isEmpty || day == null) continue;
        out.add(WidgetTick(id: id, calendar: cal, day: DateTime(day.year, day.month, day.day), done: t['done'] == true));
      }
      return out..sort((a, b) => a.id.compareTo(b.id));
    } catch (_) {
      return const [];
    }
  }
}

String encodeWidgetPayload(Map<String, Object?> payload) => jsonEncode(payload);
