import AppKit
import LxCore

/// `5 km to mi` (or `in`, `as`) in the launcher shows the converted amount; ↵ copies it.
final class UnitInline: Inline {
  private lazy var icon = Icon.symbol("ruler")

  func match(_ query: String) -> InlineResult? {
    guard let conversion = UnitConverter.convert(query) else { return nil }
    let result = Calculator.format(conversion.value)
    return InlineResult(
      row: PanelRow(title: "= \(result) \(conversion.unit)", hint: "copy", icon: icon),
      action: .copy(result))
  }
}
