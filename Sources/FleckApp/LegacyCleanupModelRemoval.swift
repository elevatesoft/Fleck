#if os(macOS) && CLEAN_DICTATION_ENHANCED_CANDIDATE
import Foundation

enum LegacyCleanupModelRemoval {
  static let modelDirectoryName = "gemma-3-1b-it-qat-4bit"
  static let revision = "15fed4eafb456c6fcb2a1165f19ac609670ed14b"
  static let weightsByteCount: Int64 = 732_577_304

  @discardableResult
  static func removeInstalledCopy(
    in admittedBaseRoot: URL,
    fileManager: FileManager = .default
  ) -> Bool {
    guard let identities = try? fileManager.contentsOfDirectory(
      at: admittedBaseRoot,
      includingPropertiesForKeys: nil,
      options: [.skipsHiddenFiles]
    ) else { return false }

    var removed = false
    for identityRoot in identities where isRealDirectory(identityRoot, fileManager) {
      let installedRoot = identityRoot.appendingPathComponent("installed", isDirectory: true)
      let revisionRoot = installedRoot.appendingPathComponent(revision, isDirectory: true)
      let modelRoot = revisionRoot.appendingPathComponent(modelDirectoryName, isDirectory: true)
      guard isRealDirectory(installedRoot, fileManager),
            isRealDirectory(revisionRoot, fileManager),
            isRealDirectory(modelRoot, fileManager),
            hasLegacyWeights(modelRoot, fileManager),
            (try? fileManager.contentsOfDirectory(atPath: installedRoot.path)) == [revision]
      else { continue }
      if (try? fileManager.removeItem(at: identityRoot)) != nil {
        removed = true
      }
    }
    return removed
  }

  private static func hasLegacyWeights(_ modelRoot: URL, _ fileManager: FileManager) -> Bool {
    let weights = modelRoot.appendingPathComponent("model.safetensors", isDirectory: false)
    var info = stat()
    return lstat(weights.path, &info) == 0
      && (info.st_mode & S_IFMT) == S_IFREG
      && Int64(info.st_size) == weightsByteCount
  }

  private static func isRealDirectory(_ url: URL, _ fileManager: FileManager) -> Bool {
    var info = stat()
    return lstat(url.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
  }
}
#endif
