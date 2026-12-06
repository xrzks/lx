import Foundation

/// A piece of text with one style, as `Markdown.render` returns it for the panel to set.
public struct TextRun: Equatable, Sendable {
  public var text: String
  public var style: TextStyle
  public var link: URL?

  public init(_ text: String, _ style: TextStyle = [], link: URL? = nil) {
    self.text = text
    self.style = style
    self.link = link
  }
}

public struct TextStyle: OptionSet, Hashable, Sendable {
  public let rawValue: Int
  public init(rawValue: Int) { self.rawValue = rawValue }

  public static let bold = TextStyle(rawValue: 1 << 0)
  public static let italic = TextStyle(rawValue: 1 << 1)
  public static let code = TextStyle(rawValue: 1 << 2)
  public static let strike = TextStyle(rawValue: 1 << 3)
  /// Secondary text: quotes, rules, table lines.
  public static let dim = TextStyle(rawValue: 1 << 4)
  public static let heading = TextStyle(rawValue: 1 << 5)
}

/// Renders Markdown as styled text for a monospaced panel, the way a terminal would: markers
/// become bullets and bars, tables are aligned, code keeps its lines. Blocks are read line by
/// line, so text still streaming in renders as far as it goes.
public enum Markdown {
  public static func render(_ text: String) -> [TextRun] {
    var out = Output()
    let lines = text.components(separatedBy: "\n")
    // The fence and info string of the open code block, nil outside one.
    var fence: (mark: String, info: String)?
    var i = 0
    while i < lines.count {
      let line = lines[i]
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      i += 1
      if let open = fence {
        if trimmed.hasPrefix(open.mark), trimmed.allSatisfy({ $0 == open.mark.first }) {
          fence = nil
        } else if open.info == "formula" {
          // A display formula is laid out already: text, not code.
          out.line("  " + line)
        } else {
          out.line(line, .code)
        }
        continue
      }
      if let mark = Self.fence(trimmed) {
        fence = (mark, trimmed.dropFirst(mark.count).trimmingCharacters(in: .whitespaces))
        continue
      }
      if isTableRow(trimmed) {
        var rows = [trimmed]
        while i < lines.count, isTableRow(lines[i].trimmingCharacters(in: .whitespaces)) {
          rows.append(lines[i].trimmingCharacters(in: .whitespaces))
          i += 1
        }
        table(rows, into: &out)
        continue
      }
      out.line("")
      block(line, into: &out)
    }
    return out.runs
  }

  /// A line's container and leaf markers: headings, rules, quotes and list items.
  private static func block(_ line: String, into out: inout Output) {
    var rest = Substring(line)
    let indent = rest.prefix { $0 == " " || $0 == "\t" }
    rest = rest.dropFirst(indent.count)
    var quoted = false
    while rest.first == ">" {
      rest = rest.dropFirst()
      if rest.first == " " { rest = rest.dropFirst() }
      out.append("│ ", .dim)
      quoted = true
    }
    let base: TextStyle = quoted ? .dim : []
    if isRule(rest) {
      out.append(String(indent) + String(repeating: "─", count: 24), .dim)
      return
    }
    if let level = heading(rest) {
      out.append(String(indent))
      inline(String(rest.dropFirst(level + 1)), base.union([.bold, .heading]), into: &out)
      return
    }
    out.append(String(indent))
    if let marker = rest.first, "-*+".contains(marker), rest.dropFirst().first == " " {
      rest = rest.dropFirst(2)
      if rest.hasPrefix("[ ] ") {
        out.append("☐ ", base)
        rest = rest.dropFirst(4)
      } else if rest.lowercased().hasPrefix("[x] ") {
        out.append("☑ ", base)
        rest = rest.dropFirst(4)
      } else {
        out.append("• ", base)
      }
    } else {
      let digits = rest.prefix { $0.isASCII && $0.isNumber }
      let after = rest.dropFirst(digits.count)
      if !digits.isEmpty, let mark = after.first, ".)".contains(mark),
        after.dropFirst().first == " "
      {
        out.append(String(rest.prefix(digits.count + 2)), base.union(.dim))
        rest = rest.dropFirst(digits.count + 2)
      }
    }
    inline(String(rest), base, into: &out)
  }

  /// Emphasis, code spans, strikethrough and links, as CommonMark reads them.
  static func inline(_ text: String, _ base: TextStyle = [], into out: inout Output) {
    guard text.contains(where: { "*_`~[<\\&".contains($0) }) else {
      out.appendLinking(text, base)
      return
    }
    let options = AttributedString.MarkdownParsingOptions(
      interpretedSyntax: .inlineOnlyPreservingWhitespace,
      failurePolicy: .returnPartiallyParsedIfPossible)
    guard let parsed = try? AttributedString(markdown: text, options: options) else {
      out.appendLinking(text, base)
      return
    }
    for run in parsed.runs {
      var style = base
      if let intent = run.inlinePresentationIntent {
        if intent.contains(.stronglyEmphasized) { style.insert(.bold) }
        if intent.contains(.emphasized) { style.insert(.italic) }
        if intent.contains(.code) { style.insert(.code) }
        if intent.contains(.strikethrough) { style.insert(.strike) }
      }
      let piece = String(parsed[run.range].characters)
      if run.link == nil, !style.contains(.code) {
        out.appendLinking(piece, style)
      } else {
        out.append(piece, style, link: run.link)
      }
    }
  }

