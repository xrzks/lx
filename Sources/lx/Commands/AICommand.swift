import AppKit
import LxCore

/// `ai [question]`: asks DeepSeek, which may only search and read the web, and shows its
/// answer as it comes in. ↵ in the mode sends a follow-up in the same conversation; it lasts
/// until ⌘N or `ai question` from the launcher starts a new one. ⌘T cycles how hard it
/// thinks, low unless changed, back to low with each new conversation.
final class AICommand: ModeCommand {
  let id = "ai"
  let name = "ai"
  var prompt: String { effort == "low" ? "ai ›" : "ai \(effort) ›" }
  let placeholder = "ask, ↵ sends"
  private(set) lazy var icon: NSImage? = Icon.symbol("sparkles")

  /// Called on the main actor whenever the conversation changes, to refresh the panel.
  var onChange: (() -> Void)?
  /// Called once the API key is found, so hotkeys and aliases naming `ai` check out.
  var onAvailable: (() -> Void)?

  private var turns: [(question: String, answer: String)] = []
  /// What the model has seen so far, for a follow-up to continue.
  private var history: [ChatMessage] = []
  /// What the running answer is doing, like `searching swift 6`, until text arrives.
  private var status: String?
  private var job: Task<Void, Never>?
  /// Counts the questions asked, so a stopped answer can't touch the next one.
  private var generation = 0
  /// The `reasoning_effort` for the next question.
  private var effort = "low"
  private var ai: AI?

  var busy: Bool { job != nil }
  /// DEEPSEEK_API_KEY is set in the login shell; until `check` finds it, `ai` stays hidden.
  var available: Bool { ai != nil }
  private var checking = false

  /// Reads DEEPSEEK_API_KEY through the login shell, as a terminal would see it, unless it
  /// was found already.
  func check() {
    guard ai == nil, !checking else { return }
    checking = true
    let shell = Self.loginShell
    Task { [weak self] in
      let result = await ProcessRunner.run([shell, "-l", "-c", "printenv DEEPSEEK_API_KEY"])
      guard let self else { return }
      self.checking = false
      let key = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
      guard result.status == 0, !key.isEmpty else { return }
      self.ai = AI(apiKey: key)
      self.onAvailable?()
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
    let next = AI.efforts[(AI.efforts.firstIndex(of: effort)! + 1) % AI.efforts.count]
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
          self?.job?.cancel()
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
      runs += turn.answer.isEmpty ? [TextRun(status ?? "…", .dim)] : Markdown.render(turn.answer)
    }
    return runs
  }

  private func reset() {
    job?.cancel()
    job = nil
    generation += 1
    turns = []
    history = []
    status = nil
    effort = "low"
  }

  private func ask(_ question: String) {
    guard let ai else { return }
    let index = turns.count
    turns.append((question, ""))
    status = nil
    generation += 1
    let generation = generation
    let asked = history + [.user(question)]
    let effort = effort
    // lx's commands live as long as the app, so holding self costs nothing.
    job = Task { [self] in
      var note = ""
      var added: [ChatMessage] = []
      do {
        added = try await ai.answer(asked, effort: effort) { event in
          await self.show(event, index, generation)
        }
      } catch is CancellationError {
        note = "(stopped)"
      } catch let error as URLError where error.code == .cancelled {
        note = "(stopped)"
      } catch {
        note = "error: \(error)"
      }
      finish(index, generation, asked: asked, added: added, note: note)
    }
  }

  private func show(_ event: AIEvent, _ index: Int, _ generation: Int) {
    guard generation == self.generation else { return }
    switch event {
    case .text(let chunk): turns[index].answer += chunk
    case .tool(let summary): status = summary
    }
    onChange?()
  }

  /// Keeps the turn for follow-ups: the whole exchange, or the question and whatever
  /// answer came before it stopped.
  private func finish(
    _ index: Int, _ generation: Int, asked: [ChatMessage], added: [ChatMessage], note: String
  ) {
    guard generation == self.generation else { return }
    job = nil
    status = nil
    var answer = turns[index].answer.trimmingCharacters(in: .whitespacesAndNewlines)
    if !added.isEmpty {
      history = asked + added
    } else if !answer.isEmpty {
      history = asked + [.assistant(answer)]
    }
    if !note.isEmpty { answer += answer.isEmpty ? note : "\n\n" + note }
    turns[index].answer = answer
    onChange?()
  }

  /// The account's login shell; an app's `SHELL` may not be set.
  private static let loginShell: String = {
    if let entry = getpwuid(getuid()), let shell = entry.pointee.pw_shell {
      let path = String(cString: shell)
      if !path.isEmpty { return path }
    }
    return ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
  }()
}
