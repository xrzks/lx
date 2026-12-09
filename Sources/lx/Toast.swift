import AppKit

/// A one-line message at the bottom of the screen under the pointer that fades out on its
/// own. It never takes focus or clicks, so it can confirm work done without the panel.
@MainActor
final class Toast {
  private static let padding = NSSize(width: 18, height: 10)
  private static let shown: TimeInterval = 1.4

  private let window: NSPanel
  private let label = NSTextField(labelWithString: "")
  /// Counts toasts, so only the latest fades out.
  private var count = 0

  init() {
    window = NSPanel(
      contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless],
      backing: .buffered, defer: true)
    window.level = .statusBar
    window.collectionBehavior = [
      .canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle,
    ]
    window.ignoresMouseEvents = true
    window.backgroundColor = .clear
    window.isOpaque = false
    window.hasShadow = true
    let background = NSVisualEffectView()
    background.material = .menu
    background.blendingMode = .behindWindow
    background.state = .active
    background.maskImage = Panel.roundedMask(radius: 10)
    label.font = Panel.font
    label.textColor = .labelColor
    label.lineBreakMode = .byTruncatingTail
    background.addSubview(label)
    window.contentView = background
  }

  func show(_ text: String) {
    count += 1
    let toast = count
    label.stringValue = text
    label.sizeToFit()
    let mouse = NSEvent.mouseLocation
    let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
    guard let visible = screen?.visibleFrame else { return }
    let width = min(label.frame.width, visible.width * 0.6)
    let size = NSSize(
      width: width + Self.padding.width * 2,
      height: label.frame.height + Self.padding.height * 2)
    label.frame = NSRect(
      x: Self.padding.width, y: Self.padding.height, width: width, height: label.frame.height)
    window.setFrame(
      NSRect(
        x: visible.midX - size.width / 2, y: visible.minY + visible.height / 8, width: size.width,
        height: size.height), display: true)
    window.alphaValue = 1
    window.orderFrontRegardless()
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.shown) { [weak self] in
      guard let self, self.count == toast else { return }
      NSAnimationContext.runAnimationGroup { context in
        context.duration = 0.25
        self.window.animator().alphaValue = 0
      } completionHandler: { [weak self] in
        MainActor.assumeIsolated {
          guard let self, self.count == toast else { return }
          self.window.orderOut(nil)
        }
      }
    }
  }
}