  private static func table(_ rows: [String], into out: inout Output) {
    var cells: [[[TextRun]]] = []
    var header = false
    for (n, row) in rows.enumerated() {
      let parts = split(row)
      if n == 1, parts.allSatisfy({ isDelimiter($0) }) {
        header = true
        continue
      }
      cells.append(
        parts.map { part in
          var cell = Output()
          inline(part, n == 0 ? .bold : [], into: &cell)
          return cell.runs
        })
    }
    let columns = cells.map(\.count).max() ?? 0
    var widths = [Int](repeating: 0, count: columns)
    for row in cells {
      for (c, cell) in row.enumerated() { widths[c] = max(widths[c], width(cell)) }
    }
    for (r, row) in cells.enumerated() {
      out.line("")
      for c in 0..<columns {
        if c > 0 { out.append(" │ ", .dim) }
        let cell = c < row.count ? row[c] : []
        out.runs += cell
        if c < columns - 1 { out.append(String(repeating: " ", count: widths[c] - width(cell))) }
      }
      if r == 0, header {
        out.line("")
        out.append(widths.map { String(repeating: "─", count: $0) }.joined(separator: "─┼─"), .dim)
      }
    }
  }

  private static func width(_ runs: [TextRun]) -> Int {
    runs.reduce(0) { $0 + $1.text.count }
  }

  /// The cells of `| a | b |`, keeping `\|` inside a cell.
  private static func split(_ row: String) -> [String] {
    var inner = Substring(row)
    if inner.hasPrefix("|") { inner = inner.dropFirst() }
    if inner.hasSuffix("|"), !inner.hasSuffix("\\|") { inner = inner.dropLast() }
    var cells: [String] = []
    var cell = ""
    var escaped = false
    for c in inner {
      if c == "|", !escaped {
        cells.append(cell.trimmingCharacters(in: .whitespaces))
        cell = ""
      } else if c == "|" {
        cell.removeLast()
        cell.append(c)
      } else {
        cell.append(c)
      }
      escaped = c == "\\"
    }
    cells.append(cell.trimmingCharacters(in: .whitespaces))
    return cells
  }

  private static func isTableRow(_ line: String) -> Bool {
    line.count > 1 && line.hasPrefix("|") && line.hasSuffix("|")
  }

  private static func isDelimiter(_ cell: String) -> Bool {
    cell.contains("-") && cell.allSatisfy { "-: ".contains($0) }
  }

  private static func fence(_ line: String) -> String? {
    for mark in ["`", "~"] {
      let run = line.prefix { String($0) == mark }
      if run.count >= 3 { return String(run) }
    }
    return nil
  }

  private static func isRule<S: StringProtocol>(_ line: S) -> Bool {
    let chars = line.filter { $0 != " " }
    guard chars.count >= 3, let first = chars.first, "-*_".contains(first) else { return false }
    return chars.allSatisfy { $0 == first }
  }

  private static func heading(_ line: Substring) -> Int? {
    let level = line.prefix { $0 == "#" }.count
    guard (1...6).contains(level), line.dropFirst(level).first == " " else { return nil }
    return level
  }

  /// Runs being built, merging neighbours of the same style.
  struct Output {
    var runs: [TextRun] = []

    mutating func append(_ text: String, _ style: TextStyle = [], link: URL? = nil) {
      guard !text.isEmpty else { return }
      if let last = runs.last, last.style == style, last.link == link {
        runs[runs.count - 1].text += text
      } else {
        runs.append(TextRun(text, style, link: link))
      }
    }

    /// Appends `text`, making the bare web addresses in it links.
    mutating func appendLinking(_ text: String, _ style: TextStyle = []) {
      var rest = Substring(text)
      while let match = rest.firstMatch(of: Output.address) {
        var end = match.range.upperBound
        // Punctuation ending a sentence is not part of the address.
        while end > match.range.lowerBound, ".,;:!?'\"".contains(rest[rest.index(before: end)]) {
          end = rest.index(before: end)
        }
        let address = String(rest[match.range.lowerBound..<end])
        append(String(rest[..<match.range.lowerBound]), style)
        append(address, style, link: URL(string: address))
        rest = rest[end...]
      }
      append(String(rest), style)
    }

    private nonisolated(unsafe) static let address = /https?:\/\/[^\s<>()\[\]`]+/

    /// Starts a line with `text`, after a line break unless it is the first.
    mutating func line(_ text: String, _ style: TextStyle = []) {
      if started { append("\n") }
      started = true
      append(text, style)
    }

    private var started = false
  }
}
