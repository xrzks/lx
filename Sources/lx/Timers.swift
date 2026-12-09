import AppKit
import LxCore
import UserNotifications

/// Running timers, held by the system as pending notifications so they outlast lx. Shared by
/// the `timer` command and the menu bar countdown.
@MainActor
final class Timers {
  struct Running: Equatable {
    let id: String
    let label: String
    let seconds: Int
    let end: Date

    /// The label, or the length when there is none, like `10m timer`.
    var title: String { label.isEmpty ? Countdown.format(seconds) + " timer" : label }

    func left(at now: Date = Date()) -> String {
      Countdown.clock(Int(end.timeIntervalSince(now).rounded(.up)))
    }
  }

  /// Soonest first, as of the last `reload`, `start` or `cancel`.
  private(set) var running: [Running] = []
  /// Called whenever `running` may have changed.
  var onChange: (() -> Void)?

  private static let prefix = "lx-timer-"
  /// Notifications need lx.app; a bare binary from `swift run` has no bundle and would crash.
  private let center: UNUserNotificationCenter? =
    Bundle.main.bundleIdentifier != nil ? .current() : nil
  private let presenter = Presenter()
  /// Cancelled timers, hidden in case the system still lists them as pending.
  private var cancelled: Set<String> = []

  init() {
    center?.delegate = presenter
  }

  func reload() async {
    guard let center else { return }
    let requests = await center.pendingNotificationRequests()
    running = requests.compactMap { request -> Running? in
      let info = request.content.userInfo
      guard request.identifier.hasPrefix(Self.prefix), !cancelled.contains(request.identifier),
        let end = info["end"] as? TimeInterval
      else { return nil }
      return Running(
        id: request.identifier, label: info["label"] as? String ?? "",
        seconds: info["seconds"] as? Int ?? 0, end: Date(timeIntervalSince1970: end))
    }.sorted { $0.end < $1.end }
    onChange?()
  }

  /// Schedules the notification, asking for permission the first time. Returns why it
  /// failed, or nil.
  func start(_ spec: TimerSpec) async -> String? {
    guard let center else { return "timers need lx.app, see Install" }
    let allowed = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    guard allowed else { return "allow notifications for lx in System Settings → Notifications" }
    // An alarm counts from now, not from when it was typed, and is named by its time.
    var seconds = spec.seconds
    var label = spec.label
    let content = UNMutableNotificationContent()
    if let until = spec.until {
      seconds = max(1, Int(until.timeIntervalSinceNow.rounded(.up)))
      let time = Countdown.time(until)
      if label.isEmpty { label = time }
      content.body = "it's \(time)"
    } else {
      content.body = "\(Countdown.format(seconds)) timer is up"
    }
    content.title = label.isEmpty ? "timer" : label
    content.sound = .default
    content.userInfo = [
      "label": label, "seconds": seconds,
      "end": Date().addingTimeInterval(TimeInterval(seconds)).timeIntervalSince1970,
    ]
    let request = UNNotificationRequest(
      identifier: Self.prefix + UUID().uuidString, content: content,
      trigger: UNTimeIntervalNotificationTrigger(
        timeInterval: TimeInterval(seconds), repeats: false))
    do {
      try await center.add(request)
    } catch {
      return "can't start the timer: \(error.localizedDescription)"
    }
    await reload()
    return nil
  }

  func cancel(_ id: String) {
    center?.removePendingNotificationRequests(withIdentifiers: [id])
    cancelled.insert(id)
    running.removeAll { $0.id == id }
    onChange?()
  }
}

/// Shows lx's notifications even while its panel has focus.
private final class Presenter: NSObject, UNUserNotificationCenterDelegate {
  func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification
  ) async -> UNNotificationPresentationOptions {
    [.banner, .list, .sound]
  }
}

/// A menu bar countdown to the soonest timer, there only while one runs. Its menu cancels
/// timers.
@MainActor
final class TimerMenu: NSObject, NSMenuDelegate {
  /// Every second while a timer runs, e.g. to tick the `timer` list.
  var onTick: (() -> Void)?
  private let timers: Timers
  private var item: NSStatusItem?
  private var ticker: Timer?

  init(timers: Timers) {
    self.timers = timers
    super.init()
    timers.onChange = { [weak self] in self?.update() }
  }

  private func update() {
    guard !timers.running.isEmpty else {
      ticker?.invalidate()
      ticker = nil
      if let item { NSStatusBar.system.removeStatusItem(item) }
      item = nil
      return
    }
    if item == nil {
      let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
      item.button?.image = NSImage(systemSymbolName: "timer", accessibilityDescription: "timer")
      item.button?.imagePosition = .imageLeading
      item.button?.font = .monospacedDigitSystemFont(
        ofSize: NSFont.systemFontSize, weight: .regular)
      let menu = NSMenu()
      menu.delegate = self
      item.menu = menu
      self.item = item
    }
    if ticker == nil {
      let ticker = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
        MainActor.assumeIsolated { self?.tick() }
      }
      RunLoop.main.add(ticker, forMode: .common)
      self.ticker = ticker
    }
    render()
  }

  private func tick() {
    // A timer that is up has fired and left the pending list.
    if timers.running.contains(where: { $0.end <= Date() }) {
      Task { await timers.reload() }
    }
    render()
    onTick?()
  }

  private func render() {
    guard let soonest = timers.running.first else { return }
    let more = timers.running.count > 1 ? " +\(timers.running.count - 1)" : ""
    let label = soonest.label.count > 16 ? soonest.label.prefix(15) + "…" : soonest.label
    item?.button?.title = " " + (label.isEmpty ? "" : "\(label) ") + soonest.left() + more
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    let several = timers.running.count > 1
    for timer in timers.running {
      let entry = NSMenuItem(
        title: several ? "cancel \(timer.title)" : "cancel", action: #selector(cancel(_:)),
        keyEquivalent: "")
      entry.target = self
      entry.representedObject = timer.id
      menu.addItem(entry)
    }
  }

  @objc private func cancel(_ sender: NSMenuItem) {
    guard let id = sender.representedObject as? String else { return }
    timers.cancel(id)
  }
}
