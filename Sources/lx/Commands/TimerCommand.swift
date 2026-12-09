import AppKit
import LxCore

/// `timer [duration] [label]`, like `timer 10m tea`, or `timer [time] [label]`, like
/// `timer 14:30 tea`: a notification with a sound when the time is up. Inside the mode, running timers tick down with the time left and ⌘⌫ cancels one.
final class TimerCommand: ModeCommand {
  let id = "timer"
  let name = "timer"
  let prompt = "timer ›"
  let placeholder = "duration or time and label, like 10m tea or 14:30"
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
      rows.append(PanelRow(title: Self.describe(spec), hint: "start", icon: icon, id: "start"))
    }
    let now = Date()
    rows += shown.map {
      PanelRow(title: $0.title, hint: "\($0.left(at: now)) left", icon: icon, id: $0.id)
    }
    if rows.isEmpty {
      return .text(
        text.isEmpty ? "no timers running" : "no duration in “\(text)”, try 10m, 1h30 or 14:30")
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
      return .toast("started " + Self.describe(spec))
    }
  }

  /// Like `tea · 10m`, `10m timer` or, for an alarm, `tea · 14:30 in 1h 5m`.
  private static func describe(_ spec: TimerSpec) -> String {
    guard let until = spec.until else {
      let length = Countdown.format(spec.seconds)
      return spec.label.isEmpty ? "\(length) timer" : "\(spec.label) · \(length)"
    }
    // Whole minutes, rounded up, so 14:30 at 13:00:20 reads "in 1h 30m".
    let alarm =
      "\(Countdown.time(until)) in "
      + Countdown.format((spec.seconds + 59) / 60 * 60)
    return spec.label.isEmpty ? alarm : "\(spec.label) · \(alarm)"
  }
}
