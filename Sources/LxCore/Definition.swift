/// Lays out the single-line text from Dictionary Services for reading in the panel.
public enum Definition {
  static let sections: Set<String> = [
    "ANTONYMS", "DERIVATIVES", "ORIGIN", "PHRASES", "PHRASAL", "USAGE", "WORD", "SYNONYMS",
  ]

  /// Puts numbered senses and all-caps section labels (ORIGIN, PHRASES …) on their own lines.
  public static func format(_ raw: String) -> String {
    var out = ""
    var next = 1
    for token in raw.split(separator: " ", omittingEmptySubsequences: true) {
      let word = String(token)
      if let n = Int(word), n == next || (n == 1 && next > 1) {
        out += "\n\n\(n). "
        next = n + 1
        continue
      }
      if sections.contains(word) {
        out += "\n\n\(word) "
        continue
      }
      if !out.isEmpty && !out.hasSuffix(" ") && !out.hasSuffix("\n") { out += " " }
      out += word
    }
    return out
  }
}
