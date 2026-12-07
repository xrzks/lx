import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import LxCore

/// Canned replies for `AI`, in order, recording what was sent.
private final class Fake: @unchecked Sendable {
  private let lock = NSLock()
  private var replies: [(Int, String)]
  private(set) var sent: [URLRequest] = []

  init(_ replies: [(Int, String)]) { self.replies = replies }

  private func next(_ request: URLRequest) -> (Int, String) {
    lock.lock()
    defer { lock.unlock() }
    sent.append(request)
    return replies.isEmpty ? (500, "out of replies") : replies.removeFirst()
  }

  var http: HTTP {
    HTTP(
      lines: { request in
        let (status, body) = self.next(request)
        let lines = body.components(separatedBy: "\n")
        return (
          status,
          AsyncThrowingStream { c in
            for line in lines { c.yield(line) }
            c.finish()
          }
        )
      },
      data: { request in
        let (status, body) = self.next(request)
        return (status, Data(body.utf8))
      })
  }

  func body(_ n: Int) -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: sent[n].httpBody ?? Data())) as? [String: Any] ?? [:]
  }
}

/// A stream that says `parts` and ends with `reason`.
private func sse(_ parts: [String], reason: String = "stop") -> String {
  var lines = parts.map { part -> String in
    let data = try! JSONSerialization.data(withJSONObject: ["delta": ["content": part]])
    return #"data: {"choices":["# + String(decoding: data, as: UTF8.self) + "]}"
  }
  lines.append(#"data: {"choices":[{"delta":{},"finish_reason":""# + reason + #""}]}"#)
  lines.append("data: [DONE]")
  return lines.joined(separator: "\n\n")
}

private func ai(_ fake: Fake) -> AI {
  var ai = AI(apiKey: "k")
  ai.http = fake.http
  ai.pause = { _ in }
  return ai
}

private final class Events: @unchecked Sendable {
  var all: [AIEvent] = []
  var text: String {
    all.compactMap { if case .text(let t) = $0 { t } else { nil } }.joined()
  }
}

@Suite struct AITests {
  @Test func streamsAnAnswer() async throws {
    let fake = Fake([(200, sse(["Hel", "lo"]))])
    let events = Events()
    let added = try await ai(fake).answer([.user("hi")], effort: "high") { events.all.append($0) }
    #expect(added == [.assistant("Hello")])
    #expect(events.text == "Hello")
    let body = fake.body(0)
    #expect(body["reasoning_effort"] as? String == "high")
    #expect(body["stream"] as? Bool == true)
    let messages = body["messages"] as? [[String: Any]]
    #expect(messages?.map { $0["role"] as? String } == ["system", "user"])
    #expect(fake.sent[0].value(forHTTPHeaderField: "Authorization") == "Bearer k")
    #expect(fake.sent[0].url?.absoluteString == "https://api.deepseek.com/chat/completions")
  }

  @Test func sendsPastedImages() async throws {
    let fake = Fake([(200, sse(["A cat."])), (200, sse(["Grey."]))])
    let png = try #require(AIImage.prepare(testPNG(width: 4, height: 3)))
    _ = try await ai(fake).answer([.user("what is this", images: [png])], effort: "low") { _ in }
    let messages = try #require(fake.body(0)["messages"] as? [[String: Any]])
    let parts = try #require(messages[1]["content"] as? [[String: Any]])
    #expect(parts.map { $0["type"] as? String } == ["image_url", "text"])
    let url = (parts[0]["image_url"] as? [String: Any])?["url"] as? String
    #expect(url == "data:image/png;base64," + png.base64EncodedString())
    #expect(parts[1]["text"] as? String == "what is this")

    _ = try await ai(fake).answer([.user("", images: [png])], effort: "low") { _ in }
    let alone = try #require(fake.body(1)["messages"] as? [[String: Any]])
    #expect((alone[1]["content"] as? [[String: Any]])?.count == 1)
  }

  @Test func shrinksLargeImages() throws {
    let small = try #require(AIImage.prepare(testPNG(width: 300, height: 100), maxSide: 60))
    let source = try #require(CGImageSourceCreateWithData(small as CFData, nil))
    let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    #expect(image.width == 60)
    #expect(image.height == 20)
    #expect(AIImage.prepare(Data("not an image".utf8)) == nil)
  }

  @Test func readsImageTypes() {
    #expect(AIImage.mime(Data([0xFF, 0xD8, 0xFF, 0xE0])) == "image/jpeg")
    #expect(AIImage.mime(Data("GIF89a".utf8)) == "image/gif")
    #expect(AIImage.mime(Data("RIFF\0\0\0\0WEBPVP8 ".utf8)) == "image/webp")
    #expect(AIImage.mime(Data([0x89, 0x50, 0x4E, 0x47])) == "image/png")
  }

  @Test func runsToolsThenAnswers() async throws {
    let call = """
      data: {"choices":[{"delta":{"content":"Let me look.","tool_calls":[{"index":0,"id":"c1","function":{"name":"search","arguments":"{\\"query\\":"}}]}}]}

      data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"\\"swift 6\\"}"}}]}}]}

      data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}]}

      data: [DONE]
      """
    let search =
      #"{"results":[{"title":"Swift 6","url":"https://swift.org","summary":"Out now.","rerank_score":0.9}]}"#
    let fake = Fake([(200, call), (200, search), (200, sse(["It shipped."]))])
    let events = Events()
    let added = try await ai(fake).answer([.user("swift?")], effort: "low") {
      events.all.append($0)
    }
    #expect(events.all.contains(.tool("searching swift 6")))
    #expect(events.text == "Let me look.\n\nIt shipped.")
    #expect(added.count == 3)
    #expect(
      added[0]
        == .assistant(
          "Let me look.",
          calls: [ToolCall(id: "c1", name: "search", arguments: #"{"query":"swift 6"}"#)]))
    guard case .tool(let id, let result) = added[1] else {
      Issue.record("no tool result")
      return
    }
    #expect(id == "c1")
    #expect(result.contains("1. Swift 6\nhttps://swift.org\nscore 0.9\nOut now."))
    #expect(fake.sent[1].url?.path == "/v1/tools/search")
    let messages = fake.body(2)["messages"] as? [[String: Any]]
    #expect(messages?.map { $0["role"] as? String } == ["system", "user", "assistant", "tool"])
  }

  @Test func toolFailuresGoBackToTheModel() async {
    let fake = Fake([(401, #"{"error":{"message":"bad key"}}"#)])
    let result = await ai(fake).run(
      ToolCall(id: "1", name: "fetch", arguments: #"{"url":"https://a.org"}"#))
    #expect(result == "error: DeepSeek answered 401: bad key")
    let bad = await ai(fake).run(
      ToolCall(id: "2", name: "fetch", arguments: #"{"url":"file:///etc"}"#))
    #expect(bad.hasPrefix("error: fetch: file:///etc is no http"))
  }

  @Test func retriesWhatFailedOnTheWay() async throws {
    let fake = Fake([(503, "busy"), (200, sse(["ok"]))])
    let added = try await ai(fake).answer([.user("q")], effort: "low") { _ in }
    #expect(added == [.assistant("ok")])
  }

  @Test func reportsRejections() async {
    let fake = Fake([(401, #"{"error":{"message":"Authentication Fails"}}"#)])
    await #expect(throws: AIError.status(401, "Authentication Fails")) {
      try await ai(fake).answer([.user("q")], effort: "low") { _ in }
    }
    #expect(fake.sent.count == 1)
  }

  @Test func noticesABrokenStream() throws {
    var stream = ChatStream()
    _ = try stream.feed(#"data: {"choices":[{"delta":{"content":"par"}}]}"#)
    #expect(throws: AIError.self) { try stream.finish() }
    var bad = ChatStream()
    #expect(throws: AIError.self) { try bad.feed(#"data: {"error":{"message":"nope"}}"#) }
  }

  @Test func ignoresKeepAlives() throws {
    var stream = ChatStream()
    #expect(try stream.feed(": keep-alive") == "")
    #expect(try stream.feed("") == "")
    #expect(try stream.feed(#"data: {"choices":[{"delta":{"content":"x"}}]}"#) == "x")
  }

  @Test func truncatesLongOutput() {
    let text = (1...100).map { "line \($0)" }.joined(separator: "\n") + "\n"
    let cut = AI.truncate(text, budget: 100)
    #expect(cut.hasPrefix("line 1\n"))
    #expect(cut.hasSuffix("line 100\n"))
    #expect(cut.contains(" of 100 lines elided]"))
    #expect(cut.count < 200)
    #expect(AI.truncate("short", budget: 100) == "short")
  }
}

/// A plain grey PNG of the given size.
private func testPNG(width: Int, height: Int) -> Data {
  let context = CGContext(
    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  context.setFillColor(gray: 0.5, alpha: 1)
  context.fill(CGRect(x: 0, y: 0, width: width, height: height))
  let out = NSMutableData()
  let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil)!
  CGImageDestinationAddImage(dest, context.makeImage()!, nil)
  CGImageDestinationFinalize(dest)
  return out as Data
}
