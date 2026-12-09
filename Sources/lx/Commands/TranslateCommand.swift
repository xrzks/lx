import AppKit
import LxCore
import Translation

/// `translate [from] <to>`: translates the text typed in the mode on-device, as you type.
/// One language is the target and the source is detected; with two, text in the target
/// goes the other way. Without languages the query starts with them, like
/// `en de Krankenhaus`. ↵ pastes the translation, ⌘↵ copies it.
final class TranslateCommand: ModeCommand {
  let id = "translate"
  let name = "translate"
  var prompt: String {
    guard let pair else { return "translate ›" }
    return "translate \(pair.source ?? "auto") → \(pair.target) ›"
  }
  var placeholder: String { pair == nil ? "[from] <to>, like de en or fr" : "text" }
  private(set) lazy var icon: NSImage? = Icon.symbol("translate")

  private var pair: LanguagePair?
  /// Identifiers the translator supports, like `de` or `pt-PT`, once loaded.
  private var supported: [String]?
  /// The last translation and the text it is of.
  private var result: (text: String, translation: String)?
  /// A language pack is missing, so ↵ opens Language & Region to download it.
  private var missing = false
  private var session: (from: String, to: String, session: TranslationSession)?

  static let settings = URL(
    string: "x-apple.systempreferences:com.apple.Localization-Settings.extension")!

  init() {
    Task { _ = await languages() }
  }

  func run(_ argument: String) -> Action {
    pair = nil
    guard let supported, case let (pair, text)? = try? parse(argument, supported: supported) else {
      return .enter(self, query: argument)
    }
    self.pair = pair
    return .enter(self, query: text)
  }

  func output(for query: String) async -> Output {
    let supported = await languages()
    let pair: LanguagePair
    let text: String
    do {
      (pair, text) = try parse(query, supported: supported)
    } catch {
      return query.trimmingCharacters(in: .whitespaces).isEmpty ? .none : .text("\(error)")
    }
    guard !text.isEmpty else {
      guard self.pair == nil else { return .none }
      let from = pair.source.map(Languages.name) ?? "detected"
      return .text("translates from \(from) into \(Languages.name(pair.target))")
    }
    return .text(await translate(text, pair: pair, supported: supported))
  }

  func submit(_ query: String, row: Int) -> Action {
    guard let supported, case let (pair, text)? = try? parse(query, supported: supported) else {
      return .stay
    }
    guard !text.isEmpty else {
      guard self.pair == nil else { return .stay }
      self.pair = pair
      return .setQuery("")
    }
    if missing { return .open(Self.settings) }
    return deliver(text, pair: pair) { .paste([$0 as NSString]) }
  }

  func actions(_ query: String, row: Int) -> [CommandAction] {
    guard let supported, case let (pair, text)? = try? parse(query, supported: supported),
      !text.isEmpty
    else { return [] }
    if missing {
      return [CommandAction(title: "open Language & Region", key: .enter) { .open(Self.settings) }]
    }
    return [
      CommandAction(title: "paste", key: .enter) { [weak self] in
        self?.submit(query, row: row) ?? .stay
      },
      CommandAction(title: "copy", key: .command("↵")) { [weak self] in
        self?.deliver(text, pair: pair) { .copy($0) } ?? .stay
      },
    ]
  }

  /// The languages and text of `query`: the set pair and all of it, or the languages it
  /// starts with and the rest.
  private func parse(_ query: String, supported: [String]) throws(LanguageError)
    -> (pair: LanguagePair, text: String)
  {
    if let pair { return (pair, query.trimmingCharacters(in: .whitespacesAndNewlines)) }
    return try LanguagePair.parse(query, supported: supported)
  }

  /// `action` with the translation of `text`, translating it first if typing outran it.
  private func deliver(
    _ text: String, pair: LanguagePair, _ action: @escaping (String) -> Action
  ) -> Action {
    if let result, result.text == text { return action(result.translation) }
    return .wait { [weak self] in
      guard let self else { return .stay }
      let shown = await self.translate(text, pair: pair, supported: await self.languages())
      guard let result = self.result, result.text == text else { return .show(shown) }
      return action(result.translation)
    }
  }

  /// The translation of `text`, or why there is none.
  private func translate(_ text: String, pair: LanguagePair, supported: [String]) async -> String {
    missing = false
    let (from, to): (String, String)
    switch pair.direction(for: text, supported: supported) {
    case .translate(let source, let target): (from, to) = (source, target)
    case .already(let target): return "already \(Languages.name(target))"
    case .unknown: return "can't tell the language, give it: translate <from> \(pair.target)"
    }
    let source = Locale.Language(identifier: from)
    let target = Locale.Language(identifier: to)
    switch await LanguageAvailability().status(from: source, to: target) {
    case .installed: break
    case .supported:
      missing = true
      return "\(Languages.name(from)) → \(Languages.name(to)) isn't downloaded; "
        + "↵ opens Language & Region, add it under Translation Languages"
    default:
      return "can't translate \(Languages.name(from)) into \(Languages.name(to))"
    }
    let session =
      self.session.flatMap { $0.from == from && $0.to == to ? $0.session : nil }
      ?? TranslationSession(installedSource: source, target: target)
    self.session = (from, to, session)
    do {
      let translation = try await session.translate(text).targetText
      if !Task.isCancelled { result = (text, translation) }
      return translation
    } catch {
      return error.localizedDescription
    }
  }

  private func languages() async -> [String] {
    if let supported { return supported }
    let found = await LanguageAvailability().supportedLanguages.map(\.minimalIdentifier)
    supported = found
    return found
  }
}
