import AppKit
import Darwin
import Foundation

private struct HostError: Error {
  let message: String
  init(_ message: String) { self.message = message }
}
@_silgen_name("sandbox_init")
private func initializeFixtureSandbox(
  _ profile: UnsafePointer<CChar>, _ flags: UInt64,
  _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>
) -> Int32

@_silgen_name("fixture_sandbox_path_check")
private func checkFixtureSandbox(_ pid: pid_t, _ operation: UnsafePointer<CChar>, _ filter: Int32,
                                 _ path: UnsafePointer<CChar>) -> Int32

private func protectNormalAppSupport() throws {
  let env = ProcessInfo.processInfo.environment
  guard let rawHome = getenv("CFFIXED_USER_HOME"), let rawTemp = getenv("TMPDIR"),
    let record = getpwuid(getuid())
  else { throw HostError("isolated Settings fixture lacks the disposable home or OS user identity") }
  let home = URL(fileURLWithPath: String(cString: rawHome), isDirectory: true).resolvingSymlinksInPath()
  let temp = URL(fileURLWithPath: String(cString: rawTemp), isDirectory: true).resolvingSymlinksInPath()
  guard home.path.hasPrefix(temp.path + "/"), home.lastPathComponent.hasPrefix("settings-home-")
  else { throw HostError("isolated Settings host location or capture environment is unsafe") }
  let normal = String(cString: record.pointee.pw_dir)
  guard normal.hasPrefix("/Users/"), !normal.contains("\""), !normal.contains("\\") else {
    throw HostError("normal home path is unsafe for a fixture sandbox")
  }
  let canary = home.appendingPathComponent("sandbox-canary")
  try Data([42]).write(to: canary, options: .withoutOverwriting)
  let profile = """
    (version 1)
    (allow default)
    (deny file-read* file-write*
      (subpath "\(normal)/Library/Application Support")
      (subpath "/System/Volumes/Data\(normal)/Library/Application Support")
      (literal "\(normal)/Library/Preferences/com.harryjin.fleck.plist")
      (literal "/System/Volumes/Data\(normal)/Library/Preferences/com.harryjin.fleck.plist")
      (literal "\(canary.path)"))
    """
  var reason: UnsafeMutablePointer<CChar>?
  guard profile.withCString({ initializeFixtureSandbox($0, 0, &reason) }) == 0 else {
    throw HostError("could not install the normal App Support deny sandbox")
  }
  guard let support = FileManager.default.urls(
    for: .applicationSupportDirectory, in: .userDomainMask
  ).first?.resolvingSymlinksInPath(), support.path == home.appendingPathComponent("Library/Application Support").path else {
    throw HostError("fixture Application Support did not resolve under its disposable home")
  }
  if let reference = env["FLECK_NOTES_GLASS_REFERENCE_DIR"] {
    let canonical = URL(fileURLWithPath: reference, isDirectory: true).resolvingSymlinksInPath()
    guard canonical.path == reference, canonical.path.hasPrefix(temp.deletingLastPathComponent().path + "/") else {
      throw HostError("Notes fixtures escaped the disposable run directory")
    }
  }
  for operation in ["file-read-data", "file-write-data", "file-write-create"] {
    for path in ["\(normal)/Library/Application Support/Fleck",
                 "/System/Volumes/Data\(normal)/Library/Application Support/Fleck"] {
      let result = operation.withCString { op in
        path.withCString { checkFixtureSandbox(getpid(), op, 1, $0) }
      }
      guard result == 1 else {
        throw HostError("kernel sandbox probe failed for \(operation) result=\(result)")
      }
    }
  }
  print("verified kernel read/write/create denial on normal and APFS alias")
  print("fixture-roots: App Support=\(support.path); disposable run=\(temp.deletingLastPathComponent().path)")
  for flags in [O_RDONLY, O_WRONLY] {
    errno = 0
    let fd = Darwin.open(canary.path, flags)
    if fd >= 0 { close(fd) }
    guard fd == -1 && (errno == EPERM || errno == EACCES) else {
      throw HostError("the ownership-safe Settings sandbox canary unexpectedly opened")
    }
  }
  try Data([42]).write(to: home.appendingPathComponent("sandbox-allowed"), options: .withoutOverwriting)
  print("settings-sandbox: normal App Support denied; synthetic read/write canary proved")
}

