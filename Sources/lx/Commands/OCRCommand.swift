import AppKit
import LxCore

/// `ocr`: select a screen region with the system crosshair and copy its text, or the payload
/// of the QR codes in it, confirmed by a toast. ⎋ in the crosshair cancels quietly.
final class OCRCommand: Command {
  let id = "ocr"
  let name = "ocr"
  private(set) lazy var icon: NSImage? = Icon.symbol("text.viewfinder")

  func run(_ argument: String) -> Action {
    // Without the permission the capture holds only the wallpaper, so stop early. The first
    // request shows the system prompt; the grant applies once lx restarts.
    guard CGPreflightScreenCaptureAccess() else {
      CGRequestScreenCaptureAccess()
      return .show(
        "ocr needs Screen Recording: allow lx in System Settings → Privacy & Security → "
          + "Screen & System Audio Recording, then quit lx and open it again")
    }
    return .background { await Self.capture() }
  }

  private static func capture() async -> Action {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("lx-ocr-\(UUID().uuidString).png")
    defer { try? FileManager.default.removeItem(at: url) }
    // -i: select a region (space for a window), -x: no sound, -o: no window shadow.
    let result = await ProcessRunner.run(
      ["/usr/sbin/screencapture", "-i", "-x", "-o", url.path], timeout: 600)
    guard FileManager.default.fileExists(atPath: url.path) else {
      if result.status != 0, !result.stderr.isEmpty {
        return .show("screencapture failed: \(result.stderr)")
      }
      return .close
    }
    do {
      let found = try await ScreenText.read(url)
      guard let text = found.text else { return .toast(found.summary) }
      return .toast(found.summary, after: .copy(text))
    } catch {
      return .show("ocr failed: \(error.localizedDescription)")
    }
  }
}
