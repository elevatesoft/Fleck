#if os(macOS)
  import FleckAgentProtocol
  import Foundation
  import Testing

  @testable import FleckAgentBridge

  @Suite struct AgentApplicationLaunchTests {
    @Test func installedCopyWinsOverTheRegisteredCopy() throws {
      let fixture = try Fixture()
      defer { fixture.remove() }
      let otherCopy = try fixture.makeApp(named: "Other Fleck")

      let target = try AgentIPCClient.launchApplicationURL(
        isRunning: false,
        installedApplicationURL: fixture.installedApplicationURL(),
        registeredApplicationURL: otherCopy
      )
      #expect(target?.path == fixture.application.path)
    }

    @Test func followsMovedAndRenamedCopy() throws {
      let fixture = try Fixture()
      defer { fixture.remove() }
      let newDirectory = fixture.directory.appendingPathComponent("Moved", isDirectory: true)
      try FileManager.default.createDirectory(at: newDirectory, withIntermediateDirectories: false)
      let moved = newDirectory.appendingPathComponent("Renamed.app", isDirectory: true)
      try FileManager.default.moveItem(at: fixture.application, to: moved)

      #expect(fixture.installedApplicationURL()?.path == moved.path)
    }

    @Test func acceptsAnInPlaceReplacement() throws {
      let fixture = try Fixture()
      defer { fixture.remove() }
      let update = try fixture.makeApp(named: "Update")
      try FileManager.default.removeItem(at: fixture.application)
      try FileManager.default.moveItem(at: update, to: fixture.application)

      #expect(fixture.installedApplicationURL()?.path == fixture.application.path)
    }

    @Test func usesTheStoredPathWhenBookmarkCreationFailed() throws {
      let fixture = try Fixture()
      defer { fixture.remove() }
      let replacement = fixture.directory.appendingPathComponent("Replacement.app", isDirectory: true)
      let location = AgentBridgeApplicationLocation(applicationURL: replacement)
      #expect(location.bookmark == nil)
      try FileManager.default.moveItem(at: fixture.application, to: replacement)

      #expect(location.resolve(bundleIdentifier: Fixture.bundleIdentifier)?.path == replacement.path)
    }

    @Test func fallsBackWhenTheInstalledCopyWasDeleted() throws {
      let fixture = try Fixture()
      defer { fixture.remove() }
      let otherCopy = try fixture.makeApp(named: "Other Fleck")
      try FileManager.default.removeItem(at: fixture.application)

      let target = try AgentIPCClient.launchApplicationURL(
        isRunning: false,
        installedApplicationURL: fixture.installedApplicationURL(),
        registeredApplicationURL: otherCopy
      )
      #expect(target?.path == otherCopy.path)
    }

    @Test func rejectsAReplacementWithADifferentBundleID() throws {
      let fixture = try Fixture()
      defer { fixture.remove() }
      try FileManager.default.removeItem(at: fixture.application)
      _ = try fixture.makeApp(named: "Installed", bundleIdentifier: "test.fleck.unrelated")

      #expect(fixture.installedApplicationURL() == nil)
    }

    @Test func skipsAllLaunchLookupsIfAlreadyRunning() throws {
      func unexpectedLookup() -> URL? {
        Issue.record("A running app should not need a launch target")
        return nil
      }

      let target = try AgentIPCClient.launchApplicationURL(
        isRunning: true,
        installedApplicationURL: unexpectedLookup(),
        registeredApplicationURL: unexpectedLookup()
      )
      #expect(target == nil)
    }

    @Test func legacyReceiptHasNoPreferredTarget() throws {
      let fixture = try Fixture()
      defer { fixture.remove() }
      let receipt = AgentBridgeInstallationReceipt(
        destination: fixture.helper.path,
        sha256: "fixture",
        installedVersion: "2.0.0",
        bundleIdentifier: Fixture.bundleIdentifier
      )
      try JSONEncoder().encode(receipt).write(to: fixture.receipt)

      #expect(fixture.installedApplicationURL() == nil)
    }

    private struct Fixture {
      static let bundleIdentifier = "test.fleck.helper-launch.\(UUID().uuidString)"

      let directory: URL
      let helper: URL
      let application: URL

      var receipt: URL {
        directory.appendingPathComponent(AgentBridgeInstallationReceipt.fileName)
      }

      init() throws {
        directory = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
          .appendingPathComponent(UUID().uuidString, isDirectory: true)
        helper = directory.appendingPathComponent("bin/fleck")
        application = directory.appendingPathComponent("Installed.app", isDirectory: true)
        do {
          try FileManager.default.createDirectory(
            at: helper.deletingLastPathComponent(), withIntermediateDirectories: true
          )
          try Data().write(to: helper)
          _ = try makeApp(named: "Installed")
          let location = AgentBridgeApplicationLocation(applicationURL: application)
          try #require(location.bookmark != nil)
          try JSONEncoder().encode(
            AgentBridgeInstallationReceipt(
              destination: helper.path,
              sha256: "fixture",
              installedVersion: "2.0.1",
              bundleIdentifier: Self.bundleIdentifier,
              applicationLocation: location
            )
          ).write(to: receipt)
        } catch {
          remove()
          throw error
        }
      }

      func makeApp(
        named name: String,
        bundleIdentifier: String = Fixture.bundleIdentifier
      ) throws -> URL {
        let url = directory.appendingPathComponent("\(name).app", isDirectory: true)
        let contents = url.appendingPathComponent("Contents", isDirectory: true)
        let executable = contents.appendingPathComponent("MacOS/Fixture")
        try FileManager.default.createDirectory(
          at: executable.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try Data().write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let info = [
          "CFBundleIdentifier": bundleIdentifier,
          "CFBundleExecutable": "Fixture",
          "CFBundlePackageType": "APPL",
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
          .write(to: contents.appendingPathComponent("Info.plist"))
        return url
      }

      func installedApplicationURL() -> URL? {
        AgentBridgeInstallationReceipt.installedApplicationURL(
          for: helper, bundleIdentifier: Self.bundleIdentifier
        )
      }

      func remove() {
        try? FileManager.default.removeItem(at: directory)
      }
    }
  }
#endif
