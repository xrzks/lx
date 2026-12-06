import AppKit
import LxCore

/// A script: ↵ runs it with the typed text as $1. Its output shows in the panel; with none
/// the panel closes, and a failure shows stderr.
final class ScriptCommand: Command {
  let id: String
  let name: String
  let hint = "script"
  let takesArgument = true
  private(set) lazy var icon: NSImage? = Icon.symbol("terminal")
  private let path: String

  init(_ script: Script) {
    id = "script:\(script.file)"
    name = script.name
    path = script.path
  }

  /// The launcher commands for the executables in `<config dir>/scripts`.
  static func all(_ scripts: [Script]) -> [Command] {
    scripts.map { $0.mode == .list ? ScriptListCommand($0) as Command : ScriptCommand($0) }
  }

  func run(_ argument: String) -> Action {
    let arguments = [path, argument]
    return .wait {
      // Detached, so typing on or closing the panel drops the output but not the run.
      let result = await Task.detached { await ProcessRunner.run(arguments) }.value
      if result.timedOut { return .show("timed out after 10 s") }
      if result.status != 0 {
        let error = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        return .show(error.isEmpty ? "exited with status \(result.status)" : error)
      }
      let output = result.stdout.trimmingCharacters(in: .newlines)
      return output.isEmpty ? .close : .show(output)
    }
  }
}

/// A script with `# lx.mode: list`: it re-runs as you type with the query as $1, each line of
/// its output is a row, and ↵ copies the selected line.
final class ScriptListCommand: ModeCommand {
  let id: String
  let name: String
  let hint = "script"
  let prompt: String
  let placeholder = ""
  let fallback = true
  private(set) lazy var icon: NSImage? = Icon.symbol("terminal")
  private let path: String
  private var lines: [String] = []

  init(_ script: Script) {
    id = "script:\(script.file)"
    name = script.name
    prompt = "\(script.name) ›"
    path = script.path
  }

  func output(for query: String) async -> Output {
    let result = await ProcessRunner.run([path, query])
    if result.timedOut { return .text("timed out after 10 s") }
    if result.status != 0 {
      let error = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
      return .text(error.isEmpty ? "exited with status \(result.status)" : error)
    }
    guard !Task.isCancelled else { return .none }
    lines = result.stdout.split(whereSeparator: \.isNewline).map(String.init)
      .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    return .rows(lines.map { PanelRow(title: $0, id: $0) })
  }

  func submit(_ query: String, row: Int) -> Action {
    lines.indices.contains(row) ? .copy(lines[row]) : .stay
  }

  func actions(_ query: String, row: Int) -> [CommandAction] {
    guard lines.indices.contains(row) else { return [] }
    return [
      CommandAction(title: "copy", key: .enter) { [weak self] in
        self?.submit(query, row: row) ?? .stay
      }
    ]
  }
}
