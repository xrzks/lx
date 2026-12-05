import AppKit
import LxCore

/// One row of the result list: text on the left, a dim hint on the right.
struct PanelRow {
  var title: String
  var hint = ""
  var dim = false
  var icon: NSImage?
  /// Identifies the row across refreshes, so the selection can stay on it.
  var id = ""
}

/// One entry of the ⌘K menu; `key` is its shortcut, shown as the hint.
struct PanelAction {
  var title: String
  var key = ""
  var run: () -> Void
}

/// The floating text-only panel: a prompt and query line, then a list,
/// a detail pane, or both side by side.
final class Panel: NSPanel, NSWindowDelegate, NSTextFieldDelegate, NSTableViewDataSource,
  NSTableViewDelegate
{
  enum Layout { case list, listAndDetail, detail }

  static let font = mono(15)
  static let queryFont = mono(19)
  static let metaFont = mono(12.5)

  /// Iosevka Term, or the system monospace font when it is not installed.
  static func mono(_ size: CGFloat) -> NSFont {
    NSFont(name: "Iosevka-Term", size: size)
      ?? .monospacedSystemFont(ofSize: size * 0.9, weight: .regular)
  }

  var onQuery: ((String) -> Void)?
  var onSelect: ((Int) -> Void)?
  var onSubmit: ((Int) -> Void)?
  var onTab: ((Int) -> Bool)?
  var onCancel: (() -> Void)?
  var onKey: ((NSEvent, Int) -> Bool)?
  /// ↑ (-1) or ↓ (1) before it moves the selection; true means it was handled.
  var onHistory: ((Int) -> Bool)?
  /// The ⌘K menu for a row; none means ⌘K does nothing.
  var onActions: ((Int) -> [PanelAction])?

  /// Leaves room for an icon in front of every row; rows without one stay aligned.
  var showIcons = false {
    didSet { table.reloadData() }
  }

  private let prompt = NSTextField(labelWithString: "")
  private let field = NSTextField()
  private let separator = NSBox()
  private let table = NSTableView()
  private let listScroll = NSScrollView()
  let detailText = NSTextView()
  private let detailScroll = NSScrollView()
  let detailImage = NSImageView()
  let detailMeta = NSTextField(labelWithString: "")
  private let detailPane = NSView()

  /// The ⌘K overlay: the selected row's actions above the bottom-right corner, with their
  /// own filter line, while the list and preview stay visible behind.
  private let menuBox = NSView()
  private let menuEffect = NSVisualEffectView()
  private let menuTable = NSTableView()
  private let menuScroll = NSScrollView()
  private let menuSeparator = NSBox()
  private let menuField = NSTextField()
  private var menuActions: [PanelAction] = []
  private var menuShown: [PanelAction] = []
  private var menuOpen: Bool { !menuBox.isHidden }

  private var rows: [PanelRow] = []
  private var layoutMode = Layout.list
  private let size: NSSize
  private static let queryHeight: CGFloat = 52

  /// Shrinks the panel to the query line, keeping its top edge in place.
  var collapsed = false {
    didSet {
      guard collapsed != oldValue else { return }
      let height = currentHeight
      setFrame(
        NSRect(x: frame.minX, y: frame.maxY - height, width: size.width, height: height),
        display: isVisible)
      layoutPanel()
    }
  }

  private var currentHeight: CGFloat { collapsed ? Self.queryHeight : size.height }

  init(size: NSSize) {
    self.size = size
    super.init(
      contentRect: NSRect(origin: .zero, size: size),
      styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
      backing: .buffered, defer: false)
    isFloatingPanel = true
    level = .floating
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    hidesOnDeactivate = false
    isMovable = false
    backgroundColor = .clear
    isOpaque = false
    hasShadow = true
    delegate = self
    buildViews()
  }

  override var canBecomeKey: Bool { true }

  // MARK: - Public API

  var query: String {
    get { field.stringValue }
    set { field.stringValue = newValue }
  }

  var selectedIndex: Int { table.selectedRow }

  func setPrompt(_ text: String, placeholder: String) {
    prompt.stringValue = text
    prompt.isHidden = text.isEmpty
    field.placeholderString = placeholder
    layoutPanel()
  }

  func setLayout(_ layout: Layout) {
    layoutMode = layout
    layoutPanel()
  }

  /// Replaces the rows and selects `select` (clamped). Closes the ⌘K menu.
  func setRows(_ rows: [PanelRow], select: Int = 0) {
    closeMenu()
    self.rows = rows
    table.reloadData()
    let index = rows.isEmpty ? -1 : min(max(select, 0), rows.count - 1)
    if index >= 0 {
      table.selectRowIndexes([index], byExtendingSelection: false)
      table.scrollRowToVisible(index)
    } else {
      table.deselectAll(nil)
    }
    onSelect?(index)
  }

  func showDetail(text: String) {
    detailImage.isHidden = true
    detailScroll.isHidden = false
    detailText.string = text
    detailText.scrollToBeginningOfDocument(nil)
  }

  func showDetail(image: NSImage?) {
    detailScroll.isHidden = true
    detailImage.isHidden = false
    detailImage.image = image
  }

  func present() {
    let mouse = NSEvent.mouseLocation
    let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
    if let visible = screen?.visibleFrame {
      let origin = NSPoint(
        x: visible.midX - size.width / 2,
        y: visible.maxY - visible.height / 3 - currentHeight)
      setFrame(
        NSRect(origin: origin, size: NSSize(width: size.width, height: currentHeight)),
        display: false)
    }
    makeKeyAndOrderFront(nil)
    makeFirstResponder(field)
  }

  func dismiss() {
    closeMenu()
    orderOut(nil)
  }

  // MARK: - Views

  private func buildViews() {
    let background = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
    background.material = .menu
    background.blendingMode = .behindWindow
    background.state = .active
    background.maskImage = Self.roundedMask(radius: 12)
    contentView = background

    prompt.font = Self.queryFont
    prompt.textColor = .secondaryLabelColor
    prompt.isHidden = true

    field.font = Self.queryFont
    field.isBordered = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.delegate = self
    // Not usesSingleLineMode: it draws text ~5 pt higher than a label, breaking the prompt line.
    field.cell?.wraps = false
    field.cell?.isScrollable = true

    separator.boxType = .separator

    style(table, in: listScroll)
    table.doubleAction = #selector(doubleClicked)

    detailText.isEditable = false
    detailText.isSelectable = true
    detailText.drawsBackground = false
    detailText.font = Self.font
    detailText.textColor = .labelColor
    detailText.textContainerInset = NSSize(width: 6, height: 8)
    detailText.isVerticallyResizable = true
    detailText.autoresizingMask = [.width]
    detailText.minSize = .zero
    detailText.maxSize = NSSize(width: 100_000, height: 10_000_000)
    detailText.textContainer?.widthTracksTextView = true
    detailScroll.documentView = detailText
    detailScroll.drawsBackground = false
    detailScroll.hasVerticalScroller = true
    detailScroll.scrollerStyle = .overlay

    detailImage.imageScaling = .scaleProportionallyDown
    detailImage.isHidden = true
    detailMeta.font = Self.metaFont
    detailMeta.textColor = .tertiaryLabelColor
    detailMeta.lineBreakMode = .byTruncatingTail

    for view in [detailScroll, detailImage, detailMeta] { detailPane.addSubview(view) }
    buildMenu()
    for view in [prompt, field, separator, listScroll, detailPane, menuBox] {
      background.addSubview(view)
    }
    layoutPanel()
  }

  private func style(_ table: NSTableView, in scroll: NSScrollView) {
    table.addTableColumn(NSTableColumn(identifier: .init("row")))
    table.headerView = nil
    table.backgroundColor = .clear
    table.style = .plain
    table.intercellSpacing = .zero
    table.rowHeight = 26
    table.focusRingType = .none
    table.refusesFirstResponder = true
    table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
    table.dataSource = self
    table.delegate = self
    table.target = self
    scroll.documentView = table
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.scrollerStyle = .overlay
  }

  private func buildMenu() {
    menuBox.isHidden = true
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
    shadow.shadowBlurRadius = 14
    shadow.shadowOffset = NSSize(width: 0, height: -4)
    menuBox.shadow = shadow
    menuBox.wantsLayer = true

    menuEffect.material = .popover
    menuEffect.blendingMode = .withinWindow
    menuEffect.state = .active
    menuEffect.wantsLayer = true
    menuEffect.layer?.cornerRadius = 10
    menuEffect.layer?.masksToBounds = true
    menuEffect.layer?.borderWidth = 1
    menuEffect.layer?.borderColor = NSColor.separatorColor.cgColor

    style(menuTable, in: menuScroll)
    menuTable.doubleAction = #selector(menuDoubleClicked)
    menuSeparator.boxType = .separator
    menuField.font = Self.font
    menuField.isBordered = false
    menuField.drawsBackground = false
    menuField.focusRingType = .none
    menuField.placeholderString = "search actions"
    menuField.delegate = self
    menuField.cell?.wraps = false
    menuField.cell?.isScrollable = true

    for view in [menuScroll, menuSeparator, menuField] { menuEffect.addSubview(view) }
    menuBox.addSubview(menuEffect)
  }

  /// Sized for all of the item's actions, so filtering does not make it jump.
  private func layoutMenu() {
    let width: CGFloat = 280
    let fieldHeight: CGFloat = 36
    let listHeight = CGFloat(min(menuActions.count, 8)) * menuTable.rowHeight + 8
    menuBox.frame = NSRect(
      x: size.width - width - 14, y: 14, width: width, height: listHeight + fieldHeight)
    menuEffect.frame = menuBox.bounds
    let lineHeight = menuField.cell?.cellSize.height ?? 20
    menuField.frame = NSRect(
      x: 14, y: ((fieldHeight - lineHeight) / 2).rounded(), width: width - 28, height: lineHeight)
    menuSeparator.frame = NSRect(x: 0, y: fieldHeight, width: width, height: 1)
    menuScroll.frame = NSRect(x: 4, y: fieldHeight + 4, width: width - 8, height: listHeight - 8)
    menuTable.tableColumns.first?.width = menuScroll.contentSize.width
  }

  /// Plain frame layout; the panel only resizes when it collapses to the query line.
  private func layoutPanel() {
    let w = size.width
    let h = currentHeight
    let pad: CGFloat = 16
    let queryHeight = Self.queryHeight
    let lineY = h - queryHeight

    // Both fields get the same frame height and are centred, so prompt and query share a baseline.
    let lineHeight = field.cell?.cellSize.height ?? 22
    let textY = (lineY + (queryHeight - lineHeight) / 2).rounded()
    var x = pad
    if !prompt.isHidden {
      prompt.sizeToFit()
      prompt.frame = NSRect(x: x, y: textY, width: prompt.frame.width, height: lineHeight)
      x += prompt.frame.width + 4
    }
    field.frame = NSRect(x: x, y: textY, width: w - x - pad, height: lineHeight)
    separator.frame = NSRect(x: 0, y: lineY, width: w, height: 1)
    separator.isHidden = collapsed
    if collapsed {
      listScroll.isHidden = true
      detailPane.isHidden = true
      return
    }

    let body = NSRect(x: 6, y: 6, width: w - 12, height: lineY - 10)
    switch layoutMode {
    case .list:
      listScroll.isHidden = false
      detailPane.isHidden = true
      listScroll.frame = body
    case .detail:
      listScroll.isHidden = true
      detailPane.isHidden = false
      detailPane.frame = body.insetBy(dx: 6, dy: 0)
    case .listAndDetail:
      listScroll.isHidden = false
      detailPane.isHidden = false
      let listWidth = (body.width * 0.5).rounded()
      listScroll.frame = NSRect(x: body.minX, y: body.minY, width: listWidth, height: body.height)
      detailPane.frame = NSRect(
        x: body.minX + listWidth + 10, y: body.minY, width: body.width - listWidth - 16,
        height: body.height)
    }
    table.tableColumns.first?.width = listScroll.contentSize.width
    let pane = detailPane.bounds
    guard pane.width > 12, pane.height > 34 else { return }
    detailMeta.frame = NSRect(x: 6, y: 0, width: pane.width - 12, height: 18)
    let content = NSRect(x: 0, y: 22, width: pane.width, height: pane.height - 22)
    detailScroll.frame = content
    detailImage.frame = content.insetBy(dx: 6, dy: 6)
    detailText.frame.size.width = detailScroll.contentSize.width
  }

  private static func roundedMask(radius: CGFloat) -> NSImage {
    let edge = radius * 2 + 1
    let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
      NSColor.black.setFill()
      NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
      return true
    }
    image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
    image.resizingMode = .stretch
    return image
  }

  // MARK: - Keyboard

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    if mods == .command, event.keyCode == 0x28 {  // k
      if menuOpen { closeMenu() } else { openMenu() }
      return true
    }
    // Shortcuts still act on the selected item while the menu is open.
    if onKey?(event, selectedIndex) == true {
      closeMenu()
      return true
    }
    return super.performKeyEquivalent(with: event)
  }

  /// Esc from anywhere else, like the selectable detail text after a click. The query
  /// fields handle it themselves, so an input method can still cancel its composition.
  override func sendEvent(_ event: NSEvent) {
    let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    if event.type == .keyDown, event.keyCode == 0x35, mods.isEmpty,
      !isEditing(field), !isEditing(menuField)
    {
      if menuOpen { closeMenu() } else { onCancel?() }
      return
    }
    super.sendEvent(event)
  }

  private func isEditing(_ control: NSTextField) -> Bool {
    guard let editor = control.currentEditor() else { return false }
    return firstResponder === editor
  }

  func controlTextDidChange(_ obj: Notification) {
    if obj.object as? NSTextField === menuField {
      filterMenu()
      return
    }
    if field.stringValue.contains(where: \.isNewline) {
      field.stringValue = field.stringValue.split(whereSeparator: \.isNewline).joined(
        separator: " ")
    }
    onQuery?(field.stringValue)
  }

  func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    if control === menuField { return menuCommand(selector) }
    switch selector {
    case #selector(NSResponder.moveUp(_:)): if onHistory?(-1) != true { move(-1) }
    case #selector(NSResponder.moveDown(_:)): if onHistory?(1) != true { move(1) }
    case #selector(NSResponder.scrollPageUp(_:)), #selector(NSResponder.pageUp(_:)): move(-8)
    case #selector(NSResponder.scrollPageDown(_:)), #selector(NSResponder.pageDown(_:)): move(8)
    case #selector(NSResponder.insertNewline(_:)): onSubmit?(selectedIndex)
    case #selector(NSResponder.insertTab(_:)): return onTab?(selectedIndex) ?? false
    case #selector(NSResponder.cancelOperation(_:)): onCancel?()
    default: return false
    }
    return true
  }

  private func move(_ delta: Int) {
    if layoutMode == .detail {
      let clip = detailScroll.contentView
      let y = clip.bounds.origin.y + CGFloat(delta) * 3 * Self.font.boundingRectForFont.height
      let maxY = max(0, (detailScroll.documentView?.frame.height ?? 0) - clip.bounds.height)
      clip.scroll(to: NSPoint(x: 0, y: min(max(0, y), maxY)))
      detailScroll.reflectScrolledClipView(clip)
      return
    }
    step(table, delta)
  }

  private func step(_ table: NSTableView, _ delta: Int) {
    let count = table.numberOfRows
    guard count > 0 else { return }
    let next = min(max(table.selectedRow + delta, 0), count - 1)
    table.selectRowIndexes([next], byExtendingSelection: false)
    table.scrollRowToVisible(next)
  }

  @objc private func doubleClicked() {
    if table.clickedRow >= 0 { onSubmit?(table.clickedRow) }
  }

  // MARK: - Action menu

  private func openMenu() {
    guard !collapsed else { return }
    let actions = onActions?(selectedIndex) ?? []
    guard !actions.isEmpty else { return }
    menuActions = actions
    menuField.stringValue = ""
    layoutMenu()
    filterMenu()
    menuBox.isHidden = false
    makeFirstResponder(menuField)
  }

  /// Hides the menu and puts the cursor back at the end of the query.
  private func closeMenu() {
    guard menuOpen else { return }
    menuBox.isHidden = true
    menuActions = []
    menuShown = []
    makeFirstResponder(field)
    field.currentEditor()?.selectedRange = NSRange(
      location: (field.stringValue as NSString).length, length: 0)
  }

  private func filterMenu() {
    menuShown = menuActions.filter { Fuzzy.score(menuField.stringValue, $0.title) != nil }
    menuTable.reloadData()
    if menuShown.isEmpty {
      menuTable.deselectAll(nil)
    } else {
      menuTable.selectRowIndexes([0], byExtendingSelection: false)
      menuTable.scrollRowToVisible(0)
    }
  }

  private func runMenu(_ index: Int) {
    guard menuShown.indices.contains(index) else { return }
    let action = menuShown[index]
    closeMenu()
    action.run()
  }

  private func menuCommand(_ selector: Selector) -> Bool {
    switch selector {
    case #selector(NSResponder.moveUp(_:)): step(menuTable, -1)
    case #selector(NSResponder.moveDown(_:)): step(menuTable, 1)
    case #selector(NSResponder.insertNewline(_:)): runMenu(menuTable.selectedRow)
    case #selector(NSResponder.cancelOperation(_:)): closeMenu()
    case #selector(NSResponder.insertTab(_:)): break
    default: return false
    }
    return true
  }

  @objc private func menuDoubleClicked() {
    if menuTable.clickedRow >= 0 { runMenu(menuTable.clickedRow) }
  }

  func windowDidResignKey(_ notification: Notification) {
    dismiss()
  }

  // MARK: - Table

  func numberOfRows(in tableView: NSTableView) -> Int {
    tableView === menuTable ? menuShown.count : rows.count
  }

  func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
    RowBackground()
  }

  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView?
  {
    let cell =
      tableView.makeView(withIdentifier: RowCell.id, owner: nil) as? RowCell ?? RowCell()
    if tableView === menuTable {
      let action = menuShown[row]
      cell.show(PanelRow(title: action.title, hint: action.key), iconColumn: false)
    } else {
      cell.show(rows[row], iconColumn: showIcons)
    }
    return cell
  }

  func tableViewSelectionDidChange(_ notification: Notification) {
    guard notification.object as? NSTableView === table else { return }
    // A click on another row leaves the menu's item behind.
    closeMenu()
    onSelect?(selectedIndex)
  }
}

