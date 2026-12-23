import Foundation

/// The day's learning as the app last sent it out (lib/core/widget_payload.dart),
/// and the ticks made on it outside the app: by the widgets and by App
/// Intents. In the app group the app and its widgets share. Android has the
/// same in Learning.kt.
enum LearningStore {
  static let group = "group.ink.openscroll"
  private static let payloadKey = "openscroll.today"

  // Written only here, never by the app, which keeps the last it has taken in
  // under `takenKey`: neither side can lose what the other wrote.
  private static let ticksKey = "openscroll.ticks"
  private static let takenKey = "openscroll.ticks.taken"

  static var defaults: UserDefaults? { UserDefaults(suiteName: group) }

  static func load(_ defaults: UserDefaults? = LearningStore.defaults) -> Payload? {
    guard let object = object(defaults) else { return nil }
    return Payload(object)
  }

  private static func object(_ defaults: UserDefaults?) -> [String: Any]? {
    guard let text = defaults?.string(forKey: payloadKey),
      let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
      object["v"] as? Int == 1
    else { return nil }
    return object
  }

  /// "2026-12-22", by the device's own calendar day whatever calendar it is
  /// set to show.
  static func key(for date: Date) -> String {
    var gregorian = Calendar(identifier: .gregorian)
    gregorian.timeZone = .current
    let c = gregorian.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
  }

  /// Ticks `calendar`'s learning of `day`, or unticks it: noted for the app to
  /// take in when it next runs, and shown at once. False when that day has no
  /// such learning, or it is so already.
  @discardableResult
  static func mark(_ calendar: String, day: String, done: Bool, in defaults: UserDefaults? = LearningStore.defaults) -> Bool {
    guard let defaults, var payload = object(defaults),
      var days = payload["days"] as? [String: Any],
      var entry = days[day] as? [String: Any],
      var items = entry["items"] as? [[String: Any]],
      let at = items.firstIndex(where: { $0["cal"] as? String == calendar }),
      (items[at]["done"] as? Bool ?? false) != done
    else { return false }

    items[at]["done"] = done
    let learned = items.filter { $0["done"] as? Bool ?? false }.count
    entry["items"] = items
    entry["done"] = learned
    if let counts = entry["counts"] as? [String], counts.indices.contains(learned) { entry["count"] = counts[learned] }
    let next = items.first { !($0["done"] as? Bool ?? false) }
    entry["next"] = next ?? NSNull()
    entry["status"] = next == nil ? (payload["allDone"] as? String ?? "") : ""
    days[day] = entry
    payload["days"] = days

    let taken = Int64(defaults.string(forKey: takenKey) ?? "") ?? 0
    let before = (defaults.string(forKey: ticksKey)).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [[String: Any]] } ?? []
    var waiting = before.filter { identifier($0) > taken }
    // The clock, but never backwards.
    let last = waiting.map(identifier).max() ?? taken
    let id = max(Int64(Date().timeIntervalSince1970 * 1000), last + 1)
    waiting.append(["id": id, "cal": calendar, "day": day, "done": done])
    guard let ticks = text(waiting), let shown = text(payload) else { return false }
    defaults.set(ticks, forKey: ticksKey)
    defaults.set(shown, forKey: payloadKey)
    return true
  }

  private static func identifier(_ tick: [String: Any]) -> Int64 { (tick["id"] as? NSNumber)?.int64Value ?? 0 }

  private static func text(_ object: Any) -> String? {
    (try? JSONSerialization.data(withJSONObject: object)).flatMap { String(data: $0, encoding: .utf8) }
  }
}

struct Reading: Identifiable, Hashable {
  /// The programme; empty in what an earlier version of the app sent, which
  /// cannot then be ticked from here.
  let calendar: String
  let name, reference, link: String
  let done: Bool
  var id: String { calendar.isEmpty ? link : calendar }

  init?(_ o: [String: Any]) {
    guard let name = o["name"] as? String else { return nil }
    self.name = name
    calendar = o["cal"] as? String ?? ""
    reference = o["ref"] as? String ?? ""
    link = o["link"] as? String ?? "openscroll://today"
    done = o["done"] as? Bool ?? false
  }
}

struct LearningDay {
  let hebrew, civil, count, status, reviews: String
  let items: [Reading]
  var learned: Int { items.filter(\.done).count }
  var next: Reading? { items.first { !$0.done } }

  init(_ o: [String: Any]) {
    hebrew = o["hebrew"] as? String ?? ""
    civil = o["civil"] as? String ?? ""
    count = o["count"] as? String ?? ""
    status = o["status"] as? String ?? ""
    reviews = o["reviews"] as? String ?? ""
    items = (o["items"] as? [[String: Any]] ?? []).compactMap(Reading.init)
  }
}

struct Payload {
  let rtl: Bool
  let heading, openApp, markLearned, continueWord: String
  let days: [String: LearningDay]
  let placeTitle, placeBook: String?

  init(_ o: [String: Any]) {
    rtl = o["rtl"] as? Bool ?? false
    heading = o["heading"] as? String ?? ""
    openApp = o["openApp"] as? String ?? ""
    markLearned = o["markLearned"] as? String ?? ""
    continueWord = o["continueWord"] as? String ?? ""
    days = (o["days"] as? [String: [String: Any]] ?? [:]).mapValues(LearningDay.init)
    let place = o["continue"] as? [String: Any]
    placeTitle = place?["title"] as? String
    placeBook = place?["book"] as? String
  }

  func day(_ date: Date) -> LearningDay? { days[LearningStore.key(for: date)] }
}
