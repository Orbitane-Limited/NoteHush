import Foundation

/// Presentation only. No document text, file paths or system-wide defaults.
public struct EditorPreferences: Codable, Equatable, Sendable {
  public enum Appearance: String, Codable, CaseIterable, Sendable {
    case system, light, dark
  }

  public enum TabLayout: String, Codable, CaseIterable, Sendable {
    case horizontal, vertical
  }

  /// PostScript name preserves the chosen face; nil follows the system monospace font.
  public var fontName: String?
  public var fontSize: Double = 14
  public var zoomPercent: Int = 100
  public var appearance: Appearance = .system
  public var wordWrap: Bool = true
  public var checksSpelling: Bool = false
  public var tabLayout: TabLayout = .horizontal

  public static let zoomSteps = [50, 75, 90, 100, 110, 125, 150, 175, 200, 250, 300]

  public init() {}

  private enum CodingKeys: String, CodingKey {
    case fontName, fontSize, zoomPercent, appearance, wordWrap, checksSpelling, tabLayout
  }

  public init(from decoder: Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    fontName = try values.decodeIfPresent(String.self, forKey: .fontName)
    fontSize = try values.decode(Double.self, forKey: .fontSize)
    zoomPercent = try values.decode(Int.self, forKey: .zoomPercent)
    appearance = try values.decode(Appearance.self, forKey: .appearance)
    wordWrap = try values.decode(Bool.self, forKey: .wordWrap)
    checksSpelling = try values.decode(Bool.self, forKey: .checksSpelling)
    tabLayout =
      values.contains(.tabLayout)
      ? try values.decode(TabLayout.self, forKey: .tabLayout)
      : .horizontal
  }

  public var normalized: Self {
    var result = self
    if let fontName, fontName.isEmpty || fontName.utf8.count > 256 { result.fontName = nil }
    result.fontSize = fontSize.isFinite ? min(72, max(8, fontSize)) : 14
    result.zoomPercent = min(300, max(50, zoomPercent))
    return result
  }

  public func zoomed(increasing: Bool) -> Self {
    var result = normalized
    result.zoomPercent =
      increasing
      ? Self.zoomSteps.first(where: { $0 > result.zoomPercent }) ?? 300
      : Self.zoomSteps.last(where: { $0 < result.zoomPercent }) ?? 50
    return result
  }
}
