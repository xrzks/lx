import AppKit
import LxCore

/// `timer [duration] [label]`, like `timer 10m tea`: a notification with a sound when the time
/// is up. Inside the mode, running timers tick down with the time left and ⌘⌫ cancels one.
final class TimerCommand: ModeCommand {
  let id = "timer"
  let name = "timer"
  let prompt = "timer ›"
  let placeholder = "duration and label, like 10m tea"
  private(set) lazy var icon: NSImage? = Icon.symbol("timer")

  private let timers: Timers
  /// What the rows last returned by `output` stand for.
  private var spec: TimerSpec?
  private var shown: [Timers.Running] = []

  init(timers: Timers) {
    self.timers = timers
  }

  /// `timer 10m tea` ↵ in the launcher starts it at once; without a duration it enters the mode.
  func run(_ argument: String) -> Action {
    guard let spec = Countdown.parse(argument) else { return .enter(self, query: argument) }
    return start(spec)
  }

  func output(for query: String) async -> Output {
    spec = Countdown.parse(query)
    await timers.reload()
    let text = query.trimmingCharacters(in: .whitespaces)
    shown = timers.running
    if spec == nil, !text.isEmpty {
      shown = shown.filter { $0.label.localizedCaseInsensitiveContains(text) }
    }
    var rows: [PanelRow] = []
    if let spec {
      let length = Countdown.format(spec.seconds)
      rows.append(
        PanelRow(
          title: spec.label.isEmpty ? "\(length) timer" : "\(spec.label) · \(length)",
          hint: "start", icon: icon, id: "start"))
    }
    let now = Date()
    rows += shown.map {
      PanelRow(title: $0.title, hint: "\($0.left(at: now)) left", icon: icon, id: $0.id)
    }
    if rows.isEmpty {
      return .text(text.isEmpty ? "no timers running" : "no duration in “\(text)”, try 10m or 1h30")
    }
    return .rows(rows)
  }

  func submit(_ query: String, row: Int) -> Action {
    guard row == 0, let spec else { return .stay }
    return start(spec)
  }

  func actions(_ query: String, row: Int) -> [CommandAction] {
    if row == 0, spec != nil {
      return [
        CommandAction(title: "start", key: .enter) { [weak self] in
          self?.submit(query, row: 0) ?? .stay
        }
      ]
    }
    let index = row - (spec == nil ? 0 : 1)
    guard shown.indices.contains(index) else { return [] }
    let id = shown[index].id
    return [
      CommandAction(title: "cancel", key: .command("⌫")) { [weak self] in
        self?.timers.cancel(id)
        return .refresh
      }
    ]
  }

  private func start(_ spec: TimerSpec) -> Action {
    .wait { [timers] in
      if let problem = await timers.start(spec) { return .show(problem) }
      let length = Countdown.format(spec.seconds)
      return .toast(
        "started " + (spec.label.isEmpty ? "\(length) timer" : "\(spec.label) · \(length)"))
    }
  }
}
