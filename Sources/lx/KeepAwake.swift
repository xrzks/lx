import AppKit
import LxCore

/// Keeps the Mac awake with `pmset disablesleep`, run through `sudo -n` so it needs a sudoers
/// rule. The flag outlasts lx, so it is read back rather than remembered. A menu bar cup shows
/// while it is on; its menu turns it off.
@MainActor
final class KeepAwake: NSObject {
  private(set) var on = false
  private var item: NSStatusItem?
  private var poller: Timer?

  /// Reads the flag now and every 30 seconds, since other tools may flip it too.
  func start() {
    Task { await reload() }
    let poller = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        Task { await self.reload() }
      }
    }
    RunLoop.main.add(poller, forMode: .common)
    self.poller = poller
  }

  func reload() async {
    let result = await ProcessRunner.run(["/usr/bin/pmset", "-g"], timeout: 5)
    guard result.status == 0 else { return }
    on = SleepSetting.disabled(inPmset: result.stdout)
    render()
  }

  /// Returns why it failed, or nil.
  func set(_ on: Bool) async -> String? {
    let result = await ProcessRunner.run(
      ["/usr/bin/sudo", "-n", "/usr/bin/pmset", "disablesleep", on ? "1" : "0"], timeout: 5)
    guard result.status == 0 else {
      log.error("keep awake: \(result.stderr, privacy: .public)")
      return "keep awake needs sudo to run pmset disablesleep without a password, see docs"
    }
    await reload()
    return nil
  }

  private func render() {
    guard on else {
      if let item { NSStatusBar.system.removeStatusItem(item) }
      item = nil
      return
    }
    guard item == nil else { return }
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    item.button?.image = NSImage(
      systemSymbolName: "cup.and.heat.waves", accessibilityDescription: "keeping awake")
    let menu = NSMenu()
    let off = NSMenuItem(
      title: "turn off keep awake", action: #selector(turnOff), keyEquivalent: "")
    off.target = self
    menu.addItem(off)
    item.menu = menu
    self.item = item
  }

  @objc private func turnOff() {
    Task {
      if let problem = await set(false) { log.error("\(problem, privacy: .public)") }
    }
  }
}
