import Foundation

/// An emoji or symbol the picker offers.
public struct Symbol: Equatable, Sendable {
  /// What gets pasted, e.g. "😀" or "→".
  public let value: String
  /// Lowercase, e.g. "grinning face" or "rightwards arrow".
  public let name: String
  public let isEmoji: Bool
  /// The words of `name` and then of the keywords, for matching. `start` is the word's
  /// character offset in `name`, nil for a keyword.
  let words: [(text: String, start: Int?)]

  public init(_ value: String, name: String, isEmoji: Bool, keywords: String = "") {
    self.value = value
    self.name = name.lowercased()
    self.isEmoji = isEmoji
    words = Self.split(self.name) + Self.split(keywords.lowercased()).map { ($0.text, nil) }
  }

  public static func == (a: Symbol, b: Symbol) -> Bool {
    a.value == b.value && a.name == b.name && a.isEmoji == b.isEmoji
  }

  /// "U+2192" for a single code point, "" for a sequence like a flag.
  public var codePoint: String {
    let scalars = value.unicodeScalars.filter { $0.value != 0xFE0F }
    guard scalars.count == 1, let scalar = scalars.first else { return "" }
    return String(format: "U+%04X", scalar.value)
  }

  /// Runs of letters, digits and apostrophes, with their character offsets.
  static func split(_ text: String) -> [(text: String, start: Int?)] {
    var out: [(text: String, start: Int?)] = []
    var word = ""
    var start = 0
    for (i, c) in text.enumerated() {
      if c.isLetter || c.isNumber || c == "'" || c == "’" {
        if word.isEmpty { start = i }
        word.append(c)
      } else if !word.isEmpty {
        out.append((word, start))
        word = ""
      }
    }
    if !word.isEmpty { out.append((word, start)) }
    return out
  }
}

public enum Symbols {
  /// Emoji names macOS ships for its own emoji picker: `{"😀": "grinning face", …}`,
  /// including sequences like flags and families. Private, so `emoji` falls back to
  /// Unicode names when it is gone.
  public static let appleNames = URL(
    fileURLWithPath:
      "/System/Library/PrivateFrameworks/CoreEmoji.framework/Resources/en.lproj/AppleName.strings"
  )

