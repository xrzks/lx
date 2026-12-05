import AppKit
import LxCore

/// The ⇧⌘V panel: search clipboard history, Enter copies the entry back.
final class ClipboardController {
  private let panel = Panel(size: NSSize(width: 860, height: 440))
  private let store: ClipboardStore
  private var all: [ClipEntry] = []
  private var shown: [ClipEntry] = []

  init(store: ClipboardStore) {
    self.store = store
    panel.setPrompt("", placeholder: "search clipboard")
    panel.setLayout(.listAndDetail)
    panel.onQuery = { [weak self] _ in self?.refilter(keep: nil) }
    panel.onSelect = { [weak self] in self?.preview($0) }
    panel.onSubmit = { [weak self] in self?.copy($0) }
    panel.onCancel = { [weak self] in self?.panel.dismiss() }
    panel.onKey = { [weak self] in self?.key($0, $1) ?? false }
  }

  func toggle() {
    if panel.isVisible {
      panel.dismiss()
      return
    }
    panel.query = ""
    reload(keep: nil)
    panel.present()
  }

  /// Called after a new clip is stored, so an open panel stays current.
  func historyChanged() {
    if panel.isVisible { reload(keep: selected?.id) }
  }

  private var selected: ClipEntry? {
    shown.indices.contains(panel.selectedIndex) ? shown[panel.selectedIndex] : nil
  }

  private func reload(keep id: Int64?) {
    all = (try? store.list()) ?? []
    refilter(keep: id)
  }

  private func refilter(keep id: Int64?) {
    let previous = panel.selectedIndex
    shown = ClipboardStore.filter(all, query: panel.query)
    let now = Date()
    let rows = shown.map { entry in
      PanelRow(title: (entry.pinned ? "* " : "") + entry.title, hint: Self.age(entry.date, now))
    }
    let index = id.flatMap { id in shown.firstIndex { $0.id == id } } ?? (id == nil ? 0 : previous)
    panel.setRows(rows, select: index)
    if shown.isEmpty {
      panel.showDetail(text: all.isEmpty ? "nothing copied yet" : "no match")
      panel.detailMeta.stringValue = ""
    }
  }

  private func preview(_ index: Int) {
    guard shown.indices.contains(index) else { return }
    let entry = shown[index]
    switch entry.kind {
    case .image:
      panel.showDetail(image: store.imageURL(entry).flatMap(NSImage.init(contentsOf:)))
    case .text, .rich, .files:
      panel.showDetail(text: String(entry.text.prefix(20000)))
    }
    var meta = [entry.app, Self.dateFormat.string(from: entry.date)].compactMap { $0 }
    if entry.kind == .text || entry.kind == .rich { meta.append("\(entry.text.count) chars") }
    if entry.kind == .rich { meta.append("rich") }
    if entry.pinned { meta.append("pinned") }
    panel.detailMeta.stringValue = meta.joined(separator: " · ")
  }

  private func copy(_ index: Int) {
    guard shown.indices.contains(index) else { return }
    ClipboardWatcher.write(shown[index], store: store)
    panel.dismiss()
  }

  /// ⌘P pins or unpins, ⌘⌫ deletes.
  private func key(_ event: NSEvent, _ index: Int) -> Bool {
    let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    guard mods == .command, shown.indices.contains(index) else { return false }
    let entry = shown[index]
    switch event.keyCode {
    case 0x23:  // p
      try? store.setPinned(id: entry.id, !entry.pinned)
      reload(keep: entry.id)
    case 0x33:  // delete
      try? store.delete(id: entry.id)
      reload(keep: -1)
    default:
      return false
    }
    return true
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
