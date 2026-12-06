import AppKit
import LxCore

/// `emoji [name]`: emoji and symbols by name, recently picked first. ↵ pastes the selection
/// into the frontmost app, ⌘↵ only copies it, ⌘L copies its code point.
final class EmojiCommand: ModeCommand {
  let id = "emoji"
  let name = "emoji"
  let prompt = "emoji ›"
  let placeholder = "name, like heart, arrow or euro"
  private(set) lazy var icon: NSImage? = Icon.symbol("face.smiling")

  private let history: QueryHistory
  private lazy var all = Symbols.all()
  /// The symbols behind the rows last returned by `output`.
  private var shown: [Symbol] = []

  init(history: QueryHistory) {
    self.history = history
  }

  func output(for query: String) async -> Output {
    let found = Symbols.search(query, in: all, recent: (try? history.recent()) ?? [])
    shown = found.map(\.symbol)
    guard !found.isEmpty else { return .text("no match") }
    return .rows(
      found.map { symbol, matches in
        // The symbol and two spaces come before the name.
        let offset = symbol.value.count + 2
        return PanelRow(
          title: symbol.value + "  " + symbol.name,
          hint: symbol.isEmoji ? "emoji" : symbol.codePoint,
          matches: matches.map { $0 + offset }, id: symbol.value)
      })
  }

  func submit(_ query: String, row: Int) -> Action {
    guard let symbol = pick(row) else { return .stay }
    return .paste([symbol.value as NSString])
  }

  func actions(_ query: String, row: Int) -> [CommandAction] {
    guard let symbol = shown.indices.contains(row) ? shown[row] : nil else { return [] }
    var actions = [
      CommandAction(title: "paste", key: .enter) { [weak self] in
        self?.submit(query, row: row) ?? .stay
      },
      CommandAction(title: "copy", key: .command("↵")) { [weak self] in
        self?.pick(row).map { .copy($0.value) } ?? .stay
      },
    ]
    if !symbol.codePoint.isEmpty {
      actions.append(
        CommandAction(title: "copy code point", key: .command("l")) { .copy(symbol.codePoint) })
    }
    return actions
  }

  /// The symbol on `row`, recorded as recently picked.
  private func pick(_ row: Int) -> Symbol? {
    guard shown.indices.contains(row) else { return nil }
    try? history.record(shown[row].value)
    return shown[row]
  }
}
