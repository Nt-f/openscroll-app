import AppIntents
import SwiftUI
import WidgetKit

// The iPhone and iPad widgets: the luach's date and the day's learning, on
// the Home Screen, in StandBy and on the Lock Screen, and the place last
// read. The app builds everything they say (lib/core/widget_payload.dart), in
// its own language; this side lays it out and picks the day, so the day turns
// at midnight though the app last ran yesterday.

@main
struct OpenScrollWidgetBundle: WidgetBundle {
  var body: some Widget {
    TodayWidget()
    ContinueWidget()
  }
}

/// Ticks a reading from the widget, without opening the app.
struct TickIntent: AppIntent {
  static let title: LocalizedStringResource = "Mark as learned"
  static let isDiscoverable = false

  @Parameter(title: "Programme") var calendar: String
  @Parameter(title: "Day") var day: String
  @Parameter(title: "Learned") var done: Bool

  init() {}
  init(calendar: String, day: String, done: Bool) {
    self.calendar = calendar
    self.day = day
    self.done = done
  }

  func perform() async throws -> some IntentResult {
    LearningStore.mark(calendar, day: day, done: done)
    return .result()
  }
}

struct TodayEntry: TimelineEntry {
  let date: Date
  let payload: Payload?
  var day: LearningDay? { payload?.day(date) }
}

struct TodayProvider: TimelineProvider {
  func placeholder(in context: Context) -> TodayEntry { TodayEntry(date: .now, payload: Sample.payload) }

  func getSnapshot(in context: Context, completion: @escaping (TodayEntry) -> Void) {
    // In the gallery, before the app has been opened, something to see.
    completion(TodayEntry(date: .now, payload: LearningStore.load() ?? (context.isPreview ? Sample.payload : nil)))
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<TodayEntry>) -> Void) {
    let payload = LearningStore.load()
    let calendar = Calendar.current
    let today = calendar.startOfDay(for: .now)
    // Now, and each midnight that a day has been sent for.
    var entries = [TodayEntry(date: .now, payload: payload)]
    for ahead in 1...3 {
      if let midnight = calendar.date(byAdding: .day, value: ahead, to: today) { entries.append(TodayEntry(date: midnight, payload: payload)) }
    }
    completion(Timeline(entries: entries, policy: .atEnd))
  }
}

struct TodayWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "OpenScrollToday", provider: TodayProvider()) { TodayView(entry: $0) }
      .configurationDisplayName("Today’s learning")
      .description("The Hebrew date and today’s learning, ticked as you learn.")
      .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular, .accessoryInline])
      .contentMarginsDisabled()
  }
}

struct ContinueWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "OpenScrollContinue", provider: TodayProvider()) { ContinueView(entry: $0) }
      .configurationDisplayName("Continue reading")
      .description("The place you last read.")
      .supportedFamilies([.systemSmall, .accessoryRectangular])
  }
}

// ── Colours: the app's paper by day and by night, the masthead ink in both ──

private enum Ink {
  static func paired(_ light: UInt32, _ dark: UInt32) -> Color {
    Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(dark) : UIColor(light) })
  }
  static let masthead = Color(UIColor(0x1D1A16)), cream = Color(UIColor(0xF4ECDC)), gold = Color(UIColor(0xE6C983))
  static let paper = paired(0xFCFAF4, 0x221D18), text = paired(0x1D1A16, 0xEDE6D8)
  static let muted = paired(0x6B6358, 0xA89C88), accent = paired(0x7A2E2A, 0xD9B36A)
}

private extension UIColor {
  convenience init(_ rgb: UInt32) {
    self.init(red: CGFloat(rgb >> 16 & 0xFF) / 255, green: CGFloat(rgb >> 8 & 0xFF) / 255, blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
  }
}

private func url(_ link: String) -> URL { URL(string: link) ?? URL(string: "openscroll://today")! }

// ── Today ──

struct TodayView: View {
  let entry: TodayEntry
  @Environment(\.widgetFamily) private var family

  var body: some View {
    content
      .environment(\.layoutDirection, entry.payload?.rtl == true ? .rightToLeft : .leftToRight)
      .containerBackground(for: .widget) { Ink.paper }
  }

