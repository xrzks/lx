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
  let fallback = true
  private(set) lazy var icon: NSImage? = Icon.app("/System/Applications/Dictionary.app")

  func output(for query: String) async -> Output {
    let word = query.trimmingCharacters(in: .whitespaces)
    guard !word.isEmpty else { return .none }
    let cf = word as NSString as CFString
    let raw = DCSCopyTextDefinition(nil, cf, CFRange(location: 0, length: CFStringGetLength(cf)))?
      .takeRetainedValue()
    return .text(raw.map { Definition.format($0 as String) } ?? "no definition for “\(word)”")
  }
}
