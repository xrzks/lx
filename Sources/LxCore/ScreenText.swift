import Foundation
import Vision

/// What `ScreenText.read` found in an image: QR payloads win over the text.
public enum ScreenText: Equatable, Sendable {
  case codes([String])
  case lines([String])
  case nothing

  /// Reads QR codes and text from the image at `url` on device, with Vision.
  public static func read(_ url: URL) async throws -> ScreenText {
    var barcodes = DetectBarcodesRequest()
    barcodes.symbologies = [.qr]
    let codes = try await barcodes.perform(on: url).compactMap(\.payloadString)
    if !codes.isEmpty { return pick(codes: codes, lines: []) }
    var text = RecognizeTextRequest()
    text.recognitionLevel = .accurate
    text.automaticallyDetectsLanguage = true
    text.usesLanguageCorrection = true
    let lines = try await text.perform(on: url).compactMap { $0.topCandidates(1).first?.string }
    return pick(codes: [], lines: lines)
  }

  /// QR payloads, each once and in order, else the non-blank lines, else nothing.
  static func pick(codes: [String], lines: [String]) -> ScreenText {
    var seen = Set<String>()
    let codes = codes.filter { !$0.isEmpty && seen.insert($0).inserted }
    if !codes.isEmpty { return .codes(codes) }
    let lines = lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    return lines.isEmpty ? .nothing : .lines(lines)
  }

  /// What to copy, one payload or line per line; nil when nothing was found.
  public var text: String? {
    switch self {
    case .codes(let items), .lines(let items): items.joined(separator: "\n")
    case .nothing: nil
    }
  }

  /// A short confirmation, like "copied 342 chars".
  public var summary: String {
    switch self {
    case .codes(let codes):
      return codes.count == 1 ? "copied QR code" : "copied \(codes.count) QR codes"
    case .lines:
      let count = text?.count ?? 0
      return count == 1 ? "copied 1 char" : "copied \(count) chars"
    case .nothing: return "no text found"
    }
  }
}
