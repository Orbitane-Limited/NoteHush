import AppKit

private final class TopDownTabStackView: NSStackView {
  override var isFlipped: Bool { true }
}

/// Stable native buttons keep focus when selection or dirty state changes.
@MainActor
final class TabBarView: NSView {
  enum Orientation: Equatable {
    case horizontal, vertical
  }

  private struct Item {
    let id: UUID
    let cell: NSStackView
    let button: TabButton
    let close: NSButton
    let horizontalButtonWidth: NSLayoutConstraint
    let verticalButtonHeight: NSLayoutConstraint
    let horizontalCellHeight: NSLayoutConstraint
    let verticalCellWidth: NSLayoutConstraint
  }

  private let scroll = NSScrollView()
  private let stack = TopDownTabStackView()
  private let controls = NSStackView()
  private let overflow = NSButton()
  private let insertion = NSBox()
  private var items: [Item] = []
  private var horizontalStackExtent: NSLayoutConstraint?
  private var verticalStackExtent: NSLayoutConstraint?
  private var horizontalOverflowSize: NSLayoutConstraint?
  private var verticalOverflowSize: NSLayoutConstraint?
  private var verticalScrollWidth: NSLayoutConstraint?
  private(set) var orientation: Orientation = .horizontal
  var onSelect: ((UUID) -> Void)?
  var onClose: ((UUID) -> Void)?
  var onMove: ((UUID, Int) -> Void)?
  var canManage: (() -> Bool)?

  override init(frame: NSRect) {
    super.init(frame: frame)
    controls.orientation = .horizontal
    controls.alignment = .centerY
    controls.spacing = 4
    stack.orientation = .horizontal
    stack.spacing = 4
    stack.translatesAutoresizingMaskIntoConstraints = false
    scroll.drawsBackground = false
    scroll.hasHorizontalScroller = true
    scroll.autohidesScrollers = true
    scroll.documentView = stack
    overflow.image = NSImage(systemSymbolName: "list.bullet", accessibilityDescription: nil)
    overflow.bezelStyle = .regularSquare
    overflow.isBordered = false
    overflow.contentTintColor = NoteHushPalette.secondaryText
    overflow.target = self
    overflow.action = #selector(showAllTabs(_:))
    overflow.toolTip = String(localized: "All Tabs")
    overflow.setAccessibilityLabel(String(localized: "All Tabs"))
    overflow.setAccessibilityIdentifier("all-tabs")
    overflow.translatesAutoresizingMaskIntoConstraints = false
    controls.addArrangedSubview(scroll)
    controls.addArrangedSubview(overflow)
    controls.translatesAutoresizingMaskIntoConstraints = false
    addSubview(controls)
    NSLayoutConstraint.activate([
      controls.leadingAnchor.constraint(equalTo: leadingAnchor),
      controls.trailingAnchor.constraint(equalTo: trailingAnchor),
      controls.topAnchor.constraint(equalTo: topAnchor),
      controls.bottomAnchor.constraint(equalTo: bottomAnchor),
      stack.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
      stack.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
    ])
    horizontalStackExtent = stack.heightAnchor.constraint(equalTo: scroll.contentView.heightAnchor)
    verticalStackExtent = stack.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor)
    horizontalOverflowSize = overflow.widthAnchor.constraint(equalToConstant: 32)
    verticalOverflowSize = overflow.heightAnchor.constraint(equalToConstant: 32)
    verticalScrollWidth = scroll.widthAnchor.constraint(equalTo: controls.widthAnchor)
    horizontalStackExtent?.isActive = true
    horizontalOverflowSize?.isActive = true
    scroll.hasHorizontalScroller = true
    scroll.hasVerticalScroller = false
    scroll.autohidesScrollers = true
    scroll.scrollerStyle = .overlay
    insertion.boxType = .custom
    insertion.borderWidth = 0
    insertion.fillColor = NoteHushPalette.accent
    insertion.isHidden = true
    addSubview(insertion)
    registerForDraggedTypes([TabButton.dragType])
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    for item in items { refreshAppearance(of: item) }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  func setOrientation(_ value: Orientation) {
    guard orientation != value else { return }
    orientation = value
    let isVertical = value == .vertical
    controls.orientation = isVertical ? .vertical : .horizontal
    controls.alignment = isVertical ? .leading : .centerY
    stack.orientation = isVertical ? .vertical : .horizontal
    stack.alignment = isVertical ? .leading : .centerY
    stack.spacing = isVertical ? 2 : 4
    scroll.hasHorizontalScroller = !isVertical
    scroll.hasVerticalScroller = isVertical
    horizontalStackExtent?.isActive = !isVertical
    verticalStackExtent?.isActive = isVertical
    horizontalOverflowSize?.isActive = !isVertical
    verticalOverflowSize?.isActive = isVertical
    verticalScrollWidth?.isActive = isVertical
    for item in items {
      item.horizontalButtonWidth.isActive = !isVertical
      item.verticalButtonHeight.isActive = isVertical
      item.horizontalCellHeight.isActive = !isVertical
      item.verticalCellWidth.isActive = isVertical
    }
    needsLayout = true
    if let selected = items.first(where: { $0.button.state == .on }) { reveal(selected.id) }
  }

