import AppKit
import LxCore

/// `ai [question]`: asks tau, which may only search and read the web, and shows its answer
/// as it comes in. ↵ in the mode sends a follow-up in the same conversation; it lasts until
/// ⌘N or `ai question` from the launcher starts a new one. ⌘T cycles how hard tau thinks,
/// low unless changed, back to low with each new conversation.
final class AICommand: ModeCommand {
  let id = "ai"
  let name = "ai"
  var prompt: String { effort == "low" ? "ai ›" : "ai \(effort) ›" }
  let placeholder = "ask, ↵ sends"
  private(set) lazy var icon: NSImage? = Icon.symbol("sparkles")

  /// Called on the main actor whenever the conversation changes, to refresh the panel.
  var onChange: (() -> Void)?
  /// Called once tau is found, so hotkeys and aliases naming `ai` check out.
  var onAvailable: (() -> Void)?

  /// tau's working directory: `-c` continues its newest session there, so it only ever
  /// finds lx's own.
  private let dir: URL
  private var turns: [(question: String, answer: String)] = []
  /// tau has a session for this conversation that a follow-up continues.
  private var started = false
  private var job: Process?
  /// tau's `--reasoning-effort` for the next question.
  private var effort = "low"
  private static let efforts = ["low", "high", "max"]

  init(dir: URL) {
    self.dir = dir
  }

  var busy: Bool { job != nil }
  /// tau is on the login shell's PATH; until `check` finds it, `ai` stays hidden.
  private(set) var available = false
  private var checking = false

  /// Looks for tau through the login shell, unless it was found already.
  func check() {
    guard !available, !checking else { return }
    checking = true
    let shell = Self.loginShell
    Task { [weak self] in
      let result = await ProcessRunner.run([shell, "-l", "-c", "command -v tau"])
      guard let self else { return }
      self.checking = false
      self.available = result.status == 0 && !result.stdout.isEmpty
      if self.available { self.onAvailable?() }
    }
  }

  /// `ai question` from the launcher starts a new conversation; `ai` alone shows the last one.
  func run(_ argument: String) -> Action {
    let question = argument.trimmingCharacters(in: .whitespacesAndNewlines)
    if !question.isEmpty {
      reset()
      ask(question)
    }
    return .enter(self, query: "")
  }

  func output(for query: String) async -> Output {
    turns.isEmpty ? .none : .styled(transcript)
  }

  func submit(_ query: String, row: Int) -> Action {
    let question = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !question.isEmpty, job == nil else { return .stay }
    ask(question)
    return .setQuery("")
  }

  func actions(_ query: String, row: Int) -> [CommandAction] {
    var actions: [CommandAction] = []
    let next = Self.efforts[(Self.efforts.firstIndex(of: effort)! + 1) % Self.efforts.count]
    actions.append(
      CommandAction(title: "think \(next)", key: .command("t")) { [weak self] in
        self?.effort = next
        return .refresh
      })
    if let answer = turns.last?.answer, !answer.isEmpty {
      actions.append(CommandAction(title: "copy answer", key: .command("↵")) { .copy(answer) })
    }
    if job != nil {
      actions.append(
        CommandAction(title: "stop", key: .command(".")) { [weak self] in
          self?.job?.terminate()
          return .stay
        })
    }
    if !turns.isEmpty {
      actions.append(
        CommandAction(title: "new conversation", key: .command("n")) { [weak self] in
          self?.reset()
          return .setQuery("")
        })
    }
    return actions
  }

  /// Each question, then its answer rendered from Markdown.
  private var transcript: [TextRun] {
    var runs: [TextRun] = []
    for (n, turn) in turns.enumerated() {
      runs.append(TextRun((n > 0 ? "\n\n" : "") + "› ", .dim))
      runs.append(TextRun(turn.question + "\n\n", .bold))
      runs += turn.answer.isEmpty ? [TextRun("…", .dim)] : Markdown.render(turn.answer)
    }
    return runs
  }

  private func reset() {
    job?.terminate()
    job = nil
    turns = []
    started = false
    effort = "low"
  }

  /// Runs tau once through the login shell, so it finds tau and DEEPSEEK_API_KEY as a
  /// terminal would. The question goes in on stdin, which keeps it out of the shell.
  private func ask(_ question: String) {
    let index = turns.count
    turns.append((question, ""))
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let process = Process()
    let shell = Self.loginShell
    process.executableURL = URL(fileURLWithPath: shell)
    let tau = "exec tau --no-cwd --web --math -e \(effort)" + (started ? " -c" : "")
    process.arguments = ["-l", "-c", tau]
    process.environment = ProcessRunner.environment
    process.currentDirectoryURL = dir
    let input = Pipe()
    let output = Pipe()
    let errors = Pipe()
    process.standardInput = input
    process.standardOutput = output
    process.standardError = errors

    // The turn ends once tau has quit and all its output has landed, in either order.
    let done = DispatchGroup()
    done.enter()
    done.enter()
    output.fileHandleForReading.readabilityHandler = { [weak self] handle in
      let data = handle.availableData
      guard !data.isEmpty else {
        handle.readabilityHandler = nil
        done.leave()
        return
      }
      let chunk = String(decoding: data, as: UTF8.self)
      DispatchQueue.main.async {
        guard let self, self.job === process else { return }
        self.turns[index].answer += chunk
        self.onChange?()
      }
    }
    let stderr = Box()
    process.terminationHandler = { _ in
      stderr.data = errors.fileHandleForReading.readDataToEndOfFile()
      done.leave()
    }
    done.notify(queue: .main) { [weak self] in
      guard let self, self.job === process else { return }
      self.job = nil
      self.finish(index, status: process.terminationStatus, stderr: stderr.data)
    }

    do {
      try process.run()
    } catch {
      output.fileHandleForReading.readabilityHandler = nil
      turns[index].answer = "can't run \(shell): \(error.localizedDescription)"
      return
    }
    job = process
    // A failed write means tau already quit; its exit says why.
    try? input.fileHandleForWriting.write(contentsOf: Data(question.utf8))
    try? input.fileHandleForWriting.close()
  }

  /// The account's login shell; an app's `SHELL` may not be set.
  private static let loginShell: String = {
    if let entry = getpwuid(getuid()), let shell = entry.pointee.pw_shell {
      let path = String(cString: shell)
      if !path.isEmpty { return path }
    }
    return ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
  }()

  private func finish(_ index: Int, status: Int32, stderr: Data) {
    var answer = turns[index].answer.trimmingCharacters(in: .whitespacesAndNewlines)
    var note = ""
    switch status {
    case 0: started = true
    case 130, SIGTERM: note = "(stopped)"
    default: note = Self.error(String(decoding: stderr, as: UTF8.self), status: status)
    }
    if !note.isEmpty { answer += answer.isEmpty ? note : "\n\n" + note }
    turns[index].answer = answer
    onChange?()
  }

  /// tau's `error: …` line, or the shell's own complaint, like a missing tau.
  private static func error(_ stderr: String, status: Int32) -> String {
    let lines = stderr.split(whereSeparator: \.isNewline).map(String.init)
    if let line = lines.last(where: { $0.hasPrefix("error: ") }) { return line }
    if status == 127 { return "tau is not installed: go install github.com/xrzks/tau@latest" }
    return lines.last ?? "tau exited with status \(status)"
  }
}

/// Carries tau's stderr from the thread that reads it to the one that reports it.
private final class Box: @unchecked Sendable {
  var data = Data()
}
