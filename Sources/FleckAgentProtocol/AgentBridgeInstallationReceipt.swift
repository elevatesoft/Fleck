#if os(macOS)
  import Foundation

  package struct AgentBridgeInstallationReceipt: Codable, Equatable {
    package static let fileName = "install-receipt.json"

    package let destination: String
    package let sha256: String
    package let installedVersion: String
    package let bundleIdentifier: String
    package let applicationLocation: AgentBridgeApplicationLocation?

    package init(
      destination: String,
      sha256: String,
      installedVersion: String,
      bundleIdentifier: String,
      applicationLocation: AgentBridgeApplicationLocation? = nil
    ) {
      self.destination = destination
      self.sha256 = sha256
      self.installedVersion = installedVersion
      self.bundleIdentifier = bundleIdentifier
      self.applicationLocation = applicationLocation
    }

    package static func installedApplicationURL(
      for executableURL: URL,
      bundleIdentifier: String
    ) -> URL? {
      let executable = executableURL.resolvingSymlinksInPath()
      let receiptURL = executable.deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent(fileName)
      guard
        let data = try? Data(contentsOf: receiptURL),
        let receipt = try? JSONDecoder().decode(Self.self, from: data),
        receipt.bundleIdentifier == bundleIdentifier,
        URL(fileURLWithPath: receipt.destination).resolvingSymlinksInPath().path == executable.path
      else { return nil }
      return receipt.applicationLocation?.resolve(bundleIdentifier: bundleIdentifier)
    }
  }

  package struct AgentBridgeApplicationLocation: Codable, Equatable {
    package let path: String
    package let bookmark: Data?

    package init(applicationURL: URL) {
      let url = applicationURL.resolvingSymlinksInPath()
      path = url.path
      bookmark = try? url.bookmarkData()
    }

    package func resolve(bundleIdentifier: String) -> URL? {
      let fileManager = FileManager.default

      func usableBundle(_ candidate: URL) -> URL? {
        let url = candidate.resolvingSymlinksInPath()
        guard
          url.pathExtension.lowercased() == "app",
          let bundle = Bundle(url: url),
          bundle.bundleIdentifier == bundleIdentifier,
          let executable = bundle.executableURL,
          fileManager.isExecutableFile(atPath: executable.path)
        else { return nil }
        if let trash = try? fileManager.url(
          for: .trashDirectory, in: .userDomainMask, appropriateFor: url, create: false
        ), url.pathComponents.starts(with: trash.resolvingSymlinksInPath().pathComponents) {
          return nil
        }
        return url
      }

      var isStale = false
      if let bookmark,
        let resolved = try? URL(
          resolvingBookmarkData: bookmark,
          options: [.withoutUI, .withoutMounting],
          relativeTo: nil,
          bookmarkDataIsStale: &isStale
        ),
        let usable = usableBundle(resolved)
      {
        return usable
      }
      return usableBundle(URL(fileURLWithPath: path, isDirectory: true))
    }
  }
#endif
