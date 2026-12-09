import Foundation
import NaturalLanguage

/// Why `translate`'s arguments don't name a language pair.
public enum LanguageError: Error, Equatable, CustomStringConvertible {
  case missing
  case unknown(String)
  case same(String)

  public var description: String {
    switch self {
    case .missing: "give the languages: [from] <to>, like de en or fr"
    case .unknown(let word): "no language “\(word)”"
    case .same(let id): "\(Languages.name(id)) twice"
    }
  }
}

/// Languages named by code (`de`, `pt-PT`) among the identifiers the translator supports.
public enum Languages {
  /// The supported identifier `word` names. A bare code picks the plain language,
  /// `de` over `de-CH`; a full identifier like `de-CH` picks that variant.
  public static func lookup(_ word: String, in supported: [String]) -> String? {
    let key = fold(word.replacingOccurrences(of: "_", with: "-"))
    if let exact = supported.first(where: { fold($0) == key }) { return exact }
    let matches = supported.filter { id in
      let code = Locale.Language(identifier: id).languageCode?.identifier ?? id
      return fold(code) == key
    }
    return matches.first { !$0.contains("-") } ?? matches.first
  }

  /// The English name, like "German" or "German (Switzerland)".
  public static func name(_ id: String) -> String {
    Locale(identifier: "en").localizedString(forIdentifier: id) ?? id
  }

  /// Whether `a` and `b` are the same language in the same script: `de` and `de-CH` are,
  /// `zh` and `zh-TW` are not.
  public static func same(_ a: String, _ b: String) -> Bool {
    let a = maximal(a)
    let b = maximal(b)
    return a.languageCode == b.languageCode && a.script == b.script
  }

  /// `id` with its script and region filled in, like `de-Latn-DE` for `de`.
  private static func maximal(_ id: String) -> Locale.Language {
    Locale.Language(identifier: Locale.Language(identifier: id).maximalIdentifier)
  }

  /// The language of `text` among `candidates`, nil when it can't tell.
  public static func detect(_ text: String, among candidates: [String]) -> String? {
    let recognizer = NLLanguageRecognizer()
    recognizer.languageConstraints = Array(Set(candidates.map(natural)))
    recognizer.processString(text)
    guard let found = recognizer.dominantLanguage else { return nil }
    let matches = candidates.filter { same($0, found.rawValue) }
    return matches.first { !$0.contains("-") } ?? matches.first
  }

  /// NaturalLanguage's name for `id`: the bare code, but Chinese by script.
  static func natural(_ id: String) -> NLLanguage {
    let language = maximal(id)
    let code = language.languageCode?.identifier ?? id
    guard code == "zh" else { return NLLanguage(rawValue: code) }
    return language.script == .hanTraditional ? .traditionalChinese : .simplifiedChinese
  }

  private static func fold(_ text: String) -> String {
    text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
  }
}

/// `translate [from] <to>`: a target and maybe a source, as supported identifiers.
public struct LanguagePair: Equatable, Sendable {
  public var source: String?
  public var target: String

  public init(source: String? = nil, target: String) {
    self.source = source
    self.target = target
  }

  /// Which way to translate a text.
  public enum Direction: Equatable, Sendable {
    case translate(from: String, to: String)
    /// The text is in the target already and there is no source to flip to.
    case already(String)
    /// No source given and the text's language is unclear.
    case unknown
  }

  /// Leading languages and the text after them: the first word is the target, or the
  /// source when the second word is a language too. `en de Krankenhaus` is English and
  /// German with the text "Krankenhaus".
  public static func parse(_ text: String, supported: [String]) throws(LanguageError)
    -> (pair: LanguagePair, text: String)
  {
    guard case let (first, afterFirst)? = word(Substring(text)) else { throw .missing }
    guard let id = Languages.lookup(first, in: supported) else { throw .unknown(first) }
    var pair = LanguagePair(target: id)
    var rest = afterFirst
    if case let (second, afterSecond)? = word(afterFirst),
      let target = Languages.lookup(second, in: supported)
    {
      if Languages.same(id, target) { throw .same(id) }
      pair = LanguagePair(source: id, target: target)
      rest = afterSecond
    }
    return (pair, rest.trimmingCharacters(in: .whitespacesAndNewlines))
  }

  /// The first word of `text` and what follows it.
  private static func word(_ text: Substring) -> (String, Substring)? {
    let start = text.drop(while: \.isWhitespace)
    guard !start.isEmpty else { return nil }
    let word = start.prefix { !$0.isWhitespace }
    return (String(word), start[word.endIndex...])
  }

  /// The way to translate text detected as `detected`: a pair flips when the text is in its
  /// target, a lone target needs the text in another language.
  public func direction(detected: String?) -> Direction {
    if let source {
      if let detected, Languages.same(detected, target) {
        return .translate(from: target, to: source)
      }
      return .translate(from: source, to: target)
    }
    guard let detected else { return .unknown }
    if Languages.same(detected, target) { return .already(target) }
    return .translate(from: detected, to: target)
  }

  /// `direction(detected:)` for `text`, telling only source from target when both are given.
  public func direction(for text: String, supported: [String]) -> Direction {
    let candidates = source.map { [$0, target] } ?? supported
    return direction(detected: Languages.detect(text, among: candidates))
  }
}
