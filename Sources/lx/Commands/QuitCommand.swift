import AppKit

/// `quit lx`: quits lx.
final class QuitCommand: Command {
  let id = "quit"
  let name = "quit lx"
  private(set) lazy var icon: NSImage? = Icon.symbol("power")

  func run(_ argument: String) -> Action {
    NSApp.terminate(nil)
    return .close
  }
}
