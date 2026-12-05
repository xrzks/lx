import AppKit
import CoreServices
import LxCore

/// `define [word]`: the definition from the first matching dictionary enabled in
/// Dictionary.app, updating as you type.
final class DefineCommand: ModeCommand {
  let id = "define"
  let name = "define"
  let prompt = "define ›"
  let placeholder = "word"
  let layout = Panel.Layout.detail

  private(set) lazy var icon: NSImage? = {
    let image = NSWorkspace.shared.icon(forFile: "/System/Applications/Dictionary.app")
    image.size = NSSize(width: 32, height: 32)
    return image
  }()

  private var lookup: DispatchWorkItem?

  func queryChanged(_ query: String, panel: Panel) {
    lookup?.cancel()
    let work = DispatchWorkItem { [weak panel] in
      guard let panel else { return }
      panel.showDetail(text: Self.define(query))
    }
    lookup = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
  }

  func leave() {
    lookup?.cancel()
  }

  private static func define(_ word: String) -> String {
    let word = word.trimmingCharacters(in: .whitespaces)
    guard !word.isEmpty else { return "" }
    let cf = word as NSString as CFString
    let raw = DCSCopyTextDefinition(nil, cf, CFRange(location: 0, length: CFStringGetLength(cf)))?
      .takeRetainedValue()
    return raw.map { Definition.format($0 as String) } ?? "no definition for “\(word)”"
  }
}
