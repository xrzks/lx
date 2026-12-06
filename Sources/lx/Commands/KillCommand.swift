import AppKit
import LxCore

/// `kill [name]`: running apps by name, as in the Force Quit window. ↵ quits the selection,
/// ⌘↵ force quits it; either way its row goes at once and the list stays for the next one.
/// `kill :port` (or a bare number) lists the processes listening on that TCP port instead;
/// ↵ sends them SIGTERM, ⌘↵ SIGKILL.
final class KillCommand: ModeCommand {
  let id = "kill"
  let name = "kill"
  let prompt = "kill ›"
  let placeholder = "running app or :port"
  private(set) lazy var icon: NSImage? = Icon.symbol("xmark.octagon")

  /// The apps behind the rows last returned by `output`.
  private var shown: [NSRunningApplication] = []
  /// The listeners behind the rows instead, when the query was a port.
  private var listeners: [Listener]?
  /// Apps asked to quit and when, hidden while they shut down. One that refuses, say with a
  /// dialog for unsaved changes, comes back after a few seconds.
  private var quitting: [pid_t: Date] = [:]
  private var icons: [pid_t: NSImage] = [:]

  func output(for query: String) async -> Output {
    let now = Date()
    quitting = quitting.filter { now.timeIntervalSince($0.value) < 5 }
    if let port = Ports.port(in: query) { return await listening(on: port) }
    listeners = nil
    let own = ProcessInfo.processInfo.processIdentifier
    let running = NSWorkspace.shared.runningApplications.filter {
      $0.activationPolicy == .regular && !$0.isTerminated && $0.processIdentifier != own
        && quitting[$0.processIdentifier] == nil
    }
    shown = Ranker.rank(running, query: query, name: Self.appName) { _ in 0 }
    icons = icons.filter { pid in running.contains { $0.processIdentifier == pid.key } }
    guard !shown.isEmpty else { return .text(running.isEmpty ? "no apps running" : "no match") }
    return .rows(
      shown.map { app in
        let name = Self.appName(app)
        return PanelRow(
          title: name, hint: app.isHidden ? "hidden" : "", icon: icon(app),
          matches: Fuzzy.positions(query, name), id: String(app.processIdentifier))
      })
  }

  func submit(_ query: String, row: Int) -> Action {
    stop(row, force: false)
  }

  func actions(_ query: String, row: Int) -> [CommandAction] {
    if let listeners {
      guard listeners.indices.contains(row) else { return [] }
      return [
        CommandAction(title: "terminate", key: .enter) { [weak self] in
          self?.stop(row, force: false) ?? .stay
        },
        CommandAction(title: "kill", key: .command("↵")) { [weak self] in
          self?.stop(row, force: true) ?? .stay
        },
      ]
    }
    guard shown.indices.contains(row) else { return [] }
    return [
      CommandAction(title: "quit", key: .enter) { [weak self] in
        self?.stop(row, force: false) ?? .stay
      },
      CommandAction(title: "force quit", key: .command("↵")) { [weak self] in
        self?.stop(row, force: true) ?? .stay
      },
    ]
  }

  private func listening(on port: Int) async -> Output {
    let result = await ProcessRunner.run(Ports.lsofArguments(port: port), timeout: 5)
    let found = Ports.parse(result.stdout).filter { quitting[$0.pid] == nil }
    listeners = found
    shown = []
    guard !found.isEmpty else { return .text("nothing listening on :\(port)") }
    return .rows(
      found.map { listener in
        let app = NSRunningApplication(processIdentifier: listener.pid)
        return PanelRow(
          title: app.map(Self.appName) ?? listener.command,
          hint: "\(listener.pid) · \(listener.addresses.joined(separator: " "))",
          icon: app.flatMap(icon) ?? Icon.symbol("terminal"), id: "pid \(listener.pid)")
      })
  }

  private func stop(_ row: Int, force: Bool) -> Action {
    if let listeners {
      guard listeners.indices.contains(row) else { return .stay }
      let listener = listeners[row]
      guard Darwin.kill(listener.pid, force ? SIGKILL : SIGTERM) == 0 else {
        return .show("can't kill \(listener.command): \(String(cString: strerror(errno)))")
      }
      quitting[listener.pid] = Date()
      return .refresh
    }
    guard shown.indices.contains(row) else { return .stay }
    let app = shown[row]
    guard force ? app.forceTerminate() : app.terminate() else {
      return .show("\(Self.appName(app)) can't be \(force ? "force quit" : "quit")")
    }
    quitting[app.processIdentifier] = Date()
    return .refresh
  }

  private func icon(_ app: NSRunningApplication) -> NSImage? {
    if let cached = icons[app.processIdentifier] { return cached }
    guard let image = app.bundleURL.map({ Icon.app($0.path) }) else { return nil }
    icons[app.processIdentifier] = image
    return image
  }

  private static func appName(_ app: NSRunningApplication) -> String {
    app.localizedName ?? app.bundleURL?.deletingPathExtension().lastPathComponent ?? "?"
  }
}