  @ViewBuilder private var content: some View {
    switch family {
    case .accessoryCircular: circular
    case .accessoryRectangular: rectangular
    case .accessoryInline: inline
    case .systemSmall: small
    default: list
    }
  }

  private var emptyWord: String {
    guard let day = entry.day else { return entry.payload?.openApp ?? "OpenScroll" }
    return day.status
  }

  private var masthead: some View {
    VStack(alignment: .leading, spacing: 1) {
      HStack {
        Text(entry.day?.civil ?? "").font(.system(size: 9, weight: .bold)).kerning(0.8).foregroundStyle(Ink.gold)
        Spacer(minLength: 4)
        if family != .systemSmall { Text(entry.day?.count ?? "").font(.system(size: 11)).foregroundStyle(Ink.cream.opacity(0.8)) }
      }
      Text((entry.day?.hebrew).flatMap { $0.isEmpty ? nil : $0 } ?? "OpenScroll")
        .font(.system(size: family == .systemSmall ? 18 : 21, weight: .bold, design: .serif)).foregroundStyle(Ink.cream)
        // On the right whichever way the rest runs: it is Hebrew.
        .frame(maxWidth: .infinity, alignment: entry.payload?.rtl == true ? .leading : .trailing)
    }
    .lineLimit(1).minimumScaleFactor(0.7)
    .padding(.horizontal, 14).padding(.top, 11).padding(.bottom, 8)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Ink.masthead)
  }

  private var small: some View {
    VStack(alignment: .leading, spacing: 0) {
      masthead
      Spacer(minLength: 4)
      if let next = entry.day?.next {
        HStack(alignment: .top, spacing: 6) {
          VStack(alignment: .leading, spacing: 1) {
            Text(next.name).font(.system(size: 11)).foregroundStyle(Ink.muted).lineLimit(1)
            Text(next.reference).font(.system(size: 15, weight: .bold, design: .serif)).foregroundStyle(Ink.text).lineLimit(2).minimumScaleFactor(0.8)
          }
          Spacer(minLength: 0)
          Tick(reading: next, entry: entry)
        }
        .padding(.horizontal, 14)
      } else {
        Text(emptyWord).font(.system(size: 13)).foregroundStyle(Ink.accent).lineLimit(3).padding(.horizontal, 14)
      }
      Spacer(minLength: 8)
    }
    .widgetURL(url(entry.day?.next?.link ?? "openscroll://today"))
  }

  private var list: some View {
    let items = entry.day?.items ?? []
    let shown = items.prefix(family == .systemLarge ? 9 : 3)
    return VStack(alignment: .leading, spacing: 0) {
      masthead
      VStack(alignment: .leading, spacing: family == .systemLarge ? 9 : 4) {
        ForEach(shown) { reading in
          HStack(spacing: 8) {
            Tick(reading: reading, entry: entry)
            Link(destination: url(reading.link)) {
              HStack(spacing: 8) {
                Text(reading.name).font(.system(size: 12)).foregroundStyle(Ink.muted).lineLimit(1)
                Spacer(minLength: 4)
                Text(reading.reference).font(.system(size: 14, weight: .bold, design: .serif)).foregroundStyle(Ink.text).lineLimit(1).minimumScaleFactor(0.8)
              }
            }
          }
        }
        HStack {
          if items.count > shown.count { Text("+\(items.count - shown.count)").foregroundStyle(Ink.muted) }
          if !emptyWord.isEmpty { Text(emptyWord).foregroundStyle(Ink.accent) }
          Spacer(minLength: 0)
          if let reviews = entry.day?.reviews, !reviews.isEmpty { Text(reviews).foregroundStyle(Ink.accent) }
        }
        .font(.system(size: 11)).lineLimit(1)
      }
      .padding(.horizontal, 14).padding(.top, 7)
      Spacer(minLength: 0)
    }
    .widgetURL(url("openscroll://today"))
  }

  // The Lock Screen.

