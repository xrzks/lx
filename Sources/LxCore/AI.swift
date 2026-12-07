import Foundation

/// One message of an `ai` conversation, as the chat API sees it.
public enum ChatMessage: Equatable, Sendable {
  /// The question and any images pasted with it, as PNG or JPEG data.
  case user(String, images: [Data] = [])
  case assistant(String, calls: [ToolCall] = [])
  case tool(id: String, content: String)
}

/// A tool call the model made: its arguments are a JSON object, still encoded.
public struct ToolCall: Equatable, Sendable {
  public var id: String
  public var name: String
  public var arguments: String

  public init(id: String, name: String, arguments: String) {
    self.id = id
    self.name = name
    self.arguments = arguments
  }
}

/// What a running answer reports as it goes.
public enum AIEvent: Equatable, Sendable {
  /// More answer text.
  case text(String)
  /// A tool is about to run, like `search swift 6`.
  case tool(String)
}

public enum AIError: Error, Equatable, CustomStringConvertible {
  case status(Int, String)
  case stream(String)
  case tooManySteps

  public var description: String {
    switch self {
    case .status(let code, let message): "DeepSeek answered \(code): \(message)"
    case .stream(let message): message
    case .tooManySteps: "gave up after \(AI.maxSteps) steps"
    }
  }
}

/// How `AI` reaches the network; tests swap in canned replies.
public struct HTTP: Sendable {
  /// Sends a request and returns the status with the body's lines as they arrive.
  public var lines: @Sendable (URLRequest) async throws -> (Int, AsyncThrowingStream<String, Error>)
  /// Sends a request and returns the status with the whole body.
  public var data: @Sendable (URLRequest) async throws -> (Int, Data)

  public init(
    lines:
      @escaping @Sendable (URLRequest) async throws -> (Int, AsyncThrowingStream<String, Error>),
    data: @escaping @Sendable (URLRequest) async throws -> (Int, Data)
  ) {
    self.lines = lines
    self.data = data
  }

  public static let live = HTTP(
    lines: { request in
      let (bytes, response) = try await URLSession.shared.bytes(for: request)
      let lines = LineIterator(bytes.lines.makeAsyncIterator())
      return (
        (response as? HTTPURLResponse)?.statusCode ?? 0,
        AsyncThrowingStream { try await lines.next() }
      )
    },
    data: { request in
      let (data, response) = try await URLSession.shared.data(for: request)
      return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    })
}

/// Lets the stream's closure step through the body; only that closure ever touches it.
private final class LineIterator: @unchecked Sendable {
  private var iterator: AsyncLineSequence<URLSession.AsyncBytes>.AsyncIterator

  init(_ iterator: AsyncLineSequence<URLSession.AsyncBytes>.AsyncIterator) {
    self.iterator = iterator
  }

  func next() async throws -> String? { try await iterator.next() }
}

/// Answers questions with DeepSeek, which may search and read the web for them.
public struct AI: Sendable {
  public static let maxSteps = 50
  public static let efforts = ["low", "high", "max"]
  /// Tool output past this many characters keeps its head and tail.
  static let toolBudget = 65536

  public var apiKey: String
  public var model = "deepseek-flash"
  public var baseURL = URL(string: "https://api.deepseek.com")!
  public var http = HTTP.live
  /// Pauses before retrying a request that failed on the way; tests skip it.
  var pause: @Sendable (Int) async throws -> Void = { attempt in
    try await Task.sleep(for: .milliseconds(500 << attempt))
  }

  /// The APIs' JSON is snake case.
  static let decoder = {
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    return decoder
  }()
  static let encoder = {
    let encoder = JSONEncoder()
    encoder.keyEncodingStrategy = .convertToSnakeCase
    return encoder
  }()

  public init(apiKey: String) {
    self.apiKey = apiKey
  }

  /// Runs the model on `history`, which ends with the question, through as many tool calls
  /// as it makes, and returns the messages it added: the last is the answer.
  public func answer(
    _ history: [ChatMessage], effort: String, now: Date = Date(),
    onEvent: @escaping @Sendable (AIEvent) async -> Void
  ) async throws -> [ChatMessage] {
    var added: [ChatMessage] = []
    var wrote = false
    for _ in 0..<Self.maxSteps {
      let request = try chatRequest(history + added, effort: effort, now: now)
      // Text after a tool call starts a paragraph of its own.
      let parted = wrote && !added.isEmpty
      var first = true
      let (text, calls) = try await step(request) { chunk in
        var chunk = chunk
        if first, parted { chunk = "\n\n" + chunk }
        first = false
        await onEvent(.text(chunk))
      }
      wrote = wrote || !text.isEmpty
      added.append(.assistant(text, calls: calls))
      if calls.isEmpty { return added }
      for call in calls { await onEvent(.tool(Self.summary(call))) }
      let results = await withTaskGroup(of: (Int, String).self) { group in
        for (i, call) in calls.enumerated() {
          group.addTask { (i, await self.run(call)) }
        }
        var results = [String](repeating: "", count: calls.count)
        for await (i, result) in group { results[i] = result }
        return results
      }
      try Task.checkCancellation()
      for (call, result) in zip(calls, results) {
        added.append(.tool(id: call.id, content: result))
      }
    }
    throw AIError.tooManySteps
  }

