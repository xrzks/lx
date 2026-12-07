import Foundation
import Testing

@testable import LxCore

@Suite struct MarkdownTests {
  private func text(_ runs: [TextRun]) -> String { runs.map(\.text).joined() }

  private func style(of part: String, in runs: [TextRun]) -> TextStyle? {
    runs.first { $0.text.contains(part) }?.style
  }

  @Test func rendersInlineMarkup() {
    let runs = Markdown.render("A **bold**, *slanted* `code` and [link](https://x.org) ~~gone~~.")
    #expect(text(runs) == "A bold, slanted code and link gone.")
    #expect(style(of: "bold", in: runs) == .bold)
    #expect(style(of: "slanted", in: runs) == .italic)
    #expect(style(of: "code", in: runs) == .code)
    #expect(style(of: "gone", in: runs) == .strike)
    #expect(runs.first { $0.text == "link" }?.link == URL(string: "https://x.org"))
  }

  @Test func linksBareAddresses() {
    let runs = Markdown.render("See https://go.dev/dl/. Or `https://no.link` and **https://b.org**")
    #expect(text(runs) == "See https://go.dev/dl/. Or https://no.link and https://b.org")
    #expect(
      runs.first { $0.text == "https://go.dev/dl/" }?.link == URL(string: "https://go.dev/dl/"))
    #expect(runs.first { $0.text == "https://no.link" }?.link == nil)
    let bold = runs.first { $0.text == "https://b.org" }
    #expect(bold?.link == URL(string: "https://b.org") && bold?.style == .bold)
  }

  @Test func keepsEscapedMarkupAsText() {
    #expect(text(Markdown.render(#"ax² \+ b\_c = 5\*3"#)) == "ax² + b_c = 5*3")
  }

  @Test func rendersBlocks() {
    let runs = Markdown.render(
      """
      # Title
      - one
      - [x] done
      2. two
      > quoted
      ---
      plain
      """)
    #expect(
      text(runs) == """
        Title
        • one
        ☑ done
        2. two
        │ quoted
        ────────────────────────
        plain
        """)
    #expect(style(of: "Title", in: runs) == [.bold, .heading])
    #expect(style(of: "quoted", in: runs) == .dim)
  }

  @Test func keepsCodeBlocksVerbatimWithoutFences() {
    let runs = Markdown.render("before\n```sh\necho **hi**\n```\nafter")
    #expect(text(runs) == "before\necho **hi**\nafter")
    #expect(style(of: "echo", in: runs) == .code)
  }

  @Test func setsFormulaBlocksAsIndentedText() {
    let runs = Markdown.render("roots\n```formula\nx = ─\n    2\n```\nend")
    #expect(text(runs) == "roots\n  x = ─\n      2\nend")
    #expect(style(of: "x = ", in: runs) == [])
  }

  @Test func rendersAnOpenCodeBlockWhileItStreams() {
    #expect(text(Markdown.render("```\nlet a")) == "let a")
  }

  @Test func alignsTables() {
    let runs = Markdown.render(
      """
      | Name | Size |
      |---|--:|
      | **lx** | 1 |
      | a \\| b | 200 |
      """)
    #expect(
      text(runs) == """
        Name  │ Size
        ──────┼─────
        lx    │ 1
        a | b │ 200
        """)
    #expect(style(of: "Name", in: runs) == .bold)
  }

  @Test func wrapsWideTablesInTheirCells() {
    let runs = Markdown.render(
      """
      | Tool | What it does |
      |---|---|
      | lx | a launcher for macOS with an ai mode |
      | fw | watches files |
      """, width: 24)
    #expect(
      text(runs) == """
        Tool │ What it does
        ─────┼──────────────────
        lx   │ a launcher for
             │ macOS with an ai
             │ mode
        ─────┼──────────────────
        fw   │ watches files
        """)
  }

  @Test func fitsColumnsIntoWidth() {
    #expect(Markdown.fit([4, 10], into: 20) == [4, 10])
    #expect(Markdown.fit([4, 30, 30], into: 30) == [4, 13, 13])
    #expect(
      Markdown.wrap([TextRun("abcdefgh")], to: 3).map { $0.map(\.text).joined() } == [
        "abc", "def", "gh",
      ])
  }
}
