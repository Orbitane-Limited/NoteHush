import AppKit
import NoteHushCore

@MainActor
final class PreferencesWindowController: NSWindowController, NSTextFieldDelegate, NSWindowDelegate {
  private enum Section: String, CaseIterable {
    case editor, appearance, files, shortcuts

    var title: String {
      switch self {
      case .editor: String(localized: "Editor")
      case .appearance: String(localized: "Appearance")
      case .files: String(localized: "Files & Saving")
      case .shortcuts: String(localized: "Shortcuts")
      }
    }
  }

  private var preferences: EditorPreferences
  private let onChange: (EditorPreferences) -> Void
  private let root = PaletteStackView(fillColor: NoteHushPalette.canvas)
  private let sidebar = PaletteStackView(fillColor: NoteHushPalette.rail)
  private let contentHost = PaletteView(fillColor: NoteHushPalette.editor)
  private let family = NSPopUpButton()
  private let face = NSPopUpButton()
  private let size = NSTextField()
  private let appearance = NSPopUpButton()
  private let zoom = NSPopUpButton()
  private let wrap = NSButton(
    checkboxWithTitle: String(localized: "Wrap long lines"), target: nil, action: nil)
  private let spelling = NSButton(
    checkboxWithTitle: String(localized: "Check spelling while typing"), target: nil, action: nil)
  private var faceNames: [String] = []
  private var publishingChange = false
  private var sectionButtons: [Section: NSButton] = [:]
  private var sectionPages: [Section: NSView] = [:]

  init(preferences: EditorPreferences, onChange: @escaping (EditorPreferences) -> Void) {
    self.preferences = preferences
    self.onChange = onChange
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 720, height: 460),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.title = String(localized: "Settings")
    window.minSize = NSSize(width: 650, height: 420)
    window.tabbingMode = .disallowed
    window.isReleasedWhenClosed = false
    window.center()
    super.init(window: window)
    window.delegate = self
    buildInterface()
    refresh(preferences)
    window.initialFirstResponder = family
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  override func showWindow(_ sender: Any?) {
    super.showWindow(sender)
    showSection(.editor)
    window?.makeFirstResponder(family)
  }

  func windowWillClose(_ notification: Notification) {
    guard let window, !window.makeFirstResponder(nil) else { return }
    // Invalid numeric input must not keep Settings open or survive invisibly
    // in its field editor. A valid edit already committed through the delegate.
    window.endEditing(for: size)
    size.doubleValue = preferences.fontSize
  }

  func refresh(_ value: EditorPreferences) {
    guard !publishingChange else { return }
    preferences = value.normalized
    window?.appearance = preferences.appKitAppearance
    let selectedFamily =
      preferences.fontName == nil ? nil : preferences.font(zoomed: false).familyName
    family.selectItem(at: 0)
    if let selectedFamily { family.selectItem(withTitle: selectedFamily) }
    rebuildFaces()
    size.doubleValue = preferences.fontSize
    appearance.selectItem(
      at: EditorPreferences.Appearance.allCases.firstIndex(of: preferences.appearance) ?? 0)
    zoom.removeAllItems()
    let steps = Set(EditorPreferences.zoomSteps + [preferences.zoomPercent]).sorted()
    for step in steps {
      zoom.addItem(withTitle: String(localized: "\(step)%"))
      zoom.lastItem?.tag = step
    }
    zoom.selectItem(withTag: preferences.zoomPercent)
    wrap.state = preferences.wordWrap ? .on : .off
    spelling.state = preferences.checksSpelling ? .on : .off
  }

  private func rebuildFaces() {
    face.removeAllItems()
    faceNames.removeAll()
    if family.indexOfSelectedItem == 0 {
      face.addItem(withTitle: String(localized: "Regular"))
      face.isEnabled = false
      return
    }
    face.isEnabled = true
    let members =
      NSFontManager.shared.availableMembers(ofFontFamily: family.titleOfSelectedItem ?? "") ?? []
    for member in members {
      guard member.count >= 2, let name = member[0] as? String, let title = member[1] as? String
      else { continue }
      faceNames.append(name)
      face.addItem(withTitle: title)
    }
    if let name = preferences.fontName, let index = faceNames.firstIndex(of: name) {
      face.selectItem(at: index)
    }
  }