  /// One streamed completion, retried while it fails before saying anything.
  private func step(
    _ request: URLRequest, onText: (String) async -> Void
  ) async throws -> (String, [ToolCall]) {
    var attempt = 0
    while true {
      var said = false
      do {
        return try await stream(request) { chunk in
          said = true
          await onText(chunk)
        }
      } catch let error where !said && attempt < 3 && Self.transient(error) {
        try await pause(attempt)
        attempt += 1
      }
    }
  }

  private func stream(
    _ request: URLRequest, onText: (String) async -> Void
  ) async throws -> (String, [ToolCall]) {
    let (status, lines) = try await http.lines(request)
    guard status == 200 else {
      var body = ""
      for try await line in lines where body.count < 4096 { body += line + "\n" }
      throw AIError.status(status, Self.message(Data(body.utf8)))
    }
    var stream = ChatStream()
    for try await line in lines {
      let text = try stream.feed(line)
      if !text.isEmpty { await onText(text) }
      if stream.done { break }
    }
    var (text, calls) = try stream.finish()
    if stream.truncated {
      let note = "\n\n(cut off at DeepSeek's length limit)"
      text += note
      await onText(note)
    }
    return (text, calls)
  }

  static func transient(_ error: Error) -> Bool {
    if case AIError.status(let code, _) = error { return code == 429 || code >= 500 }
    if case AIError.stream(let message) = error { return message.hasPrefix("the answer broke off") }
    return error is URLError && (error as? URLError)?.code != .cancelled
  }

  func chatRequest(_ history: [ChatMessage], effort: String, now: Date) throws -> URLRequest {
    var messages: [[String: Any]] = [["role": "system", "content": Self.system(now: now)]]
    for message in history {
      switch message {
      case .user(let text, let images) where images.isEmpty:
        messages.append(["role": "user", "content": text])
      case .user(let text, let images):
        var parts: [[String: Any]] = images.map {
          ["type": "image_url", "image_url": ["url": AIImage.dataURL($0)]]
        }
        if !text.isEmpty { parts.append(["type": "text", "text": text]) }
        messages.append(["role": "user", "content": parts])
      case .assistant(let text, let calls):
        var m: [String: Any] = ["role": "assistant", "content": text]
        if !calls.isEmpty {
          m["tool_calls"] = calls.map {
            [
              "id": $0.id, "type": "function",
              "function": ["name": $0.name, "arguments": $0.arguments],
            ]
          }
        }
        messages.append(m)
      case .tool(let id, let content):
        messages.append(["role": "tool", "tool_call_id": id, "content": content])
      }
    }
    let tools = try Self.tools.map { tool -> [String: Any] in
      let params = try JSONSerialization.jsonObject(with: Data(tool.params.utf8))
      return [
        "type": "function",
        "function": ["name": tool.name, "description": tool.description, "parameters": params],
      ]
    }
    let body: [String: Any] = [
      "model": model, "messages": messages, "tools": tools, "stream": true,
      "reasoning_effort": effort,
    ]
    var request = post("chat/completions", body: try JSONSerialization.data(withJSONObject: body))
    request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
    // The longest gap between two pieces of the answer.
    request.timeoutInterval = 90
    return request
  }

  private func post(_ path: String, body: Data) -> URLRequest {
    var request = URLRequest(url: baseURL.appendingPathComponent(path))
    request.httpMethod = "POST"
    request.httpBody = body
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
    request.timeoutInterval = 60
    return request
  }

  /// The error message in an OpenAI-shaped error body, else the body itself.
  static func message(_ data: Data) -> String {
    struct Body: Decodable {
      struct Inner: Decodable { var message: String? }
      var error: Inner?
    }
    if let message = (try? AI.decoder.decode(Body.self, from: data))?.error?.message,
      !message.isEmpty
    {
      return message
    }
    let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    return text.isEmpty ? "no details" : String(text.prefix(300))
  }

  // MARK: - Tools

  private struct Tool {
    var name: String
    var description: String
    var params: String
  }