/// A row: title left, hint right, both monospace.
private final class RowCell: NSTableCellView {
  static let id = NSUserInterfaceItemIdentifier("RowCell")
  private let title = NSTextField(labelWithString: "")
  private let hint = NSTextField(labelWithString: "")
  private let icon = NSImageView()
  private var iconColumn = false

  init() {
    super.init(frame: .zero)
    identifier = Self.id
    title.font = Panel.font
    title.lineBreakMode = .byTruncatingTail
    title.cell?.truncatesLastVisibleLine = true
    hint.font = Panel.font
    hint.textColor = .tertiaryLabelColor
    hint.alignment = .right
    hint.lineBreakMode = .byTruncatingHead
    icon.imageScaling = .scaleProportionallyUpOrDown
    addSubview(icon)
    addSubview(title)
    addSubview(hint)
  }

  required init?(coder: NSCoder) { fatalError("unused") }

  func show(_ row: PanelRow, iconColumn: Bool) {
    self.iconColumn = iconColumn
    icon.image = iconColumn ? row.icon : nil
    icon.isHidden = !iconColumn
    title.stringValue = row.title
    title.textColor = row.dim ? .secondaryLabelColor : .labelColor
    hint.stringValue = row.hint
    needsLayout = true
  }

  override func layout() {
    super.layout()
    hint.sizeToFit()
    let h = title.intrinsicContentSize.height
    let y = (bounds.height - h) / 2
    // A long hint, like a folder path, gives way to the title.
    let hintWidth = hint.stringValue.isEmpty ? 0 : min(hint.frame.width, bounds.width * 0.45)
    hint.frame = NSRect(x: bounds.width - hintWidth - 10, y: y, width: hintWidth, height: h)
    let iconSize: CGFloat = 18
    icon.frame = NSRect(
      x: 10, y: (bounds.height - iconSize) / 2, width: iconSize, height: iconSize)
    let x: CGFloat = iconColumn ? 10 + iconSize + 8 : 10
    title.frame = NSRect(x: x, y: y, width: bounds.width - hintWidth - x - 20, height: h)
  }
}

/// A quiet fill for the selected row instead of the accent-coloured highlight.
private final class RowBackground: NSTableRowView {
  override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }

  override func drawSelection(in dirtyRect: NSRect) {
    NSColor.labelColor.withAlphaComponent(0.1).setFill()
    NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 1), xRadius: 6, yRadius: 6).fill()
  }
}
