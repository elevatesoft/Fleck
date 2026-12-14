import AppKit
import Foundation

struct FleckChangelog: Codable, Equatable, Sendable {
  static let supportedSchemaVersion = 1
  static let maximumBytes = 1_048_576
  static let maximumReleases = 400

  let schemaVersion: Int
  let releases: [FleckChangelogRelease]

  var stableReleases: [FleckChangelogRelease] { releases.filter { !$0.isPrerelease } }
  var previewReleases: [FleckChangelogRelease] { releases.filter(\.isPrerelease) }

  func release(version: String) -> FleckChangelogRelease? {
    releases.first { $0.version == version }
  }

  func initialRelease(installedVersion: String?) -> FleckChangelogRelease? {
    if let installedVersion, let installed = release(version: installedVersion) {
      return installed
    }
    return stableReleases.first ?? releases.first
  }

  static let bundled: FleckChangelog? = load()

  static func load(bundle: Bundle = .main) -> FleckChangelog? {
    guard let url = bundle.url(forResource: "FleckChangelog", withExtension: "json") else {
      return nil
    }
    return load(contentsOf: url)
  }

  static func load(contentsOf url: URL) -> FleckChangelog? {
    guard let data = try? Data(contentsOf: url) else { return nil }
    return decode(data)
  }

  static func decode(_ data: Data) -> FleckChangelog? {
    guard data.count <= maximumBytes,
      let decoded = try? JSONDecoder().decode(Self.self, from: data),
      decoded.schemaVersion == supportedSchemaVersion,
      (1...maximumReleases).contains(decoded.releases.count),
      Set(decoded.releases.map(\.version)).count == decoded.releases.count,
      decoded.releases.allSatisfy(\.isValid),
      decoded.releasesAreOrderedNewestFirst
    else { return nil }
    return decoded
  }

  private var releasesAreOrderedNewestFirst: Bool {
    zip(releases, releases.dropFirst()).allSatisfy { newer, older in
      guard let newerVersion = AppUpdateSemanticVersion(newer.version),
        let olderVersion = AppUpdateSemanticVersion(older.version)
      else { return false }
      return newerVersion > olderVersion
    }
  }
}

struct FleckChangelogRelease: Codable, Equatable, Sendable, Identifiable {
  let version: String
  let date: String
  let title: String
  let intro: String
  let sections: [FleckChangelogSection]
  let technicalDetails: [String]
  let compareURL: String?
  let isPrerelease: Bool

  var id: String { version }

  var compareURLValue: URL? {
    guard let compareURL, let url = URL(string: compareURL),
      FleckChangelogLinks.isAllowed(url),
      url.path.hasPrefix("/elevatesoft/Fleck/compare/")
    else { return nil }
    return url
  }

  var fullNotesURL: URL? { BundledReleaseNotes.fullNotesURL(for: version) }

  var metaLine: String { FleckChangelogDate.metaLine(version: version, date: date) }

  var railVersionLabel: String {
    guard isPrerelease else { return version }
    let core = version.split(separator: "-", maxSplits: 1).first.map(String.init) ?? version
    return "\(core) beta"
  }

  var accessibilityLabel: String {
    var parts = ["Fleck \(version)"]
    if let date = FleckChangelogDate.long(date) { parts.append(date) }
    return parts.joined(separator: ", ")
  }

  var isValid: Bool {
    guard AppUpdateSemanticVersion(version) != nil,
      isPrerelease == version.contains("-"),
      Self.isText(title, maximum: 160, allowsEmpty: true),
      Self.isText(intro, maximum: 2_000, allowsEmpty: true, allowsNewlines: true),
      date.isEmpty || FleckChangelogDate.long(date) != nil,
      (1...12).contains(sections.count),
      sections.allSatisfy(\.isValid),
      technicalDetails.count <= 40,
      technicalDetails.allSatisfy({ Self.isText($0, maximum: 1_000) })
    else { return false }
    guard let compareURL else { return true }
    return compareURLValue != nil && compareURL == compareURLValue?.absoluteString
  }

  static func isText(
    _ value: String,
    maximum: Int,
    allowsEmpty: Bool = false,
    allowsNewlines: Bool = false
  ) -> Bool {
    guard value == value.trimmingCharacters(in: .whitespacesAndNewlines),
      value.count <= maximum,
      allowsEmpty || !value.isEmpty
    else { return false }
    return !value.unicodeScalars.contains { scalar in
      guard CharacterSet.controlCharacters.contains(scalar) else { return false }
      return !(allowsNewlines && scalar == "\n")
    }
  }
}

struct FleckChangelogSection: Codable, Equatable, Sendable {
  let heading: String
  let items: [FleckChangelogItem]

  var isValid: Bool {
    let headingIsValid = heading.isEmpty
      ? items.allSatisfy { $0.type == .image }
      : FleckChangelogRelease.isText(heading, maximum: 80)
    return headingIsValid && (1...40).contains(items.count) && items.allSatisfy(\.isValid)
  }
}

struct FleckChangelogItem: Codable, Equatable, Sendable {
  enum Kind: String, Codable, Sendable {
    case text
    case image
  }

  let type: Kind
  let lead: String?
  let text: String?
  let file: String?
  let alt: String?
  let width: Int?
  let height: Int?
  let sha256: String?
  let credit: String?

  var leadText: String { lead ?? "" }
  var bodyText: String { text ?? "" }

