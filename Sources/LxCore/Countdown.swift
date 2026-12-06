import Foundation

/// A timer typed in the launcher, like `10m tea`.
public struct TimerSpec: Equatable, Sendable {
  public let seconds: Int
  public let label: String

  public init(seconds: Int, label: String) {
    self.seconds = seconds
    self.label = label
  }
}

public enum Countdown {
  private static let units: [String: Int] = [
    "h": 3600, "hr": 3600, "hrs": 3600, "hour": 3600, "hours": 3600,
    "m": 60, "min": 60, "mins": 60, "minute": 60, "minutes": 60,
    "s": 1, "sec": 1, "secs": 1, "second": 1, "seconds": 1,
  ]

  /// Reads a duration from the start of `text` and takes the rest as the label: `10m tea`,
  /// `1h30m`, `1h 30m`, `10 min`, `1.5h`. A bare number means minutes, or the next smaller
  /// unit after one, so `1h30` and `1m 30` work too. nil without a duration of at least 1s.
  public static func parse(_ text: String) -> TimerSpec? {
    let words = text.split(whereSeparator: \.isWhitespace)
    var total = 0.0
    var bare = 60
    var index = 0
    while index < words.count {
      var word = String(words[index])
      var used = 1
      if index + 1 < words.count, word.allSatisfy(isNumeric),
        units[words[index + 1].lowercased()] != nil
      {
        word += words[index + 1]
        used = 2
      }
      guard let seconds = seconds(in: word, bare: &bare) else { break }
      total += seconds
      index += used
    }
    let rounded = Int(total.rounded())
    guard index > 0, rounded >= 1 else { return nil }
    let label =
      index < words.count
      ? String(text[words[index].startIndex...]).trimmingCharacters(in: .whitespaces) : ""
    return TimerSpec(seconds: rounded, label: label)
  }

  /// A duration as typed, like `1h 30m` or `45s`.
  public static func format(_ seconds: Int) -> String {
    let parts = [(seconds / 3600, "h"), (seconds % 3600 / 60, "m"), (seconds % 60, "s")]
      .filter { $0.0 > 0 }.map { "\($0.0)\($0.1)" }
    return parts.isEmpty ? "0s" : parts.joined(separator: " ")
  }

  /// Time left on a clock, like `4:05` or `1:02:03`; never negative.
  public static func clock(_ seconds: Int) -> String {
    let s = max(0, seconds)
    let (h, m, rest) = (s / 3600, s % 3600 / 60, s % 60)
    return h > 0
      ? String(format: "%d:%02d:%02d", h, m, rest) : String(format: "%d:%02d", m, rest)
  }

  private static func isNumeric(_ c: Character) -> Bool { c.isASCII && (c.isNumber || c == ".") }

  /// Seconds in one word like `10m`, `1h30m`, `1h30` or `5`. `bare` is the unit a number
  /// without one means; it steps down after each unit.
  private static func seconds(in word: String, bare: inout Int) -> Double? {
    var rest = Substring(word)
    var total = 0.0
    while !rest.isEmpty {
      let number = rest.prefix(while: isNumeric)
      guard !number.isEmpty, let value = Double(number) else { return nil }
      rest = rest.dropFirst(number.count)
      let name = rest.prefix(while: \.isLetter)
      rest = rest.dropFirst(name.count)
      let unit: Int
      if name.isEmpty {
        guard rest.isEmpty else { return nil }
        unit = bare
      } else {
        guard let known = units[name.lowercased()] else { return nil }
        unit = known
      }
      total += value * Double(unit)
      bare = max(1, unit / 60)
    }
    return total
  }
}
