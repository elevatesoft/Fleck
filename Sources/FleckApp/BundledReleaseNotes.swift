import Foundation

struct BundledReleaseNotes: Codable, Equatable, Sendable {
  let version: String
  let title: String
  let bullets: [String]

  init?(version: String, title: String, bullets: [String]) {
    guard let versionNumber = AppUpdateSemanticVersion(version), !versionNumber.isPrerelease,
      Self.isPlainText(title, maximum: 120),
      (1...3).contains(bullets.count),
      bullets.allSatisfy({ Self.isPlainText($0, maximum: 240) })
    else { return nil }
    self.version = version
    self.title = title
    self.bullets = bullets
  }

  static func installed(version: String, bundle: Bundle = .main) -> Self? {
    guard let url = bundle.url(forResource: "FleckWhatsNew", withExtension: "json"),
      let data = try? Data(contentsOf: url), data.count <= 4096
    else { return nil }
    return decode(data, version: version)
  }

  static func decode(_ data: Data, version: String) -> Self? {
    guard data.count <= 4096, let decoded = try? JSONDecoder().decode(Self.self, from: data),
      decoded.version == version
    else { return nil }
    return Self(version: version, title: decoded.title, bullets: decoded.bullets)
  }

  static func fullNotesURL(for version: String) -> URL? {
    guard let number = AppUpdateSemanticVersion(version), !number.isPrerelease else { return nil }
    return URL(string: "https://github.com/elevatesoft/Fleck/releases/tag/v\(version)")
  }

  private static func isPlainText(_ value: String, maximum: Int) -> Bool {
    !value.isEmpty && value.count <= maximum
      && value == value.trimmingCharacters(in: .whitespacesAndNewlines)
      && value.rangeOfCharacter(from: .controlCharacters) == nil
      && value.rangeOfCharacter(from: CharacterSet(charactersIn: "<>[]`")) == nil
  }
}

struct InstalledReleaseNotesHistory {
  static let key = "FleckLastObservedStableRelease"
  let defaults: UserDefaults

  func isPending(version: String, hasSummary: @autoclosure () -> Bool) -> Bool {
    guard let current = AppUpdateSemanticVersion(version), !current.isPrerelease else { return false }
    guard let previousVersion = defaults.string(forKey: Self.key),
      let previous = AppUpdateSemanticVersion(previousVersion)
    else {
      defaults.set(version, forKey: Self.key)
      return false
    }
    guard previous < current else { return false }
    if !hasSummary() {
      defaults.set(version, forKey: Self.key)
      return false
    }
    return true
  }

  func markShown(_ version: String) {
    defaults.set(version, forKey: Self.key)
  }
}