  var aspectRatio: CGFloat? {
    guard let width, let height, width > 0, height > 0 else { return nil }
    return CGFloat(width) / CGFloat(height)
  }

  var isValid: Bool {
    switch type {
    case .text:
      guard let lead, let text,
        FleckChangelogRelease.isText(lead, maximum: 160, allowsEmpty: true),
        FleckChangelogRelease.isText(text, maximum: 2_000)
      else { return false }
      return file == nil && alt == nil && width == nil && height == nil && sha256 == nil
        && credit == nil
    case .image:
      guard lead == nil, text == nil,
        let file, Self.isMediaFileName(file),
        let alt, FleckChangelogRelease.isText(alt, maximum: 300),
        let width, (1...20_000).contains(width),
        let height, (1...20_000).contains(height),
        let sha256, sha256.count == 64, sha256.allSatisfy(\.isHexDigit)
      else { return false }
      guard let credit else { return true }
      return FleckChangelogRelease.isText(credit, maximum: 400)
    }
  }

  static func isMediaFileName(_ value: String) -> Bool {
    value.hasSuffix(".jpg") && !value.contains("/") && !value.contains("\\")
      && value.allSatisfy { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_" }
  }
}

enum FleckChangelogLinks {
  static func isAllowed(_ url: URL) -> Bool {
    url.scheme?.lowercased() == "https" && url.host?.lowercased() == "github.com"
  }

  static func isAllowedCredit(_ url: URL) -> Bool {
    guard url.scheme?.lowercased() == "https" else { return false }
    switch url.host?.lowercased() {
    case "github.com", "commons.wikimedia.org", "www.commons.wikimedia.org":
      return true
    default:
      return false
    }
  }

  @MainActor
  static func open(_ url: URL) -> Bool {
    guard isAllowed(url) || isAllowedCredit(url) else { return false }
    return NSWorkspace.shared.open(url)
  }
}

enum FleckChangelogMarkdown {
  static func attributed(_ text: String) -> AttributedString {
    attributed(text, allowed: FleckChangelogLinks.isAllowed)
  }

  static func attributedCredit(_ text: String) -> AttributedString {
    attributed(text, allowed: FleckChangelogLinks.isAllowedCredit)
  }

  static func emphasized(_ text: String) -> AttributedString {
    var value = AttributedString(text)
    value.inlinePresentationIntent = .stronglyEmphasized
    return value
  }

  static func removingDisallowedLinks(from value: AttributedString) -> AttributedString {
    removingDisallowedLinks(from: value, allowed: FleckChangelogLinks.isAllowed)
  }

  private static func attributed(
    _ text: String, allowed: (URL) -> Bool
  ) -> AttributedString {
    let escaped = text
      .replacingOccurrences(of: "<", with: "\\<")
      .replacingOccurrences(of: ">", with: "\\>")
    guard let parsed = try? AttributedString(
      markdown: escaped,
      options: AttributedString.MarkdownParsingOptions(
        interpretedSyntax: .inlineOnlyPreservingWhitespace
      )
    ) else { return AttributedString(text) }
    return removingDisallowedLinks(from: parsed, allowed: allowed)
  }

  private static func removingDisallowedLinks(
    from value: AttributedString, allowed: (URL) -> Bool
  ) -> AttributedString {
    var result = value
    let links = result.runs.compactMap { run in run.link.map { (run.range, $0) } }
    for (range, url) in links where !allowed(url) {
      result[range].link = nil
    }
    return result
  }
}

enum FleckChangelogDate {
  static func date(_ iso: String) -> Date? {
    let parts = iso.split(separator: "-", omittingEmptySubsequences: false)
    guard parts.count == 3,
      let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2])
    else { return nil }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    let components = DateComponents(year: year, month: month, day: day)
    guard let date = calendar.date(from: components),
      calendar.component(.year, from: date) == year,
      calendar.component(.month, from: date) == month,
      calendar.component(.day, from: date) == day
    else { return nil }
    return date
  }

  static func long(_ iso: String) -> String? {
    guard let date = date(iso) else { return nil }
    var style = Date.FormatStyle.dateTime.month(.wide).day().year()
    style.locale = Locale(identifier: "en_US")
    style.timeZone = .gmt
    return date.formatted(style)
  }

  static func short(_ iso: String) -> String? {
    guard let date = date(iso) else { return nil }
    var style = Date.FormatStyle.dateTime.month(.abbreviated).day().year()
    style.locale = Locale(identifier: "en_US")
    style.timeZone = .gmt
    return date.formatted(style)
  }

  static func metaLine(version: String, date: String) -> String {
    guard let longDate = long(date) else { return "Fleck \(version)" }
    return "Fleck \(version) · \(longDate)"
  }

  static func compareLabel(for url: URL) -> String {
    let components = url.pathComponents.filter { $0 != "/" }
    guard components.count >= 3,
      components[components.count - 2] == "compare"
    else { return "Compare on GitHub" }
    let versions = components[components.count - 1].split(separator: "...")
    guard versions.count == 2 else { return "Compare on GitHub" }
    let from = versions[0].drop(while: { $0 == "v" })
    let to = versions[1].drop(while: { $0 == "v" })
    guard !from.isEmpty, !to.isEmpty else { return "Compare on GitHub" }
    return "Compare \(from)…\(to) on GitHub"
  }
}
