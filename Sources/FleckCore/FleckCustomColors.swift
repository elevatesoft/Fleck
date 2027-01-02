package struct FleckCustomColors: Codable, Equatable, Sendable {
  private var light: [String: String] = [:]
  private var dark: [String: String] = [:]
  package private(set) var recents: [String] = []

  package init() {}

  package func values(in appearance: FleckThemeAppearance) -> [String: String] {
    appearance == .dark ? dark : light
  }

  package mutating func set(_ value: String?, for role: FleckThemeColor, in appearance: FleckThemeAppearance) {
    let hex = value.flatMap(Self.normalizedHex)
    guard value == nil || hex != nil else { return }
    if appearance == .dark {
      dark[role.rawValue] = hex
    } else {
      light[role.rawValue] = hex
    }
    if let hex, recents.first != hex {
      recents.removeAll { $0 == hex }
      recents.insert(hex, at: 0)
      if recents.count > 5 { recents.removeLast(recents.count - 5) }
    }
  }

  package static func normalizedHex(_ value: String) -> String? {
    let bytes = value.utf8
    guard bytes.count == 7, bytes.first == 35,
      bytes.dropFirst().allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) })
    else { return nil }
    return value.uppercased()
  }
}
