import AppKit

/// `quit lx`: quits lx.
final class QuitCommand: Command {
  let id = "quit"
  let name = "quit lx"

  func run(_ argument: String, in launcher: LauncherController) {
    NSApp.terminate(nil)
  }

  /// Drawn to match the system's Clear (dark) icon style: dark glass tile, light rim, grey glyph.
  private(set) lazy var icon: NSImage? = NSImage(
    size: NSSize(width: 32, height: 32), flipped: false
  ) { rect in
    let tile = rect.insetBy(dx: 3.2, dy: 3.2)
    let radius = tile.width * 0.225
    let path = NSBezierPath(roundedRect: tile, xRadius: radius, yRadius: radius)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor(white: 0, alpha: 0.3)
    shadow.shadowOffset = NSSize(width: 0, height: -0.3)
    shadow.shadowBlurRadius = 1.3
    shadow.set()
    NSColor(white: 0.17, alpha: 1).setFill()
    path.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGradient(
      colorsAndLocations: (NSColor(white: 0.24, alpha: 1), 0),
      (NSColor(white: 0.17, alpha: 1), 0.12), (NSColor(white: 0.16, alpha: 1), 0.85),
      (NSColor(white: 0.24, alpha: 1), 1))?
      .draw(in: path, angle: -90)

    NSGraphicsContext.saveGraphicsState()
    path.addClip()
    path.lineWidth = 1
    NSColor(white: 1, alpha: 0.22).setStroke()
    path.stroke()
    NSGraphicsContext.restoreGraphicsState()

    let config = NSImage.SymbolConfiguration(pointSize: tile.width * 0.52, weight: .semibold)
      .applying(.init(paletteColors: [NSColor(white: 0.9, alpha: 1)]))
    if let glyph = NSImage(systemSymbolName: "power", accessibilityDescription: "quit")?
      .withSymbolConfiguration(config)
    {
      let size = glyph.size
      glyph.draw(
        in: NSRect(
          x: tile.midX - size.width / 2, y: tile.midY - size.height / 2,
          width: size.width, height: size.height))
    }
    return true
  }
}
