import AppKit
import NoteHushCore

@MainActor
enum NoteHushPalette {
  private static func color(light: UInt32, dark: UInt32) -> NSColor {
    NSColor(name: nil) { appearance in
      let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
      let value = isDark ? dark : light
      return NSColor(
        calibratedRed: CGFloat((value >> 16) & 0xFF) / 255,
        green: CGFloat((value >> 8) & 0xFF) / 255,
        blue: CGFloat(value & 0xFF) / 255,
        alpha: 1)
    }
  }

  static let canvas = color(light: 0xF9F7F3, dark: 0x171715)
  static let editor = color(light: 0xFCFBF8, dark: 0x191816)
  static let topBar = color(light: 0xF0EEE9, dark: 0x201F1C)
  static let rail = color(light: 0xEFEAE1, dark: 0x211F1B)
  static let selectedTab = color(light: 0xFCFBF8, dark: 0x302D27)
  static let text = color(light: 0x292722, dark: 0xE5E1DA)
  static let secondaryText = color(light: 0x8A857C, dark: 0xA69F92)
  static let accent = color(light: 0xC95D2B, dark: 0xE9824D)
  static let separator = color(light: 0xDDD9D2, dark: 0x35322D)
}

@MainActor
final class PaletteView: NSView {
  private let fillColor: NSColor

  init(fillColor: NSColor) {
    self.fillColor = fillColor
    super.init(frame: .zero)
  }

  override var isOpaque: Bool { true }

  override func draw(_ dirtyRect: NSRect) {
    fillColor.setFill()
    dirtyRect.fill()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }
}

@MainActor
final class PaletteStackView: NSStackView {
  private let fillColor: NSColor

  init(fillColor: NSColor) {
    self.fillColor = fillColor
    super.init(frame: .zero)
  }

  override var isOpaque: Bool { true }

  override func draw(_ dirtyRect: NSRect) {
    fillColor.setFill()
    dirtyRect.fill()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }
}

extension EditorPreferences {
  @MainActor
  func font(zoomed: Bool = true) -> NSFont {
    let value = normalized
    let size = value.fontSize * (zoomed ? Double(value.zoomPercent) / 100 : 1)
    return value.fontName.flatMap { NSFont(name: $0, size: size) }
      ?? .monospacedSystemFont(ofSize: size, weight: .regular)
  }

  @MainActor
  var appKitAppearance: NSAppearance? {
    switch appearance {
    case .system: nil
    case .light: NSAppearance(named: .aqua)
    case .dark: NSAppearance(named: .darkAqua)
    }
  }
}
