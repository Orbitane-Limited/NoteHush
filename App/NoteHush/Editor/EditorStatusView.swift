import AppKit
import NoteHushCore

@MainActor
final class EditorStatusView: NSStackView {
  private let position = NSTextField(wrappingLabelWithString: "")
  private let counts = NSTextField(wrappingLabelWithString: "")
  private let format = NSTextField(wrappingLabelWithString: "")

  init() {
    super.init(frame: .zero)
    orientation = .vertical
    spacing = 0
    let separator = NSBox()
    separator.boxType = .separator
    addArrangedSubview(separator)
    let row = NSStackView(views: [position, counts, format])
    row.spacing = 16
    row.alignment = .centerY
    row.edgeInsets = NSEdgeInsets(top: 7, left: 18, bottom: 7, right: 18)
    addArrangedSubview(row)
    separator.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
    row.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
    for (label, identifier) in [
      (position, "status-position"), (counts, "status-counts"),
      (format, "status-format"),
    ] {
      label.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
      label.textColor = NoteHushPalette.secondaryText
      label.setAccessibilityIdentifier(identifier)
      label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }
    counts.setContentHuggingPriority(.defaultLow, for: .horizontal)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  override var isOpaque: Bool { true }

  override func draw(_ dirtyRect: NSRect) {
    NoteHushPalette.topBar.setFill()
    dirtyRect.fill()
  }

  func render(_ tab: EditorTab?) {
    guard let tab else {
      position.stringValue = ""
      counts.stringValue = ""
      format.stringValue = ""
      return
    }
    let encoding = tab.file?.encoding.displayName ?? TextFileEncoding.utf8.displayName
    guard let metrics = tab.metrics else {
      position.stringValue = String(localized: "Ln —, Col —")
      counts.stringValue = String(localized: "Updating…")
      format.stringValue = encoding
      format.toolTip = nil
      format.setAccessibilityHelp(nil)
      return
    }
    let range = tab.editor.selectedRange()
    let location = metrics.position(atUTF16Offset: range.location)
    position.stringValue = String(localized: "Ln \(location.line), Col \(location.column)")
    let selected = metrics.selectedCharacterCount(
      in: TextSelection(location: range.location, length: range.length))
    counts.stringValue = String(
      localized: "Characters: \(metrics.characterCount) · Selected: \(selected)")
    let newline: String
    switch metrics.newlineKinds.count {
    case 0: newline = String(localized: "No newlines")
    case 1: newline = metrics.newlineKinds.first?.rawValue ?? ""
    default: newline = String(localized: "Mixed")
    }
    format.stringValue = "\(encoding) · \(newline)"
    let kinds = TextNewline.allCases.filter { metrics.newlineKinds.contains($0) }
      .map(\.rawValue).joined(separator: ", ")
    format.toolTip = kinds.isEmpty ? format.stringValue : "\(encoding) · \(kinds)"
    format.setAccessibilityHelp(format.toolTip)
    position.toolTip = String(
      localized:
        "Line and column at the start of the selection. Columns count characters, not screen width."
    )
    counts.toolTip = String(
      localized:
        "Emoji and combined characters count as one character. Line breaks count as characters; CRLF counts as one."
    )
  }
}
