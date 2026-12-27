import Foundation
import Testing

@testable import FleckApp

private var repositoryRoot: URL {
  URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
}

private var changelogResourceURL: URL {
  repositoryRoot
    .appendingPathComponent("Sources/FleckApp/Resources/FleckChangelog.json")
}

private func fixtureData(
  version: String = "1.2.3",
  prerelease: Bool = false,
  text: String = "Body"
) throws -> Data {
  let payload: [String: Any] = [
    "schemaVersion": 1,
    "releases": [
      [
        "version": version,
        "date": "2026-12-04",
        "title": "Fixture release",
        "intro": "Fixture intro",
        "sections": [
          ["heading": "Added", "items": [["type": "text", "lead": "Lead.", "text": text]]]
        ],
        "technicalDetails": ["Fixture detail"],
        "compareURL": "https://github.com/elevatesoft/Fleck/compare/v1.2.2...v1.2.3",
        "isPrerelease": prerelease,
      ]
    ],
  ]
  return try JSONSerialization.data(withJSONObject: payload)
}

@Test func committedChangelogMatchesItsSourcesAndMedia() throws {
  let process = Process()
  process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
  process.arguments = [
    "python3",
    repositoryRoot.appendingPathComponent("Scripts/generate-changelog-resource.py").path,
    "--check",
  ]
  let errors = Pipe()
  process.standardError = errors
  process.standardOutput = Pipe()
  try process.run()
  let errorData = errors.fileHandleForReading.readDataToEndOfFile()
  process.waitUntilExit()
  let message = String(decoding: errorData, as: UTF8.self)
  #expect(process.terminationStatus == 0, "\(message)")
  #expect(message.isEmpty)
}

@Test func changelogMediaBudgetIsEnforced() throws {
  let process = Process()
  process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
  process.arguments = [
    "python3",
    repositoryRoot.appendingPathComponent("Scripts/generate-changelog-resource.py").path,
    "--check",
    "--budget-bytes",
    "1",
  ]
  let errors = Pipe()
  process.standardError = errors
  process.standardOutput = Pipe()
  try process.run()
  let errorData = errors.fileHandleForReading.readDataToEndOfFile()
  process.waitUntilExit()
  #expect(process.terminationStatus != 0)
  #expect(String(decoding: errorData, as: UTF8.self).contains("over the 1-byte budget"))
}

@Test func bundledChangelogDecodesRealReleaseNotes() throws {
  let catalog = try #require(FleckChangelog.load(contentsOf: changelogResourceURL))
  let stableVersions = catalog.stableReleases.map(\.version)
  #expect(stableVersions.suffix(5) == ["1.15.0", "1.13.3", "1.13.2", "1.13.1", "1.13.0"])
  #expect(Set(stableVersions).count == stableVersions.count)
  #expect(stableVersions == stableVersions.sorted { $0.compare($1, options: .numeric) == .orderedDescending })
  #expect(catalog.previewReleases.contains { $0.version == "1.1.2-beta.2" })

  let release = try #require(catalog.release(version: "1.13.1"))
  #expect(release.title == "Custom Notes backgrounds and better image paste")
  #expect(release.sections.map(\.heading) == ["Added", "Fixed"])
  #expect(!release.technicalDetails.isEmpty)
  #expect(release.compareURLValue?.absoluteString ==
    "https://github.com/elevatesoft/Fleck/compare/v1.13.0...v1.13.1")
  #expect(release.fullNotesURL?.absoluteString ==
    "https://github.com/elevatesoft/Fleck/releases/tag/v1.13.1")

  let preview = try #require(catalog.release(version: "1.8.0-beta.1"))
  #expect(preview.isPrerelease)
  #expect(preview.fullNotesURL == nil)
  #expect(preview.sections.contains { $0.heading == "Images" })
}

@Test func changelogParsesReleaseImagesInPlace() throws {
  let catalog = try #require(FleckChangelog.load(contentsOf: changelogResourceURL))

  let current = try #require(catalog.release(version: "1.13.2"))
  let leading = try #require(current.sections.first)
  #expect(leading.heading.isEmpty)
  let artwork = try #require(leading.items.first)
  #expect(artwork.type == .image)
  #expect(artwork.alt == "Fleck Notes with a developer’s release checklist and a custom background")
  #expect(artwork.width == 1400 && artwork.height == 1050)
  #expect(artwork.sha256?.count == 64)

  let fixed = try #require(current.sections.first { $0.heading == "Fixed" })
  let earthrise = try #require(fixed.items.last)
  #expect(earthrise.type == .image)
  #expect(earthrise.credit?.contains("Earthrise image:") == true)
  #expect(earthrise.credit?.contains("commons.wikimedia.org") == true)

  let gallery = try #require(catalog.release(version: "1.13.0")?.sections.last)
  #expect(gallery.heading == "Fleck in pictures")
  #expect(gallery.items.count == 4)
  #expect(gallery.items.allSatisfy { $0.type == .image })
}

