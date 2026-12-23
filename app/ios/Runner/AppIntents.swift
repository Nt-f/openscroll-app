import AppIntents
import Foundation
import WidgetKit

// What Siri, Shortcuts, Spotlight and the Action button can do with
// OpenScroll. Android's counterpart is LearningFunctions.kt; both read the
// day's learning the app sends its widgets (ios/Shared/LearningStore.swift).

@available(iOS 16.0, *)
struct OpenTodayIntent: AppIntent {
  static let title: LocalizedStringResource = "Open today’s learning"
  static let description = IntentDescription("Opens Today: the date and the day’s learning.")
  static let openAppWhenRun = true

  @MainActor func perform() async throws -> some IntentResult {
    LinkInbox.shared.open("openscroll://today")
    return .result()
  }
}

@available(iOS 16.0, *)
struct ContinueReadingIntent: AppIntent {
  static let title: LocalizedStringResource = "Continue reading"
  static let description = IntentDescription("Opens the place you last read.")
  static let openAppWhenRun = true

  @MainActor func perform() async throws -> some IntentResult {
    LinkInbox.shared.open("openscroll://continue")
    return .result()
  }
}

@available(iOS 16.0, *)
struct SearchLibraryIntent: AppIntent {
  static let title: LocalizedStringResource = "Search the library"
  static let description = IntentDescription("Finds a book by its name.")
  static let openAppWhenRun = true

  @Parameter(title: "Book") var query: String

  @MainActor func perform() async throws -> some IntentResult {
    var link = URLComponents()
    link.scheme = "openscroll"
    link.host = "search"
    link.queryItems = [URLQueryItem(name: "q", value: query)]
    LinkInbox.shared.open(link.url)
    return .result()
  }
}

/// The Bavli's tractates, as lib/core/app_links.dart names them.
@available(iOS 16.0, *)
enum Tractate: String, AppEnum {
  case berachos = "berachos"
  case shabbos = "shabbos"
  case eruvin = "eruvin"
  case pesachim = "pesachim"
  case shekalim = "shekalim"
  case yoma = "yoma"
  case succah = "succah"
  case beitzah = "beitzah"
  case roshHashanah = "rosh_hashanah"
  case taanis = "taanis"
  case megillah = "megillah"
  case moedKatan = "moed_katan"
  case chagigah = "chagigah"
  case yevamos = "yevamos"
  case kesubos = "kesubos"
  case nedarim = "nedarim"
  case nazir = "nazir"
  case sotah = "sotah"
  case gittin = "gittin"
  case kiddushin = "kiddushin"
  case bavaKamma = "bava_kamma"
  case bavaMetzia = "bava_metzia"
  case bavaBasra = "bava_basra"
  case sanhedrin = "sanhedrin"
  case makkos = "makkos"
  case shevuos = "shevuos"
  case avodahZarah = "avodah_zarah"
  case horayos = "horayos"
  case zevachim = "zevachim"
  case menachos = "menachos"
  case chullin = "chullin"
  case bechoros = "bechoros"
  case arachin = "arachin"
  case temurah = "temurah"
  case kereisos = "kereisos"
  case meilah = "meilah"
  case kinnim = "kinnim"
  case tamid = "tamid"
  case middos = "middos"
  case niddah = "niddah"

  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Tractate"
  static let caseDisplayRepresentations: [Tractate: DisplayRepresentation] = [
    .berachos: "Berachos",
    .shabbos: "Shabbos",
    .eruvin: "Eruvin",
    .pesachim: "Pesachim",
    .shekalim: "Shekalim",
    .yoma: "Yoma",
    .succah: "Succah",
    .beitzah: "Beitzah",
    .roshHashanah: "Rosh Hashanah",
    .taanis: "Taanis",
    .megillah: "Megillah",
    .moedKatan: "Moed Katan",
    .chagigah: "Chagigah",
    .yevamos: "Yevamos",
    .kesubos: "Kesubos",
    .nedarim: "Nedarim",
    .nazir: "Nazir",
    .sotah: "Sotah",
    .gittin: "Gittin",
    .kiddushin: "Kiddushin",
    .bavaKamma: "Bava Kamma",
    .bavaMetzia: "Bava Metzia",
    .bavaBasra: "Bava Basra",
    .sanhedrin: "Sanhedrin",
    .makkos: "Makkos",
    .shevuos: "Shevuos",
    .avodahZarah: "Avodah Zarah",
    .horayos: "Horayos",
    .zevachim: "Zevachim",
    .menachos: "Menachos",
    .chullin: "Chullin",
    .bechoros: "Bechoros",
    .arachin: "Arachin",
    .temurah: "Temurah",
    .kereisos: "Kereisos",
    .meilah: "Meilah",
    .kinnim: "Kinnim",
    .tamid: "Tamid",
    .middos: "Middos",
    .niddah: "Niddah",
  ]
}

