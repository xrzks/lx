import AppKit

/// `keep awake`: toggles `pmset disablesleep`, so the Mac stays awake even with the lid closed.
/// A toast says which way it went; the menu bar shows a cup while it is on.
final class KeepAwakeCommand: Command {
  let id = "keep-awake"
  let name = "keep awake"
  private(set) lazy var icon: NSImage? = Icon.symbol("cup.and.heat.waves")

  private let awake: KeepAwake

  init(awake: KeepAwake) {
    self.awake = awake
  }

  func run(_ argument: String) -> Action {
    .background { [awake] in
      await awake.reload()
      let on = !awake.on
      if let problem = await awake.set(on) { return .show(problem) }
      return .toast(on ? "keeping awake" : "sleep allowed")
    }
  }
}