  func update(_ tabs: [EditorTab], selectedID: UUID?) {
    let ids = tabs.map(\.id)
    for item in items where !ids.contains(item.id) {
      item.horizontalCellHeight.isActive = false
      item.verticalCellWidth.isActive = false
      stack.removeArrangedSubview(item.cell)
      item.cell.removeFromSuperview()
    }
    items = tabs.map { tab in
      if let existing = items.first(where: { $0.id == tab.id }) { return existing }
      let button = TabButton(title: tab.title, target: self, action: #selector(selectTab(_:)))
      button.tabID = tab.id
      button.owner = self
      button.setButtonType(.pushOnPushOff)
      button.bezelStyle = .regularSquare
      button.isBordered = false
      button.alignment = .left
      button.font = .monospacedSystemFont(ofSize: 13, weight: .medium)
      button.contentTintColor = NoteHushPalette.text
      button.wantsLayer = true
      button.layer?.cornerRadius = 8
      button.layer?.masksToBounds = true
      button.lineBreakMode = .byTruncatingTail
      button.focusRingType = .exterior
      button.setAccessibilityIdentifier("tab-\(tab.id.uuidString)")
      button.setAccessibilityRole(.radioButton)
      button.setAccessibilityRoleDescription(String(localized: "tab"))
      button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
      let close = NSButton(
        image: NSImage(systemSymbolName: "xmark", accessibilityDescription: nil) ?? NSImage(),
        target: self, action: #selector(closeTab(_:)))
      close.identifier = NSUserInterfaceItemIdentifier(tab.id.uuidString)
      close.isBordered = false
      close.contentTintColor = NoteHushPalette.secondaryText
      close.setAccessibilityIdentifier("close-tab-\(tab.id.uuidString)")
      let cell = NSStackView(views: [button, close])
      cell.spacing = 0
      cell.orientation = .horizontal
      let item = Item(
        id: tab.id, cell: cell, button: button, close: close,
        horizontalButtonWidth: button.widthAnchor.constraint(equalToConstant: 144),
        verticalButtonHeight: button.heightAnchor.constraint(equalToConstant: 32),
        horizontalCellHeight: cell.heightAnchor.constraint(equalTo: stack.heightAnchor),
        verticalCellWidth: cell.widthAnchor.constraint(equalTo: stack.widthAnchor))
      close.widthAnchor.constraint(equalToConstant: 24).isActive = true
      item.verticalButtonHeight.isActive = orientation == .vertical
      item.horizontalButtonWidth.isActive = orientation == .horizontal
      return item
    }
    // Keep native view and accessibility order aligned. Reuse controls and only
    // restack when identities/order change, never for typing or selection updates.
    let ordered = items.map(\.cell)
    if stack.arrangedSubviews != ordered {
      let focused = window?.firstResponder as? NSView
      let restoreFocus = focused?.isDescendant(of: stack) == true
      for item in items {
        item.horizontalCellHeight.isActive = false
        item.verticalCellWidth.isActive = false
      }
      for view in stack.arrangedSubviews {
        stack.removeArrangedSubview(view)
        view.removeFromSuperview()
      }
      for cell in ordered { stack.addArrangedSubview(cell) }
      for item in items {
        item.horizontalCellHeight.isActive = orientation == .horizontal
        item.verticalCellWidth.isActive = orientation == .vertical
      }
      if restoreFocus { window?.makeFirstResponder(focused) }
    }
    for (index, tab) in tabs.enumerated() {
      let item = items[index]
      item.button.title = tab.title + (tab.isDirty ? " •" : "")
      item.button.toolTip = tab.title
      item.button.state = tab.id == selectedID ? .on : .off
      refreshAppearance(of: item, isDirty: tab.isDirty)
      item.button.setAccessibilityLabel(
        tab.title + String(localized: ", tab \(index + 1) of \(tabs.count)")
          + (tab.isDirty ? String(localized: ", unsaved changes") : ""))
      item.close.setAccessibilityLabel(String(localized: "Close \(tab.title)"))
      item.close.toolTip = String(localized: "Close \(tab.title)")
      item.close.isEnabled = canManage?() == true
    }
  }

  private func refreshAppearance(of item: Item, isDirty: Bool? = nil) {
    item.button.layer?.backgroundColor =
      item.button.state == .on ? cgColor(for: NoteHushPalette.selectedTab) : nil
    item.button.contentTintColor = NoteHushPalette.text
    let closeColor = isDirty == true ? NoteHushPalette.accent : NoteHushPalette.secondaryText
    item.close.contentTintColor = closeColor
  }

  private func cgColor(for color: NSColor) -> CGColor {
    var resolved: CGColor?
    effectiveAppearance.performAsCurrentDrawingAppearance { resolved = color.cgColor }
    return resolved ?? NSColor.clear.cgColor
  }

  func reveal(_ id: UUID) {
    layoutSubtreeIfNeeded()
    if let item = items.first(where: { $0.id == id }) { stack.scrollToVisible(item.cell.frame) }
  }

  @objc private func selectTab(_ sender: TabButton) { onSelect?(sender.tabID) }
  @objc private func closeTab(_ sender: NSButton) {
    guard let value = sender.identifier?.rawValue, let id = UUID(uuidString: value) else { return }
    onClose?(id)
  }

  @objc func showAllTabs(_ sender: Any?) {
    let menu = allTabsMenu()
    menu.popUp(
      positioning: nil, at: NSPoint(x: overflow.frame.minX, y: overflow.frame.minY), in: self)
  }

  func allTabsMenu() -> NSMenu {
    let menu = NSMenu(title: String(localized: "All Tabs"))
    for (index, item) in items.enumerated() {
      let entry = NSMenuItem(
        title: "\(index + 1). \(item.button.title)", action: #selector(chooseTab(_:)),
        keyEquivalent: "")
      entry.target = self
      entry.representedObject = item.id
      entry.state = item.button.state
      menu.addItem(entry)
    }
    return menu
  }

  @objc private func chooseTab(_ sender: NSMenuItem) {
    if let id = sender.representedObject as? UUID { onSelect?(id) }
  }

  private func source(_ sender: any NSDraggingInfo) -> TabButton? {
    guard canManage?() == true, let source = sender.draggingSource as? TabButton,
      source.owner === self,
      sender.draggingPasteboard.string(forType: TabButton.dragType) == source.tabID.uuidString,
      items.contains(where: { $0.id == source.tabID })
    else { return nil }
    return source
  }

  override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
    draggingUpdated(sender)
  }

  override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
    guard source(sender) != nil else {
      logTestDrag("update rejected source")
      return []
    }
    let location = convert(sender.draggingLocation, from: nil)
    guard scroll.frame.contains(location) else {
      logTestDrag("update outside scroll view")
      insertion.isHidden = true
      return []
    }
    var bounds = scroll.contentView.bounds
    if orientation == .horizontal {
      let delta: CGFloat =
        location.x < scroll.frame.minX + 24
        ? -24
        : (location.x > scroll.frame.maxX - 24 ? 24 : 0)
      bounds.origin.x += delta
    } else {
      let delta: CGFloat
      if scroll.contentView.isFlipped {
        delta =
          location.y < scroll.frame.minY + 24
          ? -24
          : (location.y > scroll.frame.maxY - 24 ? 24 : 0)
      } else {
        delta =
          location.y < scroll.frame.minY + 24
          ? 24
          : (location.y > scroll.frame.maxY - 24 ? -24 : 0)
      }
      bounds.origin.y += delta
    }
    scroll.contentView.scroll(to: scroll.contentView.constrainBoundsRect(bounds).origin)
    scroll.reflectScrolledClipView(scroll.contentView)
    let slot = dropSlot(sender)
    logTestDrag("update orientation=\(orientation) slot=\(slot)")
    if orientation == .horizontal {
      let x = slot < items.count ? items[slot].cell.frame.minX : stack.bounds.maxX
      let point = convert(NSPoint(x: x, y: 0), from: stack)
      insertion.frame = NSRect(x: point.x - 2, y: 3, width: 2, height: 26)
    } else {
      let y: CGFloat
      if slot < items.count {
        let frame = items[slot].cell.frame
        y = stack.isFlipped ? frame.minY : frame.maxY
      } else {
        y = stack.isFlipped ? stack.bounds.maxY : stack.bounds.minY
      }
      let point = convert(NSPoint(x: 0, y: y), from: stack)
      insertion.frame = NSRect(
        x: scroll.frame.minX + 3, y: point.y - 1, width: scroll.frame.width - 6, height: 2)
    }
    insertion.isHidden = false
    return .move
  }

