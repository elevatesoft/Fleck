#if os(macOS) && CLEAN_DICTATION_ENHANCED_CANDIDATE
import CryptoKit
import Foundation

struct ParakeetSpecializationKey: Codable, Equatable, Sendable {
  let modelPath: String
  let modelFingerprint: String
  let osBuild: String
  let computeUnits: String
}

struct ParakeetSpecializationRecord: Codable, Equatable, Sendable {
  let key: ParakeetSpecializationKey
  let loadMilliseconds: Int
  let recordedAt: Date
}

@MainActor
final class ParakeetSpecializationLedger {
  static let computeUnits = "cpuAndNeuralEngine"

  private let fileURL: URL
  private let fileManager: FileManager
  private let osBuild: @Sendable () -> String
  private let clock: @Sendable () -> Date

  init(
    applicationSupportURL: URL,
    fileManager: FileManager = .default,
    osBuild: @escaping @Sendable () -> String = {
      ProcessInfo.processInfo.operatingSystemVersionString
    },
    clock: @escaping @Sendable () -> Date = { Date() }
  ) {
    fileURL = applicationSupportURL
      .appendingPathComponent("DictationRuntime", isDirectory: true)
      .appendingPathComponent("parakeet-specialization.json", isDirectory: false)
    self.fileManager = fileManager
    self.osBuild = osBuild
    self.clock = clock
  }

  func key(for repositoryURL: URL) -> ParakeetSpecializationKey? {
    let root = repositoryURL.standardizedFileURL.resolvingSymlinksInPath()
    guard
      let enumerator = fileManager.enumerator(
        at: root,
        includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
        options: [.skipsHiddenFiles]
      )
    else { return nil }
    var entries: [String] = []
    let rootPath = root.path
    for case let url as URL in enumerator {
      guard
        let values = try? url.resourceValues(
          forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        ),
        values.isRegularFile == true
      else { continue }
      let path = url.standardizedFileURL.resolvingSymlinksInPath().path
      let relative = path.hasPrefix(rootPath)
        ? String(path.dropFirst(rootPath.count))
        : path
      guard relative.contains(".mlmodelc/") else { continue }
      let modified = values.contentModificationDate?.timeIntervalSince1970 ?? 0
      entries.append("\(relative)\u{0}\(values.fileSize ?? -1)\u{0}\(modified)")
    }
    guard !entries.isEmpty else { return nil }
    let digest = SHA256.hash(data: Data(entries.sorted().joined(separator: "\n").utf8))
    return ParakeetSpecializationKey(
      modelPath: rootPath,
      modelFingerprint: digest.map { String(format: "%02x", $0) }.joined(),
      osBuild: osBuild(),
      computeUnits: Self.computeUnits
    )
  }

  func storedRecord() -> ParakeetSpecializationRecord? {
    guard let data = try? Data(contentsOf: fileURL) else { return nil }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return try? decoder.decode(ParakeetSpecializationRecord.self, from: data)
  }

  func expectsSpecializedModel(at repositoryURL: URL) -> Bool {
    guard let key = key(for: repositoryURL), let record = storedRecord() else { return false }
    return record.key == key
  }

  func recordSuccessfulLoad(of repositoryURL: URL, duration: Duration) {
    guard let key = key(for: repositoryURL) else { return }
    let components = duration.components
    let milliseconds = Int(components.seconds * 1_000 + components.attoseconds / 1_000_000_000_000_000)
    let record = ParakeetSpecializationRecord(
      key: key,
      loadMilliseconds: max(0, milliseconds),
      recordedAt: clock()
    )
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.sortedKeys]
    guard let data = try? encoder.encode(record) else { return }
    do {
      try fileManager.createDirectory(
        at: fileURL.deletingLastPathComponent(),
        withIntermediateDirectories: true
      )
      try data.write(to: fileURL, options: .atomic)
    } catch {
      return
    }
  }
}
#endif
