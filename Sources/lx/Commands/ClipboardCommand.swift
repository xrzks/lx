import AppKit
import LxCore

/// `clipboard history`, also on ⇧⌘V: search past clips with a preview beside them. ↵ copies
/// the entry back, ⌘P pins or unpins it, ⌘⌫ deletes it.
final class ClipboardCommand: ModeCommand {
  let id = "clipboard"
  let name = "clipboard history"
  let prompt = ""
  let placeholder = "search clipboard"
  private(set) lazy var icon: NSImage? = Icon.symbol("doc.on.clipboard")

  private let store: ClipboardStore
  /// The entries behind the rows last returned by `output`.
  private var shown: [ClipEntry] = []

  init(store: ClipboardStore) {
    self.store = store
  }

  func output(for query: String) async -> Output {
    let all = (try? store.list()) ?? []
    shown = ClipboardStore.filter(all, query: query)
    guard !shown.isEmpty else { return .text(all.isEmpty ? "nothing copied yet" : "no match") }
    let now = Date()
    let rows = shown.map { entry in
      PanelRow(
        title: (entry.pinned ? "* " : "") + entry.title, hint: Self.age(entry.date, now),
        id: String(entry.id))
    }
    return .list(rows) { [weak self] in self?.detail($0) ?? .text("") }
  }

  func submit(_ query: String, row: Int) -> Action {
    guard let entry = entry(row) else { return .stay }
    return .copyObjects(ClipboardWatcher.objects(entry, store: store))
  }

  func actions(_ query: String, row: Int) -> [CommandAction] {
    guard let entry = entry(row) else { return [] }
    return [
      CommandAction(title: "copy", key: .enter) { [weak self] in
        self?.submit(query, row: row) ?? .stay
      },
      CommandAction(title: entry.pinned ? "unpin" : "pin", key: .command("p")) { [weak self] in
        try? self?.store.setPinned(id: entry.id, !entry.pinned)
        return .refresh
      },
      CommandAction(title: "delete", key: .command("⌫")) { [weak self] in
        try? self?.store.delete(id: entry.id)
        return .refresh
      },
    ]
  }

  private func entry(_ row: Int) -> ClipEntry? {
    shown.indices.contains(row) ? shown[row] : nil
  }

  private func detail(_ row: Int) -> Detail {
    guard let entry = entry(row) else { return .text("") }
    var meta = [entry.app, Self.dateFormat.string(from: entry.date)].compactMap { $0 }
    if entry.kind == .text || entry.kind == .rich { meta.append("\(entry.text.count) chars") }
    if entry.kind == .rich { meta.append("rich") }
    if entry.pinned { meta.append("pinned") }
    let line = meta.joined(separator: " · ")
    if entry.kind == .image {
      return .image(store.imageURL(entry).flatMap(NSImage.init(contentsOf:)), meta: line)
    }
    return .text(String(entry.text.prefix(20000)), meta: line)
  }

  private static let dateFormat: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "d MMM HH:mm"
    return f
  }()

  static func age(_ date: Date, _ now: Date) -> String {
    let s = Int(now.timeIntervalSince(date))
    switch s {
    case ..<60: return "now"
    case ..<3600: return "\(s / 60)m"
    case ..<86400: return "\(s / 3600)h"
    default: return "\(s / 86400)d"
    }
  }
}