  private func dropSlot(_ sender: any NSDraggingInfo) -> Int {
    let point = convert(sender.draggingLocation, from: nil)
    if orientation == .horizontal {
      return items.firstIndex(where: {
        point.x < $0.cell.convert($0.cell.bounds, to: self).midX
      }) ?? items.count
    }
    guard let first = items.first, let last = items.last else { return 0 }
    let firstFrame = first.cell.convert(first.cell.bounds, to: self)
    let lastFrame = last.cell.convert(last.cell.bounds, to: self)
    let visualOrderIncreasesY = firstFrame.midY < lastFrame.midY
    return items.firstIndex { item in
      let midpoint = item.cell.convert(item.cell.bounds, to: self).midY
      return visualOrderIncreasesY ? point.y <= midpoint : point.y >= midpoint
    } ?? items.count
  }

  override func draggingExited(_ sender: (any NSDraggingInfo)?) { insertion.isHidden = true }

  override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
    insertion.isHidden = true
    guard let source = source(sender),
      scroll.frame.contains(convert(sender.draggingLocation, from: nil)),
      let old = items.firstIndex(where: { $0.id == source.tabID })
    else {
      logTestDrag("operation rejected")
      return false
    }
    let slot = dropSlot(sender)
    logTestDrag("operation old=\(old) slot=\(slot)")
    onMove?(source.tabID, slot > old ? slot - 1 : slot)
    return true
  }

  private func logTestDrag(_ message: String) {
    #if DEBUG && NOTEHUSH_REQUIRE_TEST_WORKSPACE
      guard ProcessInfo.processInfo.environment["NOTEHUSH_TEST_WORKSPACE"] != nil else { return }
      print("NoteHush tab drag diagnostic: \(message)")
    #endif
  }
}