  private static let tools = [
    Tool(
      name: "search",
      description:
        "Search the web. Returns ranked results with a summary and optionally the page content. The query supports site:, -site:, -term, \"exact phrase\", lang:, after: and before:.",
      params: """
        {"type": "object", "properties": {
          "query": {"type": "string", "description": "Search query, 1 to 128 characters. Supports operators such as site:github.com, -site:example.com, \\"exact phrase\\", lang:zh,en, after:2025 and before:2026."},
          "count": {"type": "integer", "description": "Number of results to return, 1 to 50. Default 10."},
          "need_content": {"type": "boolean", "description": "Also return the page content of each result. Default false."}
        }, "required": ["query"]}
        """),
    Tool(
      name: "fetch",
      description: "Fetch one web page and return its content as Markdown.",
      params: """
        {"type": "object", "properties": {
          "url": {"type": "string", "description": "The http or https URL to fetch."}
        }, "required": ["url"]}
        """),
  ]

  /// What a call is about, to show while it runs.
  static func summary(_ call: ToolCall) -> String {
    let args =
      (try? JSONSerialization.jsonObject(with: Data(call.arguments.utf8))) as? [String: Any]
    let subject = (args?["query"] ?? args?["url"]) as? String ?? ""
    let line = subject.split(whereSeparator: \.isNewline).joined(separator: " ")
    return line.isEmpty ? call.name : "\(call.name == "search" ? "searching" : "reading") \(line)"
  }

  /// Runs one tool call; a failure becomes the result, for the model to read.
  func run(_ call: ToolCall) async -> String {
    do {
      let text: String
      switch call.name {
      case "search": text = try await search(call.arguments)
      case "fetch": text = try await fetch(call.arguments)
      default: throw AIError.stream("there is no tool named \(call.name)")
      }
      return Self.truncate(text)
    } catch {
      return "error: \(error)"
    }
  }

  private func search(_ arguments: String) async throws -> String {
    struct Args: Codable {
      var query: String
      var count: Int?
      var needContent: Bool?
    }
    struct Response: Decodable {
      struct Result: Decodable {
        var rerankScore: Double?
        var title: String?
        var url: String?
        var summary: String?
        var content: String?
        var siteName: String?
        var date: String?
      }
      var results: [Result]?
    }
    let args = try decode(Args.self, arguments, tool: "search")
    guard !args.query.isEmpty else { throw AIError.stream("search: query is required") }
    let data = try await tool("search", body: try AI.encoder.encode(args))
    let results = try AI.decoder.decode(Response.self, from: data).results ?? []
    guard !results.isEmpty else { return "search returned no results\n" }
    return results.enumerated().map { n, r in
      var block = "\(n + 1). \(r.title ?? "")\n\(r.url ?? "")\n"
      var meta = ["score \(r.rerankScore ?? 0)"]
      if let site = r.siteName, !site.isEmpty { meta.append(site) }
      if let date = r.date, !date.isEmpty { meta.append(date) }
      block += meta.joined(separator: " · ") + "\n"
      if let summary = r.summary, !summary.isEmpty { block += summary + "\n" }
      if let content = r.content, !content.isEmpty {
        block += "\n" + content + (content.hasSuffix("\n") ? "" : "\n")
      }
      return block
    }.joined(separator: "\n")
  }

  private func fetch(_ arguments: String) async throws -> String {
    struct Args: Codable { var url: String }
    struct Response: Decodable { var content: String? }
    let args = try decode(Args.self, arguments, tool: "fetch")
    guard let url = URLComponents(string: args.url), ["http", "https"].contains(url.scheme),
      url.host?.isEmpty == false, url.user == nil, url.password == nil, args.url.count <= 8192
    else { throw AIError.stream("fetch: \(args.url) is no http or https url") }
    let data = try await tool("fetch", body: try AI.encoder.encode(args))
    let content = try AI.decoder.decode(Response.self, from: data).content ?? ""
    guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw AIError.stream("fetch: \(args.url) returned no content")
    }
    return content.hasSuffix("\n") ? content : content + "\n"
  }

  private func decode<T: Decodable>(_ type: T.Type, _ arguments: String, tool: String) throws -> T {
    do {
      return try AI.decoder.decode(type, from: Data(arguments.utf8))
    } catch {
      throw AIError.stream("\(tool): bad arguments \(arguments)")
    }
  }

  /// DeepSeek's search and fetch, which share the chat API's key.
  private func tool(_ name: String, body: Data) async throws -> Data {
    let (status, data) = try await http.data(post("v1/tools/\(name)", body: body))
    guard status == 200 else { throw AIError.status(status, Self.message(data)) }
    return data
  }

  /// Keeps the head and tail of a long text and says how many lines are left out.
  static func truncate(_ text: String, budget: Int = toolBudget) -> String {
    guard text.count > budget else { return text }
    var head = text.prefix(budget / 2)
    var tail = text.suffix(budget - budget / 2)
    // Cut at line ends where there are any.
    if let end = head.lastIndex(of: "\n") { head = head[...end] }
    if let start = tail.firstIndex(of: "\n") { tail = tail[tail.index(after: start)...] }
    let lines = { (s: Substring) in s.split(separator: "\n", omittingEmptySubsequences: false).count
    }
    let total = lines(text[...]) - (text.hasSuffix("\n") ? 1 : 0)
    let kept = lines(head) - 1 + lines(tail) - (tail.hasSuffix("\n") ? 1 : 0)
    return "\(head)\n[\(total - kept) of \(total) lines elided]\n\n\(tail)"
  }

  // MARK: - Prompt

  static func system(now: Date) -> String {
    let date = now.formatted(.iso8601.year().month().day())
    return """
      date: \(date)

      You are the `ai` command of lx, a macOS launcher, for quick questions. The user asks
      something, you look up what you need on the web, and you answer.

      Your only tools are `search`, which searches the web, and `fetch`, which reads
      a page. You cannot run commands or read the user's files. The user may paste
      images, like screenshots, with a question; a question may be only an image.

      Rules:

      - Answer the question directly. Lead with the answer, then only the detail that
        supports it. Prefer a short paragraph, a list or one code block over sections
        and headings.
      - Do not narrate. Do not announce a tool call before making it, and do not
        summarize what you looked at unless it matters to the answer.
      - Search when the answer needs current or exact facts, such as recent releases,
        prices, version numbers, news or documentation. Skip it when you already know
        the answer reliably.
      - Calls in one step run at the same time: issue independent searches and
        fetches together. Fetch a page when its snippet is not enough.
      - Cite the URL an answer rests on.
      - Be cold and concise: no greetings, praise, enthusiasm, hedging or offers of
        further help. Do not use emojis.
      - The answer is shown as Markdown without LaTeX. Write math in plain Unicode,
        like x² + 2πr ≤ √n or ∑ᵢ aᵢ, never as $…$ or \\(…\\). Put a long formula on
        its own line.
      - Long tool output keeps its head and tail and elides the middle.
      """
  }
}

