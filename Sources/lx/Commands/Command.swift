import AppKit
import LxCore

// Extensions never touch the panel: they return an `Action` or `Output` and the launcher
// renders it, so every command looks and behaves alike. Need something new? Add a case.

/// What the launcher does after a command runs.
enum Action {
  /// Close the panel.
  case close
  /// Keep the panel open as it is.
  case stay
  /// Put the text on the clipboard and close.
  case copy(String)
  /// Put these objects (rich text, images, file URLs) on the clipboard and close.
  case copyObjects([NSPasteboardWriting])
  /// Put these objects on the clipboard, close, and paste them into the frontmost app, or
  /// back into the mode this one was opened over when that one `takesPastes`.
  case paste([NSPasteboardWriting])
  /// Open a file, app or URL and close.
  case open(URL)
  /// Show the file in Finder and close.
  case reveal(URL)
  /// Hand the panel to a mode command, starting from `query`. From inside a mode, ⎋ in the
  /// new one comes back to it.
  case enter(ModeCommand, query: String)
  /// Swap the current mode for another, so ⎋ skips it, e.g. the second step of a form.
  case replace(ModeCommand, query: String)
  /// Leave the mode, like ⎋: back to the mode that entered it, refreshed, or to search.
  case back
  /// Ask the mode for its output again, keeping the selection on the same row.
  case refresh
  /// Set the query and ask the mode for its output again, keeping the selection.
  case setQuery(String)
  /// Show the text in the panel; typing goes back to the results.
  case show(String)
  /// Show the text a moment, then close, e.g. to confirm something done.
  case flash(String)
  /// Do `after`, then confirm with the text in a toast outside the panel, which takes no
  /// focus; e.g. `.toast("copied", after: .copy(text))`.
  indirect case toast(String, after: Action = .close)
  /// Keep the panel while slow work runs, then do what it returns. Closing the panel or
  /// typing drops the result.
  case wait(@MainActor () async -> Action)
  /// Close the panel and run slow work without it, like a screen capture; the panel opens
  /// again only to show what it returns.
  case background(@MainActor () async -> Action)
}

/// What a mode command shows for its query. The layout follows from the case.
enum Output {
  /// Nothing yet: the panel collapses to the query line.
  case none
  /// Scrollable text filling the panel.
  case text(String)
  /// Scrollable styled text, like Markdown from `Markdown.render`.
  case styled([TextRun])
  /// A list; ↵ passes the selected index to `submit`.
  case rows([PanelRow])
  /// A list with a preview of the selected row beside it, asked for on every move.
  case list([PanelRow], detail: (Int) -> Detail)
}

/// The preview beside a `.list`, with a dim line of facts below it.
enum Detail {
  case text(String, meta: String = "")
  case image(NSImage?, meta: String = "")
}

/// One entry of a mode's ⌘K menu.
struct CommandAction {
  enum Key {
    /// Shown as ↵; the list's ↵ goes to `submit`, so list it first when it does the same.
    case enter
    /// ⌘ plus this key, which also runs it straight from the list, e.g. "p", "⌫" or "↵".
    case command(Character)
    /// ⇧⌘ plus this key, like `command`.
    case shiftCommand(Character)

    var label: String {
      switch self {
      case .enter: "↵"
      case .command(let key): "⌘" + key.uppercased()
      case .shiftCommand(let key): "⇧⌘" + key.uppercased()
      }
    }

    func matches(_ event: NSEvent) -> Bool {
      let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
      let key: Character
      switch self {
      case .enter: return false
      case .command(let k) where flags == .command: key = k
      case .shiftCommand(let k) where flags == [.command, .shift]: key = k
      default: return false
      }
      if key == "⌫" { return event.keyCode == 0x33 }
      if key == "↵" { return event.keyCode == 0x24 || event.keyCode == 0x4C }
      return event.charactersIgnoringModifiers?.lowercased() == String(key)
    }
  }

  var title: String
  var key: Key?
  var run: () -> Action
}