@MainActor
private final class TabButton: NSButton, NSDraggingSource {
  static let dragType = NSPasteboard.PasteboardType("pk.codehub.NoteHush.tab-identity")
  var tabID = UUID()
  weak var owner: TabBarView?

  override func mouseDown(with event: NSEvent) {
    let start = event.locationInWindow
    #if DEBUG && NOTEHUSH_REQUIRE_TEST_WORKSPACE
      if ProcessInfo.processInfo.environment["NOTEHUSH_TEST_WORKSPACE"] != nil {
        print("NoteHush tab drag diagnostic: mouse down")
      }
    #endif
    highlight(true)
    defer { highlight(false) }
    while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
      if next.type == .leftMouseUp {
        if bounds.contains(convert(next.locationInWindow, from: nil)) { performClick(nil) }
        return
      }
      let point = next.locationInWindow
      guard hypot(point.x - start.x, point.y - start.y) > 4, owner?.canManage?() == true else {
        continue
      }
      #if DEBUG && NOTEHUSH_REQUIRE_TEST_WORKSPACE
        if ProcessInfo.processInfo.environment["NOTEHUSH_TEST_WORKSPACE"] != nil {
          print("NoteHush tab drag diagnostic: session started")
        }
      #endif
      let value = NSPasteboardItem()
      value.setString(tabID.uuidString, forType: Self.dragType)
      let item = NSDraggingItem(pasteboardWriter: value)
      item.setDraggingFrame(
        NSRect(origin: convert(point, from: nil), size: NSSize(width: 24, height: 24)),
        contents: NSImage(systemSymbolName: "doc.text", accessibilityDescription: nil))
      let session = beginDraggingSession(with: [item], event: next, source: self)
      session.animatesToStartingPositionsOnCancelOrFail = false
      return
    }
  }

  func draggingSession(
    _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
  ) -> NSDragOperation {
    context == .withinApplication ? .move : []
  }
}
