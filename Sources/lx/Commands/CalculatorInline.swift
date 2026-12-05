import AppKit
import LxCore

/// `2+3*4` (or `=pi`) in the launcher shows the result first; ↵ copies it.
final class CalculatorInline: Inline {
  private lazy var icon = Icon.app("/System/Applications/Calculator.app")

  func match(_ query: String) -> InlineResult? {
    guard let value = Calculator.evaluate(query) else { return nil }
    let result = Calculator.format(value)
    return InlineResult(
      row: PanelRow(title: "= \(result)", hint: "copy", icon: icon), action: .copy(result))
  }
}