  @objc private func changeFamily(_ sender: Any?) {
    preferences.fontName =
      family.indexOfSelectedItem == 0
      ? nil
      : NSFontManager.shared.font(
        withFamily: family.titleOfSelectedItem ?? "", traits: [], weight: 5,
        size: preferences.fontSize)?.fontName
    rebuildFaces()
    commit()
  }

  @objc private func changeFace(_ sender: Any?) {
    guard faceNames.indices.contains(face.indexOfSelectedItem) else { return }
    preferences.fontName = faceNames[face.indexOfSelectedItem]
    commit()
  }

  func controlTextDidEndEditing(_ notification: Notification) {
    guard let number = size.objectValue as? NSNumber else {
      size.doubleValue = preferences.fontSize
      return
    }
    preferences.fontSize = number.doubleValue
    preferences = preferences.normalized
    size.doubleValue = preferences.fontSize
    commit()
  }

  @objc private func changeAppearance(_ sender: Any?) {
    let values = EditorPreferences.Appearance.allCases
    guard values.indices.contains(appearance.indexOfSelectedItem) else { return }
    preferences.appearance = values[appearance.indexOfSelectedItem]
    commit()
  }

  @objc private func changeZoom(_ sender: Any?) {
    preferences.zoomPercent = zoom.selectedTag()
    commit()
  }

  @objc private func changeWrap(_ sender: Any?) {
    preferences.wordWrap = wrap.state == .on
    commit()
  }

  @objc private func changeSpelling(_ sender: Any?) {
    preferences.checksSpelling = spelling.state == .on
    commit()
  }

  private func commit() {
    preferences = preferences.normalized
    // Finishing a field edit can precede a popup's action. A full refresh here
    // would reset the popup's pending selection (including through onChange).
    // User actions update their own controls; external changes still use refresh.
    publishingChange = true
    onChange(preferences)
    publishingChange = false
    window?.appearance = preferences.appKitAppearance
  }

