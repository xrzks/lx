/// Case-insensitive subsequence matching, scored so prefixes, word starts and runs win.
public enum Fuzzy {
  /// Returns nil when `query` is not a subsequence of `candidate`. An empty query scores 0.
  /// Finds the best-scoring alignment, so "vsc" hits the word starts of "Visual Studio Code".
  public static func score(_ query: String, _ candidate: String) -> Int? {
    let q = Array(query.lowercased())
    let c = Array(candidate)
    let lower = Array(candidate.lowercased())
    guard !q.isEmpty else { return 0 }
    guard lower.count == c.count, c.count <= 256 else {
      return candidate.lowercased().contains(query.lowercased()) ? 1 : nil
    }

    // best[j] = best score with the current query char matched at candidate position j.
    var best = [Int?](repeating: nil, count: c.count)
    for (qi, qc) in q.enumerated() {
      var next = [Int?](repeating: nil, count: c.count)
      for j in 0..<c.count where lower[j] == qc {
        let here = 1 + (isWordStart(c, j) ? 8 : 0)
        if qi == 0 {
          next[j] = here
          continue
        }
        var top: Int?
        for k in 0..<j {
          guard let prev = best[k] else { continue }
          let link = k == j - 1 ? 6 : -min(j - k - 1, 3)
          top = max(top ?? .min, prev + link)
        }
        if let top { next[j] = top + here }
      }
      best = next
    }
    guard var score = best.compactMap({ $0 }).max() else { return nil }
    if lower.starts(with: q) { score += 50 }
    if lower.count == q.count { score += 20 }
    return score
  }

  private static func isWordStart(_ c: [Character], _ i: Int) -> Bool {
    if i == 0 { return true }
    let prev = c[i - 1]
    if prev == " " || prev == "-" || prev == "_" || prev == "." { return true }
    return prev.isLowercase && c[i].isUppercase
  }
}