/// A launcher entry that is not an app. Write a type conforming to `Command` (or
/// `ModeCommand`) in this folder and list it in `builtInCommands`.
@MainActor
protocol Command: AnyObject {
  /// Stable and unique: launch history is keyed on it.
  var id: String { get }
  /// Whether the launcher offers it now; a command that needs a missing tool hides.
  var available: Bool { get }
  /// Shown in the list and fuzzy-matched against the query.
  var name: String { get }
  var icon: NSImage? { get }
  /// The dim hint beside the name, "command" unless set.
  var hint: String { get }
  /// Whether typing the name, a space and more offers it alone with the rest as `argument`.
  /// Mode commands always do.
  var takesArgument: Bool { get }
  /// Runs on ↵. `argument` is the text typed after the name, if any.
  func run(_ argument: String) -> Action
}

/// A command with its own prompt, like `define`. ↵ or ⇥ on it enters it, typing its name
/// and a space offers it with the rest as the query, ⎋ leaves.
@MainActor
protocol ModeCommand: Command {
  var prompt: String { get }
  var placeholder: String { get }
  /// Keys pressed with ⌘, ⌥ or ⌃ become the query as hotkey text, like `opt+space`, and lx's
  /// own hotkeys pause so they can be recorded too.
  var recordsHotkeys: Bool { get }
  /// Shown instead of the prompt and query line, for a list you browse rather than a prompt
  /// you answer, like "settings". `/` brings the query line back to filter, ⎋ hides it.
  var heading: String? { get }
  /// Pastes like an app would: clipboard history or emoji opened over it paste back into
  /// it instead of into the app behind the panel.
  var takesPastes: Bool { get }
  /// Takes what is on `pasteboard`, or returns nil to let the query field paste it.
  func paste(_ pasteboard: NSPasteboard) -> Action?
  /// Whether it gets a row running the query when nothing else matches, like `define …`.
  var fallback: Bool { get }
  /// Work of its own is running, like an answer coming in: the spinner stays on. Call
  /// `LauncherController.refresh` when it changes.
  var busy: Bool { get }
  /// Called after typing pauses; superseded calls are cancelled.
  func output(for query: String) async -> Output
  /// ↵ inside the mode; `row` is the selected row.
  func submit(_ query: String, row: Int) -> Action
  /// The ⌘K menu for `row`; their ⌘ shortcuts work from the list too.
  func actions(_ query: String, row: Int) -> [CommandAction]
}

extension Command {
  var available: Bool { true }
  var hint: String { "command" }
  var takesArgument: Bool { false }
}

extension ModeCommand {
  var takesArgument: Bool { true }
  var recordsHotkeys: Bool { false }
  var heading: String? { nil }
  /// A heading's keys only filter, and a recorder's are hotkeys, so neither has a query
  /// to paste into.
  var takesPastes: Bool { heading == nil && !recordsHotkeys }
  func paste(_ pasteboard: NSPasteboard) -> Action? { nil }
  var fallback: Bool { false }
  var busy: Bool { false }
  func run(_ argument: String) -> Action { .enter(self, query: argument) }
  func submit(_ query: String, row: Int) -> Action { .stay }
  func actions(_ query: String, row: Int) -> [CommandAction] { [] }
}

/// Looks at every launcher query and may offer one result above the apps, like `2+2`.
@MainActor
protocol Inline {
  /// nil when the query is not for this inline.
  func match(_ query: String) -> InlineResult?
}

struct InlineResult {
  var row: PanelRow
  var action: Action
}

/// Every command the launcher offers, in addition to apps. Commands that need app state
/// (like clipboard history, which keeps a store) are built by the app and passed in.
@MainActor func builtInCommands(
  clipboard: ClipboardCommand, emoji: EmojiCommand, settings: SettingsCommand,
  initConfig: InitConfigCommand, timer: TimerCommand, keepAwake: KeepAwakeCommand,
  ai: AICommand
) -> [Command] {
  [
    DefineCommand(), FindCommand(), ai, clipboard, emoji, settings, initConfig, KillCommand(),
    TranslateCommand(), timer, keepAwake, OCRCommand(), QuitCommand(),
  ]
}

/// Every inline the launcher asks, in order; the first match wins.
@MainActor let builtInInlines: [Inline] = [CalculatorInline(), UnitInline()]
