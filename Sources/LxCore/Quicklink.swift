import Foundation

/// A keyword that opens a URL with the rest of the query in it, like `gh swift`.
public struct Quicklink: Equatable, Sendable {
  public var keyword: String
  /// The URL with `{query}` where the query goes.
  public var url: String

  public init(keyword: String, url: String) {
    self.keyword = keyword
    self.url = url
  }

  public func url(for query: String) -> URL? { Self.expand(url, query: query) }

  /// `template` with every `{query}` replaced by `query`, percent-encoded. nil when the
  /// result is not an absolute URL.
  public static func expand(_ template: String, query: String) -> URL? {
    let encoded = query.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    guard let url = URL(string: template.replacingOccurrences(of: "{query}", with: encoded)),
      url.scheme != nil
    else { return nil }
    return url
  }

  /// RFC 3986 unreserved characters; everything else, including `&`, `+` and `#`, is encoded.
  private static let unreserved = CharacterSet(
    charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
}