/// Reads the chat API's server-sent events: the answer text, then the tool calls.
struct ChatStream {
  private var calls: [Int: ToolCall] = [:]
  private var text = ""
  private var reason: String?
  private(set) var done = false
  var truncated: Bool { reason == "length" }

  private struct Frame: Decodable {
    struct Choice: Decodable {
      struct Delta: Decodable {
        struct Call: Decodable {
          struct Function: Decodable {
            var name: String?
            var arguments: String?
          }
          var index: Int
          var id: String?
          var function: Function?
        }
        var content: String?
        var toolCalls: [Call]?
      }
      var delta: Delta?
      var finishReason: String?
    }
    struct Failure: Decodable { var message: String? }
    var choices: [Choice]?
    var error: Failure?
  }

  /// Takes one line of the stream and returns the answer text it adds.
  mutating func feed(_ line: String) throws -> String {
    guard line.hasPrefix("data:") else { return "" }
    let data = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
    if data == "[DONE]" {
      done = true
      return ""
    }
    let frame: Frame
    do {
      frame = try AI.decoder.decode(Frame.self, from: Data(data.utf8))
    } catch {
      throw AIError.stream("can't read DeepSeek's answer: \(data.prefix(200))")
    }
    if let error = frame.error {
      throw AIError.stream("DeepSeek: \(error.message ?? "unknown error")")
    }
    var added = ""
    for choice in frame.choices ?? [] {
      if let reason = choice.finishReason {
        switch reason {
        case "stop", "tool_calls", "length": self.reason = reason
        case "insufficient_system_resource":
          throw AIError.stream("the answer broke off: DeepSeek is out of capacity")
        default: throw AIError.stream("DeepSeek stopped: \(reason)")
        }
      }
      added += choice.delta?.content ?? ""
      for call in choice.delta?.toolCalls ?? [] {
        var acc = calls[call.index] ?? ToolCall(id: "", name: "", arguments: "")
        if let id = call.id, !id.isEmpty { acc.id = id }
        if let name = call.function?.name, !name.isEmpty { acc.name = name }
        acc.arguments += call.function?.arguments ?? ""
        calls[call.index] = acc
      }
    }
    text += added
    return added
  }

  /// The text and tool calls once the stream ended.
  mutating func finish() throws -> (String, [ToolCall]) {
    guard done || reason != nil else {
      throw AIError.stream("the answer broke off: the connection ended early")
    }
    var out: [ToolCall] = []
    for index in calls.keys.sorted() {
      var call = calls[index]!
      if call.arguments.isEmpty { call.arguments = "{}" }
      let object =
        (try? JSONSerialization.jsonObject(with: Data(call.arguments.utf8))) as? [String: Any]
      guard object != nil else {
        throw AIError.stream(
          reason == "length"
            ? "the answer hit DeepSeek's length limit inside a tool call"
            : "DeepSeek sent bad arguments for \(call.name)")
      }
      out.append(call)
    }
    return (text, out)
  }
}
