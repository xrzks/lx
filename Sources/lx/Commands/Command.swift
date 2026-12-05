import AppKit

/// A launcher entry that is not an app. To add one, write a type conforming to `Command`
/// (or `ModeCommand`) in this folder and list it in `builtInCommands`.
protocol Command: AnyObject {
  /// Stable and unique: launch history is keyed on it.
  var id: String { get }
  /// Shown in the list and fuzzy-matched against the query.
  var name: String { get }
  var icon: NSImage? { get }
  /// Runs on ↵. `argument` is the text typed after the name, if any.
  func run(_ argument: String, in launcher: LauncherController)
}

/// A command that takes over the panel with its own prompt, like `define`. ↵ or ⇥ on it
/// enters it, typing its name and a space offers it with the rest as the query, ⎋ leaves.
protocol ModeCommand: Command {
  var prompt: String { get }
  var placeholder: String { get }
  var layout: Panel.Layout { get }
  /// Called on entering, with the argument, and on every edit after.
  func queryChanged(_ query: String, panel: Panel)
  /// ↵ inside the mode; `row` is the selected row.
  func submit(_ query: String, row: Int, in launcher: LauncherController)
  /// Called on leaving, to cancel pending work.
  func leave()
}

extension ModeCommand {
  func run(_ argument: String, in launcher: LauncherController) {
    launcher.enter(self, query: argument)
  }
  func submit(_ query: String, row: Int, in launcher: LauncherController) {}
  func leave() {}
}

/// Every command the launcher offers, in addition to apps.
let builtInCommands: [Command] = [DefineCommand(), QuitCommand()]