@available(iOS 16.0, *)
enum DafSide: String, AppEnum {
  case a
  case b
  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Side"
  static let caseDisplayRepresentations: [DafSide: DisplayRepresentation] = [.a: "a", .b: "b"]
}

@available(iOS 16.0, *)
struct OpenDafIntent: AppIntent {
  static let title: LocalizedStringResource = "Open a daf"
  static let description = IntentDescription("Opens a daf of the Talmud Bavli, in the edition you read.")
  static let openAppWhenRun = true

  @Parameter(title: "Tractate") var tractate: Tractate
  @Parameter(title: "Daf", inclusiveRange: (2, 176)) var daf: Int
  @Parameter(title: "Side", default: .a) var side: DafSide

  static var parameterSummary: some ParameterSummary { Summary("Open \(\.$tractate) \(\.$daf)\(\.$side)") }

  @MainActor func perform() async throws -> some IntentResult {
    LinkInbox.shared.open("openscroll://daf/\(tractate.rawValue)/\(daf)\(side.rawValue)")
    return .result()
  }
}

/// One of the programmes followed, and today's portion of it.
@available(iOS 16.0, *)
struct ReadingEntity: AppEntity {
  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Daily learning"
  static let defaultQuery = ReadingQuery()

  // One to a line: Apple's metadata tool reads this source, and cannot read
  // two names in one declaration.
  let id: String
  let name: String
  let reference: String

  var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)", subtitle: "\(reference)") }
}

@available(iOS 16.0, *)
struct ReadingQuery: EntityQuery {
  func suggestedEntities() async throws -> [ReadingEntity] {
    (LearningStore.load()?.day(Date())?.items ?? []).filter { !$0.calendar.isEmpty }
      .map { ReadingEntity(id: $0.calendar, name: $0.name, reference: $0.reference) }
  }

  func entities(for identifiers: [String]) async throws -> [ReadingEntity] {
    try await suggestedEntities().filter { identifiers.contains($0.id) }
  }
}

@available(iOS 16.0, *)
struct MarkLearnedIntent: AppIntent {
  static let title: LocalizedStringResource = "Mark as learned"
  static let description = IntentDescription("Marks today’s portion of a programme as learned.")

  @Parameter(title: "Daily learning") var reading: ReadingEntity

  static var parameterSummary: some ParameterSummary { Summary("Mark \(\.$reading) as learned") }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    LearningStore.mark(reading.id, day: LearningStore.key(for: Date()), done: true)
    WidgetCenter.shared.reloadAllTimelines()
    return .result(dialog: "\(reading.name), \(reading.reference): learned.")
  }
}

@available(iOS 16.0, *)
struct TodaysLearningIntent: AppIntent {
  static let title: LocalizedStringResource = "What’s today’s learning?"
  static let description = IntentDescription("Says today’s learning, and what of it is left.")

  func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
    let items = LearningStore.load()?.day(Date())?.items ?? []
    let left = items.filter { !$0.done }
    let said: String
    if items.isEmpty {
      said = "Open OpenScroll to bring today’s learning up to date."
    } else if left.isEmpty {
      said = "All of today’s learning is done."
    } else {
      said = left.map { "\($0.name): \($0.reference)" }.joined(separator: ". ")
    }
    return .result(value: said, dialog: "\(said)")
  }
}

/// In Spotlight, Siri and the Shortcuts app with nothing to set up.
@available(iOS 16.4, *)
struct OpenScrollShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: TodaysLearningIntent(),
      phrases: ["What’s today’s learning in \(.applicationName)", "What’s left to learn in \(.applicationName)"],
      shortTitle: "Today’s learning", systemImageName: "list.bullet")
    AppShortcut(
      intent: MarkLearnedIntent(),
      phrases: ["Mark \(\.$reading) as learned in \(.applicationName)", "I learned \(\.$reading) in \(.applicationName)"],
      shortTitle: "Mark as learned", systemImageName: "checkmark.circle")
    AppShortcut(
      intent: ContinueReadingIntent(),
      phrases: ["Continue reading in \(.applicationName)", "Continue learning in \(.applicationName)"],
      shortTitle: "Continue reading", systemImageName: "book")
    AppShortcut(
      intent: OpenDafIntent(),
      phrases: ["Open \(\.$tractate) in \(.applicationName)", "Open a daf in \(.applicationName)"],
      shortTitle: "Open a daf", systemImageName: "text.book.closed")
    AppShortcut(
      intent: OpenTodayIntent(),
      phrases: ["Open today in \(.applicationName)", "Open my learning in \(.applicationName)"],
      shortTitle: "Open Today", systemImageName: "calendar")
    AppShortcut(
      intent: SearchLibraryIntent(),
      phrases: ["Search \(.applicationName)", "Find a book in \(.applicationName)"],
      shortTitle: "Search", systemImageName: "magnifyingglass")
  }
}
