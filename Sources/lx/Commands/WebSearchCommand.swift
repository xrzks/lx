import AppKit
import LxCore

/// `search the web for swift`: opens the config's `search_url` with "swift" in it.
final class WebSearchCommand: Command {
  let id = "web-search"
  let name = "search the web for"
  let hint = "search"
  let takesArgument = true
  private(set) lazy var icon: NSImage? = Icon.symbol("globe")
  private let template: String

  init(template: String) {
    self.template = template
  }

  func url(for query: String) -> URL? { Quicklink.expand(template, query: query) }

  func run(_ argument: String) -> Action {
    url(for: argument).map(Action.open) ?? .stay
  }
}
