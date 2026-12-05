import AppKit

// Extensions never touch the panel: they return an `Action` or `Output` and the launcher
// renders it, so every command looks and behaves alike. Need something new? Add a case.

/// What the launcher does after a command runs.
enum Action {
  /// Close the panel.
  case close
  /// Keep the panel open as it is.
  case stay
  /// Put the text on the clipboard and close.
  case copy(String)
  /// Open a file, app or URL and close.
  case open(URL)
  /// Hand the panel to a mode command, starting from `query`.
  case enter(ModeCommand, query: String)
}

/// What a mode command shows for its query. The layout follows from the case.
enum Output {
  /// Nothing yet: the panel collapses to the query line.
  case none
  /// Scrollable text filling the panel.
  case text(String)
  /// A list; ↵ passes the selected index to `submit`.
  case rows([PanelRow])
}

/// A launcher entry that is not an app. Write a type conforming to `Command` (or
/// `ModeCommand`) in this folder and list it in `builtInCommands`.
@MainActor
protocol Command: AnyObject {
  /// Stable and unique: launch history is keyed on it.
  var id: String { get }
  /// Shown in the list and fuzzy-matched against the query.
  var name: String { get }
  var icon: NSImage? { get }
  /// Runs on ↵. `argument` is the text typed after the name, if any.
  func run(_ argument: String) -> Action
}

/// A command with its own prompt, like `define`. ↵ or ⇥ on it enters it, typing its name
/// and a space offers it with the rest as the query, ⎋ leaves.
@MainActor
protocol ModeCommand: Command {
  var prompt: String { get }
  var placeholder: String { get }
  /// Called after typing pauses; superseded calls are cancelled.
  func output(for query: String) async -> Output
  /// ↵ inside the mode; `row` is the selected row.
  func submit(_ query: String, row: Int) -> Action
}

extension ModeCommand {
  func run(_ argument: String) -> Action { .enter(self, query: argument) }
  func submit(_ query: String, row: Int) -> Action { .stay }
}

/// Looks at every launcher query and may offer one result above the apps, like `2+2`.
@MainActor
protocol Inline {
  /// nil when the query is not for this inline.
  func match(_ query: String) -> InlineResult?
}

struct InlineResult {
  var row: PanelRow
  var action: Action
}

/// Every command the launcher offers, in addition to apps.
@MainActor let builtInCommands: [Command] = [DefineCommand(), QuitCommand()]

/// Every inline the launcher asks, in order; the first match wins.
@MainActor let builtInInlines: [Inline] = [CalculatorInline()]