  private func buildInterface() {
    family.addItem(withTitle: String(localized: "System Monospaced"))
    family.addItems(
      withTitles: NSFontManager.shared.availableFontFamilies.sorted {
        $0.localizedStandardCompare($1) == .orderedAscending
      })
    for (control, action, identifier, label) in [
      (family, #selector(changeFamily(_:)), "font-family", String(localized: "Font family")),
      (face, #selector(changeFace(_:)), "font-face", String(localized: "Font face")),
      (appearance, #selector(changeAppearance(_:)), "appearance", String(localized: "Appearance")),
      (zoom, #selector(changeZoom(_:)), "zoom", String(localized: "Zoom")),
    ] {
      control.target = self
      control.action = action
      control.setAccessibilityIdentifier(identifier)
      control.setAccessibilityLabel(label)
      control.widthAnchor.constraint(equalToConstant: 270).isActive = true
    }
    appearance.addItems(withTitles: [
      String(localized: "System"), String(localized: "Light"), String(localized: "Dark"),
    ])
    let formatter = NumberFormatter()
    formatter.numberStyle = .decimal
    formatter.minimum = 8
    formatter.maximum = 72
    formatter.maximumFractionDigits = 2
    size.formatter = formatter
    size.delegate = self
    size.setAccessibilityIdentifier("font-size")
    size.setAccessibilityLabel(String(localized: "Font size in points, 8 to 72"))
    size.widthAnchor.constraint(equalToConstant: 80).isActive = true
    wrap.target = self
    wrap.action = #selector(changeWrap(_:))
    wrap.setAccessibilityIdentifier("word-wrap")
    spelling.target = self
    spelling.action = #selector(changeSpelling(_:))
    spelling.setAccessibilityIdentifier("check-spelling")
    let editorGrid = grid([
      [settingLabel(String(localized: "Font")), family],
      [settingLabel(String(localized: "Face")), face],
      [settingLabel(String(localized: "Text size")), size],
      [NSGridCell.emptyContentView, wrap],
      [NSGridCell.emptyContentView, spelling],
    ])
    let appearanceGrid = grid([
      [settingLabel(String(localized: "Appearance")), appearance],
      [settingLabel(String(localized: "Zoom")), zoom],
    ])
    let editorHelp = settingDescription(
      String(
        localized:
          "Applies to every tab. Zoom changes the screen only. Printing uses the chosen text size and wraps to the page."
      ))
    let filesHelp = settingDescription(
      String(
        localized:
          "Drafts and open-tab state are recovered from a private folder on this Mac. NoteHush does not upload note text. Use Save or Save As to create or update a document file."
      ))
    let shortcuts = grid([
      [settingLabel(String(localized: "New tab")), shortcutLabel("⌘N")],
      [settingLabel(String(localized: "Open file")), shortcutLabel("⌘O")],
      [settingLabel(String(localized: "Save")), shortcutLabel("⌘S")],
      [settingLabel(String(localized: "Find")), shortcutLabel("⌘F")],
      [settingLabel(String(localized: "Find and replace")), shortcutLabel("⌘⌥F")],
      [settingLabel(String(localized: "Go to line")), shortcutLabel("⌘L")],
      [settingLabel(String(localized: "Close tab")), shortcutLabel("⌘W")],
      [settingLabel(String(localized: "Quit NoteHush")), shortcutLabel("⌘Q")],
    ])
    sectionPages = [
      .editor: settingsPage(
        title: String(localized: "Text"),
        subtitle: String(localized: "Set the typeface and editing behavior for your notes."),
        content: editorGrid, footer: editorHelp),
      .appearance: settingsPage(
        title: String(localized: "Appearance"),
        subtitle: String(localized: "Choose the color theme and screen zoom."),
        content: appearanceGrid),
      .files: settingsPage(
        title: String(localized: "Files & Saving"),
        subtitle: String(localized: "Your drafts stay on this Mac."),
        content: filesHelp),
      .shortcuts: settingsPage(
        title: String(localized: "Shortcuts"),
        subtitle: String(localized: "Keep common actions close at hand."),
        content: shortcuts),
    ]
    root.orientation = .horizontal
    root.alignment = .height
    root.spacing = 0
    root.translatesAutoresizingMaskIntoConstraints = false
    sidebar.orientation = .vertical
    sidebar.alignment = .leading
    sidebar.spacing = 6
    sidebar.edgeInsets = NSEdgeInsets(top: 26, left: 14, bottom: 18, right: 14)
    sidebar.widthAnchor.constraint(equalToConstant: 184).isActive = true
    let sidebarHeading = settingLabel(String(localized: "SETTINGS"))
    sidebarHeading.font = .systemFont(ofSize: 11, weight: .semibold)
    sidebar.addArrangedSubview(sidebarHeading)
    let gap = NSView()
    gap.heightAnchor.constraint(equalToConstant: 14).isActive = true
    sidebar.addArrangedSubview(gap)
    for section in Section.allCases {
      let button = NSButton(
        title: section.title, target: self, action: #selector(selectSection(_:)))
      button.identifier = NSUserInterfaceItemIdentifier(section.rawValue)
      button.setAccessibilityIdentifier("settings-section-\(section.rawValue)")
      button.setButtonType(.pushOnPushOff)
      button.bezelStyle = .regularSquare
      button.isBordered = false
      button.alignment = .left
      button.font = .systemFont(ofSize: 13, weight: .medium)
      button.contentTintColor = NoteHushPalette.secondaryText
      button.widthAnchor.constraint(equalTo: sidebar.widthAnchor, constant: -28).isActive = true
      sectionButtons[section] = button
      sidebar.addArrangedSubview(button)
    }
    root.addArrangedSubview(sidebar)
    root.addArrangedSubview(contentHost)
    contentHost.translatesAutoresizingMaskIntoConstraints = false
    contentHost.widthAnchor.constraint(greaterThanOrEqualToConstant: 440).isActive = true
    for page in sectionPages.values {
      page.translatesAutoresizingMaskIntoConstraints = false
      contentHost.addSubview(page)
      NSLayoutConstraint.activate([
        page.leadingAnchor.constraint(equalTo: contentHost.leadingAnchor),
        page.trailingAnchor.constraint(equalTo: contentHost.trailingAnchor),
        page.topAnchor.constraint(equalTo: contentHost.topAnchor),
        page.bottomAnchor.constraint(equalTo: contentHost.bottomAnchor),
      ])
      page.isHidden = true
    }
    window?.contentView = root
    showSection(.editor)
    family.nextKeyView = face
    face.nextKeyView = size
    size.nextKeyView = wrap
    zoom.nextKeyView = wrap
    wrap.nextKeyView = spelling
    spelling.nextKeyView = family
  }

  private func grid(_ rows: [[NSView]]) -> NSGridView {
    let grid = NSGridView(views: rows)
    grid.rowSpacing = 18
    grid.columnSpacing = 20
    grid.column(at: 0).xPlacement = .trailing
    grid.column(at: 1).xPlacement = .leading
    grid.yPlacement = .center
    return grid
  }

  private func settingsPage(title: String, subtitle: String, content: NSView, footer: NSView? = nil)
    -> NSView
  {
    let page = PaletteStackView(fillColor: NoteHushPalette.editor)
    page.orientation = .vertical
    page.alignment = .leading
    page.spacing = 14
    page.edgeInsets = NSEdgeInsets(top: 42, left: 42, bottom: 36, right: 36)
    let heading = NSTextField(labelWithString: title)
    heading.font = .systemFont(ofSize: 24, weight: .semibold)
    heading.textColor = NoteHushPalette.text
    let detail = settingDescription(subtitle)
    detail.font = .systemFont(ofSize: 13)
    page.addArrangedSubview(heading)
    page.addArrangedSubview(detail)
    let spacer = NSView()
    spacer.heightAnchor.constraint(equalToConstant: 20).isActive = true
    page.addArrangedSubview(spacer)
    page.addArrangedSubview(content)
    if let footer {
      let lowerSpacer = NSView()
      lowerSpacer.heightAnchor.constraint(equalToConstant: 12).isActive = true
      page.addArrangedSubview(lowerSpacer)
      page.addArrangedSubview(footer)
    }
    return page
  }

  private func settingLabel(_ text: String) -> NSTextField {
    let label = NSTextField(labelWithString: text)
    label.font = .systemFont(ofSize: 13, weight: .medium)
    label.textColor = NoteHushPalette.text
    return label
  }

  private func settingDescription(_ text: String) -> NSTextField {
    let label = NSTextField(wrappingLabelWithString: text)
    label.font = .systemFont(ofSize: 12)
    label.textColor = NoteHushPalette.secondaryText
    return label
  }

  private func shortcutLabel(_ text: String) -> NSTextField {
    let label = NSTextField(labelWithString: text)
    label.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
    label.textColor = NoteHushPalette.secondaryText
    return label
  }

  @objc private func selectSection(_ sender: NSButton) {
    guard let rawValue = sender.identifier?.rawValue,
      let section = Section(rawValue: rawValue)
    else { return }
    showSection(section)
  }

  private func showSection(_ selected: Section) {
    for (section, page) in sectionPages { page.isHidden = section != selected }
    for (section, button) in sectionButtons {
      button.state = section == selected ? .on : .off
      button.contentTintColor =
        section == selected ? NoteHushPalette.accent : NoteHushPalette.secondaryText
    }
  }
}
