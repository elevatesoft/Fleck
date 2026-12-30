#if os(macOS) && CLEAN_DICTATION_ENHANCED_CANDIDATE
import Foundation
import Testing

@testable import FleckApp

private struct CalibrationFailure: Error {}

@MainActor
private func makeLegacyInstall(
  in root: URL,
  identity: String = "legacy-identity",
  revision: String = LegacyCleanupModelRemoval.revision,
  weightsByteCount: Int64 = LegacyCleanupModelRemoval.weightsByteCount
) throws -> URL {
  let identityRoot = root.appendingPathComponent(identity, isDirectory: true)
  let modelRoot = identityRoot
    .appendingPathComponent("installed", isDirectory: true)
    .appendingPathComponent(revision, isDirectory: true)
    .appendingPathComponent(LegacyCleanupModelRemoval.modelDirectoryName, isDirectory: true)
  try FileManager.default.createDirectory(at: modelRoot, withIntermediateDirectories: true)
  let weights = modelRoot.appendingPathComponent("model.safetensors")
  FileManager.default.createFile(atPath: weights.path, contents: nil)
  let handle = try FileHandle(forWritingTo: weights)
  try handle.truncate(atOffset: UInt64(weightsByteCount))
  try handle.close()
  return identityRoot
}

@Test @MainActor
func legacyCleanupModelIsRemovedAfterTheNewModelCalibrates() async throws {
  let root = TestPaths.temporaryDirectory()
  defer { TestPaths.remove(root) }
  let legacy = try makeLegacyInstall(in: root)
  let decoyDifferentRevision = try makeLegacyInstall(
    in: root, identity: "other-revision", revision: String(repeating: "a", count: 40)
  )
  let decoyDifferentWeights = try makeLegacyInstall(
    in: root, identity: "other-weights", weightsByteCount: 1_024
  )
  let configuration = try GemmaCleanupTestConfiguration.make(
    admittedBaseRoot: root,
    capacityProvider: { .max },
    architectureProvider: { true },
    startup: {},
    calibrate: {}
  )

  try await configuration.calibrate()

  #expect(!FileManager.default.fileExists(atPath: legacy.path))
  #expect(FileManager.default.fileExists(atPath: decoyDifferentRevision.path))
  #expect(FileManager.default.fileExists(atPath: decoyDifferentWeights.path))
}

@Test @MainActor
func legacyCleanupModelStaysWhenTheNewModelFailsToCalibrate() async throws {
  let root = TestPaths.temporaryDirectory()
  defer { TestPaths.remove(root) }
  let legacy = try makeLegacyInstall(in: root)
  let configuration = try GemmaCleanupTestConfiguration.make(
    admittedBaseRoot: root,
    capacityProvider: { .max },
    architectureProvider: { true },
    startup: {},
    calibrate: { throw CalibrationFailure() }
  )

  await #expect(throws: CalibrationFailure.self) { try await configuration.calibrate() }

  #expect(FileManager.default.fileExists(atPath: legacy.path))
}

@Test @MainActor
func legacyRemovalSkipsSymlinksAndIdentitiesHoldingOtherRevisions() throws {
  let root = TestPaths.temporaryDirectory()
  defer { TestPaths.remove(root) }
  let outside = TestPaths.temporaryDirectory()
  defer { TestPaths.remove(outside) }
  let target = try makeLegacyInstall(in: outside)
  try FileManager.default.createSymbolicLink(
    at: root.appendingPathComponent("linked-identity"), withDestinationURL: target
  )
  let mixed = try makeLegacyInstall(in: root, identity: "mixed")
  try FileManager.default.createDirectory(
    at: mixed.appendingPathComponent("installed/" + String(repeating: "b", count: 40)),
    withIntermediateDirectories: true
  )

  #expect(!LegacyCleanupModelRemoval.removeInstalledCopy(in: root))
  #expect(FileManager.default.fileExists(atPath: target.path))
  #expect(FileManager.default.fileExists(atPath: mixed.path))
}
#endif