  private var circular: some View {
    let total = entry.day?.items.count ?? 0, learned = entry.day?.learned ?? 0
    return Gauge(value: Double(learned), in: 0...Double(max(total, 1))) {
      Image(systemName: "book")
    } currentValueLabel: {
      if total > 0 && learned == total { Image(systemName: "checkmark") } else { Text("\(learned)/\(total)") }
    }
    .gaugeStyle(.accessoryCircularCapacity)
    .accessibilityLabel(entry.day?.count ?? "OpenScroll")
    .widgetURL(url("openscroll://today"))
  }

  private var rectangular: some View {
    VStack(alignment: .leading, spacing: 1) {
      Text(entry.day?.hebrew ?? "OpenScroll").font(.caption2).widgetAccentable()
      if let next = entry.day?.next {
        Text(next.reference).font(.system(.headline, design: .serif)).minimumScaleFactor(0.8)
        Text(next.name).font(.caption2).foregroundStyle(.secondary)
      } else {
        Text(emptyWord).font(.caption)
      }
    }
    .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
    .widgetURL(url(entry.day?.next?.link ?? "openscroll://today"))
  }

  private var inline: some View {
    Text(entry.day?.next.map { "\($0.name): \($0.reference)" } ?? (emptyWord.isEmpty ? "OpenScroll" : emptyWord))
      .widgetURL(url(entry.day?.next?.link ?? "openscroll://today"))
  }
}

/// A reading's circle: a tap learns it, or takes that back.
struct Tick: View {
  let reading: Reading
  let entry: TodayEntry

  private var mark: some View {
    Image(systemName: reading.done ? "checkmark.circle.fill" : "circle")
      .font(.system(size: 17)).foregroundStyle(Ink.accent).contentShape(Rectangle())
  }

  var body: some View {
    if reading.calendar.isEmpty {
      mark
    } else {
      Button(intent: TickIntent(calendar: reading.calendar, day: LearningStore.key(for: entry.date), done: !reading.done)) { mark }
        .buttonStyle(.plain)
        .accessibilityLabel("\(entry.payload?.markLearned ?? ""): \(reading.name)")
        .accessibilityAddTraits(reading.done ? .isSelected : [])
    }
  }
}

// ── The place last read ──

struct ContinueView: View {
  let entry: TodayEntry
  @Environment(\.widgetFamily) private var family

  private var title: String { entry.payload?.placeTitle ?? "OpenScroll" }

  /// Not said twice when the title begins with it.
  private var book: String? {
    guard let book = entry.payload?.placeBook, !book.isEmpty, !title.hasPrefix(book) else { return nil }
    return book
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      if family == .systemSmall {
        Image(systemName: "book.fill").foregroundStyle(Ink.accent)
        Spacer(minLength: 0)
      }
      Text((entry.payload?.continueWord).flatMap { $0.isEmpty ? nil : $0 } ?? "Continue")
        .font(.caption2.weight(.semibold)).foregroundStyle(family == .systemSmall ? Ink.accent : .primary).widgetAccentable()
      Text(title).font(.system(.headline, design: .serif)).lineLimit(family == .systemSmall ? 3 : 1).minimumScaleFactor(0.8)
      if let book { Text(book).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    .environment(\.layoutDirection, entry.payload?.rtl == true ? .rightToLeft : .leftToRight)
    .containerBackground(for: .widget) { Ink.paper }
    .widgetURL(url("openscroll://continue"))
  }
}

/// What the gallery shows before the app has been opened.
private enum Sample {
  static var payload: Payload {
    func item(_ cal: String, _ name: String, _ ref: String, _ done: Bool) -> [String: Any] { ["cal": cal, "name": name, "ref": ref, "done": done] }
    let day: [String: Any] = [
      "hebrew": "י״ג טבת תשפ״ז", "civil": "TODAY", "count": "1 of 3 learned",
      "items": [item("a", "Daf Yomi", "Menachos 22", true), item("b", "Mishnah Yomis", "Avos 3:1-2", false), item("c", "Rambam", "Shabbos 5", false)],
    ]
    return Payload(["v": 1, "markLearned": "Mark as learned", "continueWord": "Continue", "days": [LearningStore.key(for: .now): day],
                    "continue": ["title": "Berachos 20b", "book": "Berachos"]])
  }
}