  /// Every emoji, then every symbol that is not also an emoji, each in code point order.
  public static func all(appleNames url: URL = appleNames) -> [Symbol] {
    let names =
      (try? Data(contentsOf: url)).flatMap {
        try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: String]
      } ?? [:]
    let emoji = names.isEmpty ? unicodeEmoji() : emoji(names)
    // Strings compare canonically, so this also drops Ω OHM SIGN after Ω OMEGA.
    var taken = Set(emoji.map { $0.value.replacingOccurrences(of: "\u{FE0F}", with: "") })
    return emoji + symbols().filter { taken.insert($0.value).inserted }
  }

  /// Emoji from a value → name table, in code point order.
  public static func emoji(_ names: [String: String]) -> [Symbol] {
    names.map { Symbol($0.key, name: $0.value.lowercased(), isEmoji: true) }
      .sorted { $0.value.unicodeScalars.lexicographicallyPrecedes($1.value.unicodeScalars) }
  }

  /// Single code point emoji named by Unicode, for when macOS's names are missing.
  static func unicodeEmoji() -> [Symbol] {
    (0x2300...0x1FAFF).compactMap { code in
      guard let scalar = Unicode.Scalar(code), scalar.properties.isEmojiPresentation,
        let name = scalar.properties.name
      else { return nil }
      return Symbol(String(scalar), name: name.lowercased(), isEmoji: true)
    }
  }

  /// Arrows, math, currency, punctuation, Greek, shapes and the like, named by Unicode.
  static func symbols() -> [Symbol] {
    blocks.flatMap { $0 }.compactMap { code in
      guard let scalar = Unicode.Scalar(code), let name = scalar.properties.name,
        !skipped.contains(scalar.properties.generalCategory)
      else { return nil }
      let lower = name.lowercased()
      guard let key = keys[code] else { return Symbol(String(scalar), name: lower, isEmoji: false) }
      return Symbol(
        String(scalar), name: "\(key.name) (\(lower))", isEmoji: false, keywords: key.keywords)
    }
  }

  private static let blocks: [ClosedRange<UInt32>] = [
    0xA1...0xBF, 0xD7...0xD7, 0xF7...0xF7,  // Latin-1 punctuation and signs
    0x391...0x3C9,  // Greek
    0x2010...0x205E,  // general punctuation
    0x2070...0x209C,  // superscripts and subscripts
    0x20A0...0x20C0,  // currency
    0x2100...0x218B,  // letterlike, number forms
    0x2190...0x23FF,  // arrows, math operators, technical (⌘ ⌥ ⎋)
    0x2460...0x27FF,  // enclosed, box drawing, shapes, misc symbols, dingbats
    0x2900...0x2BFF,  // more arrows, math and symbols
  ]

  private static let skipped: Set<Unicode.GeneralCategory> = [
    .spaceSeparator, .format, .control, .unassigned, .privateUse, .surrogate,
  ]

  /// Mac key symbols, whose Unicode names don't say so.
  private static let keys: [UInt32: (name: String, keywords: String)] = [
    0x2318: ("command key", "cmd"), 0x2325: ("option key", "opt alt"), 0x21E7: ("shift key", ""),
    0x2303: ("control key", "ctrl"), 0x238B: ("escape key", "esc"),
    0x21A9: ("return key", "enter"), 0x23CE: ("return key", "enter"),
    0x232B: ("delete key", "backspace"), 0x2326: ("forward delete key", ""),
    0x21E5: ("tab key", ""), 0x21EA: ("caps lock key", ""), 0x23CF: ("eject key", ""),
    0x2423: ("space key", ""),
  ]

  /// The entries whose name has a word starting with each word of `query`, best first:
  /// whole words before prefixes, a match on the first word, then `recent` ones, then
  /// shorter names. Each comes with the offsets of matched characters in its name. A
  /// query that is the symbol itself or its code point, like `u+2192`, finds it too.
  public static func search(_ query: String, in symbols: [Symbol], recent: [String] = [])
    -> [(symbol: Symbol, matches: [Int])]
  {
    let rank = Dictionary(recent.enumerated().map { ($1, $0) }) { first, _ in first }
    let text = query.trimmingCharacters(in: .whitespaces)
    if text.isEmpty {
      let recents = symbols.filter { rank[$0.value] != nil }
        .sorted { rank[$0.value]! < rank[$1.value]! }
      return (recents + symbols.filter { rank[$0.value] == nil }).map { ($0, []) }
    }
    let exact = symbols.filter {
      $0.value == text || $0.value == text + "\u{FE0F}"
        || $0.codePoint.lowercased() == text.lowercased()
    }
    let terms = Symbol.split(text.lowercased())
    let scored = symbols.compactMap { symbol -> (Symbol, Int, [Int])? in
      guard !terms.isEmpty, let (score, matches) = match(terms, symbol) else { return nil }
      return (symbol, score, matches)
    }
    let sorted = scored.sorted { a, b in
      if a.1 != b.1 { return a.1 > b.1 }
      let ra = rank[a.0.value] ?? .max
      let rb = rank[b.0.value] ?? .max
      if ra != rb { return ra < rb }
      return a.0.name.count < b.0.name.count
    }
    let found = exact.map { ($0, [Int]()) }
    return found + sorted.filter { s in !exact.contains(s.0) }.map { ($0.0, $0.2) }
  }

  /// Every term must start a different word of the name or keywords.
  private static func match(_ terms: [(text: String, start: Int?)], _ symbol: Symbol)
    -> (Int, [Int])?
  {
    var used = Set<Int>()
    var score = 0
    var matches: [Int] = []
    for term in terms.map(\.text) {
      // Without its last letter a long term still matches, so `smile` finds smiling.
      let stem = term.count >= 4 ? String(term.dropLast()) : term
      let candidates = symbol.words.indices.filter {
        !used.contains($0) && symbol.words[$0].text.hasPrefix(stem)
      }
      // A whole word beats a prefix, a prefix beats a stem, so `pi` finds π before pig.
      let ranked = candidates.map { i -> (Int, Int) in
        let word = symbol.words[i].text
        return (i, word == term ? 3 : word.hasPrefix(term) ? 1 : 0)
      }
      guard let (best, points) = ranked.max(by: { $0.1 < $1.1 }) else { return nil }
      used.insert(best)
      score += points
      let length = points > 0 ? term.count : stem.count
      if let start = symbol.words[best].start { matches += start..<(start + length) }
    }
    if used.contains(0) { score += 1 }
    return (score, matches.sorted())
  }
}