@Test func changelogCreditLinksAllowWikimediaOnlyForCredits() throws {
  let credit = FleckChangelogMarkdown.attributedCredit(
    "Earthrise image: [NASA / Bill Anders, Apollo 8, 1968](https://commons.wikimedia.org/wiki/File:NASA-Apollo8-Dec24-Earthrise.jpg)."
  )
  #expect(credit.runs.compactMap { $0.link }.contains {
    $0.host == "commons.wikimedia.org"
  })
  let body = FleckChangelogMarkdown.attributed(
    "[NASA](https://commons.wikimedia.org/wiki/File:NASA-Apollo8-Dec24-Earthrise.jpg)"
  )
  #expect(body.runs.compactMap { $0.link }.isEmpty)
}

@Test func changelogSelectsTheInstalledVersionWhenPresent() throws {
  let catalog = try #require(FleckChangelog.load(contentsOf: changelogResourceURL))
  let newest = try #require(catalog.stableReleases.first)
  #expect(catalog.initialRelease(installedVersion: "1.13.1")?.version == "1.13.1")
  #expect(catalog.initialRelease(installedVersion: "1.1.2-beta.2")?.version == "1.1.2-beta.2")
  #expect(catalog.initialRelease(installedVersion: "9.9.9") == newest)
  #expect(catalog.initialRelease(installedVersion: nil) == newest)
}

@Test func changelogRejectsInvalidPayloads() throws {
  #expect(FleckChangelog.decode(try fixtureData()) != nil)
  #expect(FleckChangelog.decode(try fixtureData(text: "line\u{7}")) == nil)
  #expect(FleckChangelog.decode(try fixtureData(version: "1.2.3-beta.1")) == nil)
  #expect(FleckChangelog.decode(Data(repeating: 0x20, count: FleckChangelog.maximumBytes + 1)) == nil)
}

@Test func changelogMarkdownOnlyKeepsGitHubHTTPSLinks() throws {
  let attributed = FleckChangelogMarkdown.attributed(
    "See [notes](http://example.com) and [diff](https://github.com/elevatesoft/Fleck/pull/1)."
  )
  let links = attributed.runs.compactMap { $0.link }
  #expect(links.count == 1)
  #expect(links.first?.host == "github.com")
  #expect(FleckChangelogLinks.isAllowed(URL(string: "https://github.com/elevatesoft")!))
  #expect(!FleckChangelogLinks.isAllowed(URL(string: "http://github.com/elevatesoft")!))
  #expect(!FleckChangelogLinks.isAllowed(URL(string: "https://example.com")!))
  #expect(String(FleckChangelogMarkdown.attributed("<uuid>").characters) == "<uuid>")
}

@Test func changelogFormatsDatesAndCompareLabels() throws {
  #expect(FleckChangelogDate.long("2026-12-04") == "December 4, 2026")
  #expect(FleckChangelogDate.short("2026-12-04") == "Dec 4, 2026")
  #expect(FleckChangelogDate.short("2026-11-27") == "Nov 27, 2026")
  #expect(FleckChangelogDate.long("2026-02-30") == nil)
  #expect(FleckChangelogDate.metaLine(version: "1.13.1", date: "2026-12-04")
    == "Fleck 1.13.1 · December 4, 2026")
  let url = try #require(
    URL(string: "https://github.com/elevatesoft/Fleck/compare/v1.13.0...v1.13.1")
  )
  #expect(FleckChangelogDate.compareLabel(for: url) == "Compare 1.13.0…1.13.1 on GitHub")
}

@Test func changelogReleaseProvidesAnAccessibilityLabel() throws {
  let catalog = try #require(FleckChangelog.load(contentsOf: changelogResourceURL))
  let release = try #require(catalog.release(version: "1.13.1"))
  #expect(release.accessibilityLabel == "Fleck 1.13.1, December 4, 2026")
  #expect(release.metaLine == "Fleck 1.13.1 · December 4, 2026")
  #expect(release.railVersionLabel == "1.13.1")
  let preview = try #require(catalog.release(version: "1.9.34-beta.1"))
  #expect(preview.railVersionLabel == "1.9.34 beta")
  #expect(preview.accessibilityLabel == "Fleck 1.9.34-beta.1, November 27, 2026")
}

@Test func bundledCatalogMatchesAFreshLoadOfTheBundledResource() {
  #expect(FleckChangelog.bundled == FleckChangelog.load())
  #expect(FleckChangelog.load(contentsOf: changelogResourceURL) != nil)
}
