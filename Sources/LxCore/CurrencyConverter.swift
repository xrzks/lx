import Foundation

/// Converts money like `100 usd to chf`, `$20 in €` or `5*12 eur as gbp` with the European
/// Central Bank's daily reference rates: an amount (any calculator expression) with a currency
/// code or symbol before or after it, `to`, `in` or `as`, and a currency. A leading `=` is
/// allowed, as with the calculator.
public enum CurrencyConverter {
  /// The ECB's reference rates, published on working days around 16:00 CET.
  public static let source = URL(
    string: "https://www.ecb.europa.eu/stats/eurofxref/eurofxref-daily.xml")!

  public struct Rates: Equatable, Sendable {
    /// The day the rates were set, like "2026-12-10".
    public var date: String
    /// Units of each currency per euro, EUR included, keyed by upper-case code.
    public var perEuro: [String: Double]

    /// More than five days old: the ECB skips weekends and holidays, so a few days is
    /// normal, but more means fetching has been failing.
    public func isStale(at now: Date = Date()) -> Bool {
      guard let day = try? Date(date + "T16:00:00Z", strategy: .iso8601) else { return true }
      return now.timeIntervalSince(day) > 5 * 86400
    }

    /// Every ECB currency at 1.0, to recognise a conversion before real rates are in.
    public static let placeholder = Rates(
      date: "",
      perEuro: Dictionary(
        uniqueKeysWithValues:
          """
          EUR USD JPY CZK DKK GBP HUF PLN RON SEK CHF ISK NOK TRY AUD BRL CAD CNY HKD IDR ILS \
          INR KRW MXN MYR NZD PHP SGD THB ZAR
          """.split(separator: " ").map { (String($0), 1.0) }))
  }

  public struct Conversion: Equatable, Sendable {
    public var value: Double
    /// The target currency's code, e.g. "CHF".
    public var currency: String
  }

  /// Reads the ECB's `eurofxref-daily.xml`; nil when it holds no date or no rates.
  public static func parse(_ xml: String) -> Rates? {
    guard let date = xml.firstMatch(of: /time=['"](\d{4}-\d{2}-\d{2})['"]/)?.1 else {
      return nil
    }
    var perEuro = ["EUR": 1.0]
    for match in xml.matches(of: /currency=['"]([A-Z]{3})['"]\s+rate=['"]([0-9.]+)['"]/) {
      if let rate = Double(match.2), rate > 0 { perEuro[String(match.1)] = rate }
    }
    guard perEuro.count > 1 else { return nil }
    return Rates(date: String(date), perEuro: perEuro)
  }

  /// The converted amount, or nil when the query is not a conversion between two currencies
  /// in `rates`.
  public static func convert(_ query: String, rates: Rates) -> Conversion? {
    var query = Substring(query.trimmingCharacters(in: .whitespaces))
    if query.hasPrefix("=") { query = query.dropFirst() }
    let words = query.split(separator: " ", omittingEmptySubsequences: true)
    for index in words.indices.reversed()
    where UnitConverter.connectors.contains(words[index].lowercased()) {
      let target = words[(index + 1)...].joined(separator: " ")
      guard let to = code(target, rates), let toRate = rates.perEuro[to],
        let (amount, from) = split(words[..<index].joined(separator: " "), rates),
        let fromRate = rates.perEuro[from]
      else { continue }
      let value = amount / fromRate * toRate
      guard value.isFinite else { return nil }
      return Conversion(value: value, currency: to)
    }
    return nil
  }

  /// Two decimals, as money is written.
  public static func format(_ value: Double) -> String {
    String(format: "%.2f", value)
  }

  static let symbols: [String: String] = [
    "$": "USD", "€": "EUR", "£": "GBP", "¥": "JPY", "₹": "INR", "₩": "KRW", "₺": "TRY",
    "₪": "ILS", "₱": "PHP", "฿": "THB",
  ]

  /// The code for a currency typed as a code in any case or as a symbol.
  static func code(_ name: String, _ rates: Rates) -> String? {
    let name = name.trimmingCharacters(in: .whitespaces)
    if let code = symbols[name] { return code }
    let upper = name.uppercased()
    return rates.perEuro[upper] == nil ? nil : upper
  }

  /// Splits `$5*2`, `10 usd` or `chf 3` into the amount and the currency's code.
  private static func split(_ text: String, _ rates: Rates) -> (Double, String)? {
    let names = Array(symbols.keys) + Array(rates.perEuro.keys)
    for name in names {
      let rest: Substring
      if text.lowercased().hasSuffix(name.lowercased()) {
        rest = text.dropLast(name.count)
      } else if text.lowercased().hasPrefix(name.lowercased()) {
        rest = text.dropFirst(name.count)
      } else {
        continue
      }
      guard let code = code(name, rates), let amount = Calculator.evaluate("=" + rest) else {
        continue
      }
      return (amount, code)
    }
    return nil
  }
}
