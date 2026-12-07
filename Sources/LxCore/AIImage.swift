import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Images pasted into `ai`, made small enough to send.
public enum AIImage {
  /// DeepSeek bills an image as at most 1024 tokens, so more pixels than this only make
  /// the request slower.
  public static let maxSide = 2048

  /// The image as PNG, its longer side at most `maxSide`; nil when it isn't an image.
  public static func prepare(_ data: Data, maxSide: Int = maxSide) -> Data? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
      CGImageSourceGetCount(source) > 0
    else { return nil }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: maxSide,
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    else { return nil }
    let out = NSMutableData()
    guard
      let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil)
    else { return nil }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { return nil }
    return out as Data
  }

  /// A `data:` URL for the chat API, its type read from the data's first bytes.
  static func dataURL(_ data: Data) -> String {
    "data:\(mime(data));base64,\(data.base64EncodedString())"
  }

  static func mime(_ data: Data) -> String {
    let head = [UInt8](data.prefix(12))
    if head.starts(with: [0xFF, 0xD8, 0xFF]) { return "image/jpeg" }
    if head.starts(with: Array("GIF8".utf8)) { return "image/gif" }
    if head.count == 12, head[0..<4] == ArraySlice("RIFF".utf8),
      head[8..<12] == ArraySlice("WEBP".utf8)
    {
      return "image/webp"
    }
    return "image/png"
  }
}