@main
@MainActor
struct AppUpdateTransportFixture {
  static func main() throws {
    let host = Bundle.main
    guard let info = host.infoDictionary, let identifier = host.bundleIdentifier,
      identifier.hasPrefix("com.example.fleck-surface-fixture."),
      let root = info["FixtureRoot"] as? String,
      root == URL(fileURLWithPath: root).resolvingSymlinksInPath().path,
      URL(fileURLWithPath: root).deletingLastPathComponent().lastPathComponent.hasPrefix("surface-transport."),
      host.bundleURL.path.hasPrefix(root + "/host/"),
      let version = info["FleckVersion"] as? String
    else { throw HostError("not a disposable fixture app") }
    let directory = URL(fileURLWithPath: root, isDirectory: true)
    let log = directory.appendingPathComponent("events.log")
    func record(_ event: String) {
      guard let file = try? FileHandle(forWritingTo: log) else { exit(4) }
      file.seekToEndOfFile()
      file.write(Data((event + "\n").utf8))
      try? file.close()
    }
    if version == "1.0.1" {
      let temp = directory.appendingPathComponent("temp", isDirectory: true)
      let values = try temp.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
      guard values.isDirectory == true, values.isSymbolicLink == false,
        temp.path == temp.resolvingSymlinksInPath().path
      else { throw HostError("the relaunched fixture has no canonical disposable temp directory") }
      let home = temp.appendingPathComponent("settings-home-relaunch-" + UUID().uuidString, isDirectory: true)
      try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false,
        attributes: [.posixPermissions: 0o700])
      guard setenv("CFFIXED_USER_HOME", home.path, 1) == 0,
        setenv("HOME", home.path, 1) == 0, setenv("TMPDIR", temp.path, 1) == 0
      else { throw HostError("could not configure the relaunched fixture's disposable home") }
      try protectNormalAppSupport()
      record("upgraded process kernel guard confirmed")
      let app = NSApplication.shared
      app.setActivationPolicy(.accessory)
      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 240, height: 120),
        styleMask: [.titled], backing: .buffered, defer: false
      )
      window.title = "Synthetic update relaunch"
      window.orderFrontRegardless()
      guard window.isVisible && window.windowNumber > 0 else {
        throw HostError("the upgraded fixture did not open a visible window")
      }
      record("relaunched upgraded synthetic app with a visible window")
      window.orderOut(nil)
      return
    }
    try protectNormalAppSupport()
    record("kernel guard confirmed")
    let feed = URL(string: info["SUFeedURL"] as? String ?? "")
    guard let feed, feed.scheme == "http", feed.host == "127.0.0.1",
      feed.path.hasSuffix("/appcast.xml")
    else { throw HostError("not a loopback appcast") }
    let distribution = AppUpdateDistribution(
      bundleIdentifier: identifier, feedURL: feed,
      releasesURL: feed.deletingLastPathComponent().appendingPathComponent("releases/download/")
    )
    guard let config = AppUpdateConfiguration(infoDictionary: info, distribution: distribution),
      let identity = AppUpdateCurrentIdentity(
        infoDictionary: info, bundleIdentifier: identifier, distribution: distribution
      ),
      let checker = SparkleManualUpdateChecker(configuration: config, currentIdentity: identity, hostBundle: host)
    else { throw HostError("synthetic updater configuration rejected") }
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    Task { @MainActor in
      @MainActor func waitForCommand(_ name: String) async {
        let command = directory.appendingPathComponent(name)
        let deadline = ContinuousClock.now.advanced(by: .seconds(20))
        while !FileManager.default.fileExists(atPath: command.path) {
          guard ContinuousClock.now < deadline else { record("timed out waiting for " + name); exit(5) }
          try? await Task.sleep(for: .milliseconds(100))
        }
      }
      record("idle")
      await waitForCommand("check")
      checker.startManualCheck(onEvent: { event in
        switch event {
        case .available(let offer, let decide):
          record("offered \(offer.productVersion) summary=\(offer.notes?.title ?? "missing")")
          Task { @MainActor in
            await waitForCommand("decide")
            decide(FileManager.default.fileExists(atPath: directory.appendingPathComponent("accept").path))
          }
        case .downloading:
          record("downloading")
        case .verifying:
          record("verifying")
        case .ready(let relaunch):
          record("ready")
          Task { @MainActor in
            await waitForCommand("relaunch")
            relaunch()
          }
        case .installing:
          record("installing")
        }
      }) { result in
        record("result \(result)")
        app.terminate(nil)
      }
    }
    app.run()
  }
}
