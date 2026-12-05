import AppKit
import LxCore

/// A `[quicklinks]` entry: `gh swift` opens its URL with "swift" in place of `{query}`.
final class QuicklinkCommand: Command {
  let id: String
  let name: String
  let hint: String
  let takesArgument = true
  private(set) lazy var icon: NSImage? = Icon.symbol("link")
  private let link: Quicklink

  init(_ link: Quicklink) {
    self.link = link
    id = "quicklink:\(link.keyword)"
    name = link.keyword
    hint = link.url(for: "")?.host() ?? "quicklink"
  }

  func run(_ argument: String) -> Action {
    link.url(for: argument).map(Action.open) ?? .stay
  }
}
