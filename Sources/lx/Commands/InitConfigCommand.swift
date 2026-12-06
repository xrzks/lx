import AppKit
import LxCore

/// `init config`: writes a starter `config.toml` with the clipboard and settings hotkeys and
/// every other option commented out, then opens it. lx never writes the file on its own.
final class InitConfigCommand: Command {
  let id = "init-config"
  let name = "init config"
  private(set) lazy var icon: NSImage? = Icon.symbol("doc.badge.plus")

  /// After writing, to apply the file at once instead of on the next file check.
  var onSave: () -> Void = {}
  private let url: URL

  init(url: URL) {
    self.url = url
  }

  func run(_ argument: String) -> Action {
    if FileManager.default.fileExists(atPath: url.path) {
      return .show("\(url.path) already exists; open it from lx settings")
    }
    do {
      try ConfigFile(ConfigFile.starter).save(to: url)
    } catch {
      return .show("could not write \(url.path): \(error.localizedDescription)")
    }
    onSave()
    return SettingsCommand.open(url)
  }
}
