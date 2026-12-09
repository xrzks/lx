import AppKit
import CoreImage
import Testing

@testable import LxCore

@Suite struct ScreenTextTests {
  @Test func prefersCodesOverLines() {
    #expect(ScreenText.pick(codes: ["a", "", "b", "a"], lines: ["x"]) == .codes(["a", "b"]))
    #expect(ScreenText.pick(codes: [], lines: [" one ", "  ", "two"]) == .lines(["one", "two"]))
    #expect(ScreenText.pick(codes: [""], lines: [" "]) == .nothing)
  }

  @Test func joinsLines() {
    #expect(ScreenText.codes(["a", "b"]).text == "a\nb")
    #expect(ScreenText.lines(["a", "b"]).text == "a\nb")
    #expect(ScreenText.nothing.text == nil)
  }

  @Test func summarises() {
    #expect(ScreenText.codes(["a"]).summary == "copied QR code")
    #expect(ScreenText.codes(["a", "b"]).summary == "copied 2 QR codes")
    #expect(ScreenText.lines(["a"]).summary == "copied 1 char")
    #expect(ScreenText.lines(["ab", "c"]).summary == "copied 4 chars")
    #expect(ScreenText.nothing.summary == "no text found")
  }

  @Test func readsText() async throws {
    let url = try write(textImage(["Hello world", "Second line"]))
    let found = try await ScreenText.read(url)
    #expect(found == .lines(["Hello world", "Second line"]))
  }

  @Test func readsQRCode() async throws {
    let filter = try #require(CIFilter(name: "CIQRCodeGenerator"))
    filter.setValue(Data("https://example.com/lx".utf8), forKey: "inputMessage")
    let code = try #require(filter.outputImage).transformed(by: .init(scaleX: 10, y: 10))
    let rep = NSBitmapImageRep(ciImage: code)
    let url = try write(rep)
    #expect(try await ScreenText.read(url) == .codes(["https://example.com/lx"]))
  }

  @Test func findsNothingOnABlankImage() async throws {
    #expect(try await ScreenText.read(write(textImage([]))) == .nothing)
  }

  private func textImage(_ lines: [String]) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: 800, pixelsHigh: 300, bitsPerSample: 8,
      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor.white.setFill()
    NSRect(x: 0, y: 0, width: 800, height: 300).fill()
    let attributes: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 48), .foregroundColor: NSColor.black,
    ]
    for (i, line) in lines.enumerated() {
      line.draw(at: NSPoint(x: 40, y: 200 - i * 100), withAttributes: attributes)
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep
  }

  private func write(_ rep: NSBitmapImageRep) throws -> URL {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("lx-ocr-test-\(UUID().uuidString).png")
    try rep.representation(using: .png, properties: [:])!.write(to: url)
    return url
  }
}
