import AppKit
import LxCore

/// `100 usd to chf` (or `$20 in €`) in the launcher shows the amount at the ECB's latest
/// rates; ↵ copies it. Rates are cached on disk and fetched again when six hours old.
final class CurrencyInline: Inline {
  private lazy var icon = Icon.symbol("dollarsign.arrow.circlepath")
  private let cache: URL? = FileManager.default
    .urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
    .appendingPathComponent("lx/currency-rates.xml")
  private var rates: CurrencyConverter.Rates?
  private var nextFetch = Date.distantPast
  private var fetching = false

  init() {
    if let cache, let text = try? String(contentsOf: cache, encoding: .utf8) {
      rates = CurrencyConverter.parse(text)
      let modified = try? cache.resourceValues(forKeys: [.contentModificationDateKey])
        .contentModificationDate
      if rates != nil, let modified { nextFetch = modified + Self.maxAge }
    }
    fetchIfStale()
  }

  func match(_ query: String) -> InlineResult? {
    fetchIfStale()
    guard let rates else {
      guard CurrencyConverter.convert(query, rates: .placeholder) != nil else { return nil }
      let text = fetching ? "fetching currency rates" : "no currency rates, fetching failed"
      return InlineResult(row: PanelRow(title: "! \(text)", dim: true, icon: icon), action: .stay)
    }
    guard let conversion = CurrencyConverter.convert(query, rates: rates) else { return nil }
    let result = CurrencyConverter.format(conversion.value)
    let hint = rates.isStale() ? "! stale rates of \(rates.date)" : "ECB \(rates.date)"
    return InlineResult(
      row: PanelRow(title: "= \(result) \(conversion.currency)", hint: hint, icon: icon),
      action: .copy(result))
  }

  private static let maxAge: TimeInterval = 6 * 3600
  /// After a failed fetch, e.g. offline.
  private static let retryAfter: TimeInterval = 300

  private func fetchIfStale() {
    guard !fetching, Date() >= nextFetch else { return }
    fetching = true
    Task {
      defer { fetching = false }
      do {
        let (data, response) = try await URLSession.shared.data(from: CurrencyConverter.source)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
          let rates = CurrencyConverter.parse(String(decoding: data, as: UTF8.self))
        else { throw URLError(.cannotParseResponse) }
        self.rates = rates
        nextFetch = Date() + Self.maxAge
        if let cache { try? data.write(to: cache, options: .atomic) }
      } catch {
        nextFetch = Date() + Self.retryAfter
        log.error("fetching currency rates failed: \(String(describing: error), privacy: .public)")
      }
    }
  }
}
