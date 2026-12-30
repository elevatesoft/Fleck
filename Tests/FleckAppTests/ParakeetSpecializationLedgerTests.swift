#if os(macOS) && CLEAN_DICTATION_ENHANCED_CANDIDATE
import Foundation
import Testing

@testable import FleckApp

private final class LedgerOSBuild: @unchecked Sendable {
  var value = "Version 27.0.1 (Build 26A434)"
}

@MainActor
private struct LedgerFixture {
  let root: URL
  let applicationSupport: URL
  let repository: URL
  let osBuild: LedgerOSBuild
  let ledger: ParakeetSpecializationLedger

  init() throws {
    root = FileManager.default.temporaryDirectory
      .appendingPathComponent("parakeet-ledger-\(UUID().uuidString)", isDirectory: true)
    applicationSupport = root.appendingPathComponent("Application Support", isDirectory: true)
    repository = root.appendingPathComponent("models/parakeet-tdt-0.6b-v2", isDirectory: true)
    for name in ["Preprocessor", "Encoder", "Decoder", "JointDecision"] {
      let model = repository.appendingPathComponent("\(name).mlmodelc", isDirectory: true)
      try FileManager.default.createDirectory(
        at: model.appendingPathComponent("weights", isDirectory: true),
        withIntermediateDirectories: true
      )
      try Data("\(name)-weights".utf8).write(to: model.appendingPathComponent("weights/weight.bin"))
      try Data("\(name)-coreml".utf8).write(to: model.appendingPathComponent("coremldata.bin"))
    }
    try Data("{}".utf8).write(to: repository.appendingPathComponent("parakeet_vocab.json"))
    let osBuild = LedgerOSBuild()
    self.osBuild = osBuild
    ledger = ParakeetSpecializationLedger(
      applicationSupportURL: applicationSupport,
      osBuild: { osBuild.value }
    )
  }

  func remove() {
    try? FileManager.default.removeItem(at: root)
  }
}

@Test @MainActor
func parakeetSpecializationMissesUntilASuccessfulLoadIsRecorded() throws {
  let fixture = try LedgerFixture()
  defer { fixture.remove() }

  #expect(!fixture.ledger.expectsSpecializedModel(at: fixture.repository))
  fixture.ledger.recordSuccessfulLoad(of: fixture.repository, duration: .milliseconds(20_435))

  #expect(fixture.ledger.expectsSpecializedModel(at: fixture.repository))
  let record = try #require(fixture.ledger.storedRecord())
  #expect(record.loadMilliseconds == 20_435)
  #expect(record.key.osBuild == "Version 27.0.1 (Build 26A434)")
  #expect(record.key.computeUnits == "cpuAndNeuralEngine")
  #expect(
    FileManager.default.fileExists(
      atPath: fixture.applicationSupport
        .appendingPathComponent("DictationRuntime/parakeet-specialization.json").path
    )
  )

  let relaunched = ParakeetSpecializationLedger(
    applicationSupportURL: fixture.applicationSupport,
    osBuild: { "Version 27.0.1 (Build 26A434)" }
  )
  #expect(relaunched.expectsSpecializedModel(at: fixture.repository))
}

@Test @MainActor
func parakeetSpecializationIsInvalidatedByAnOSBuildChange() throws {
  let fixture = try LedgerFixture()
  defer { fixture.remove() }
  fixture.ledger.recordSuccessfulLoad(of: fixture.repository, duration: .seconds(1))

  fixture.osBuild.value = "Version 27.1 (Build 26B12)"

  #expect(!fixture.ledger.expectsSpecializedModel(at: fixture.repository))
}

@Test @MainActor
func parakeetSpecializationIsInvalidatedWhenCompiledModelFilesChange() throws {
  let fixture = try LedgerFixture()
  defer { fixture.remove() }
  fixture.ledger.recordSuccessfulLoad(of: fixture.repository, duration: .seconds(1))

  try Data("replacement encoder weights".utf8).write(
    to: fixture.repository.appendingPathComponent("Encoder.mlmodelc/weights/weight.bin")
  )

  #expect(!fixture.ledger.expectsSpecializedModel(at: fixture.repository))
}

@Test @MainActor
func parakeetSpecializationIgnoresFilesOutsideCompiledModels() throws {
  let fixture = try LedgerFixture()
  defer { fixture.remove() }
  fixture.ledger.recordSuccessfulLoad(of: fixture.repository, duration: .seconds(1))

  try Data("{\"tokens\":[]}".utf8).write(
    to: fixture.repository.appendingPathComponent("parakeet_vocab.json")
  )

  #expect(fixture.ledger.expectsSpecializedModel(at: fixture.repository))
}

@Test @MainActor
func parakeetSpecializationIsInvalidatedWhenTheModelMoves() throws {
  let fixture = try LedgerFixture()
  defer { fixture.remove() }
  fixture.ledger.recordSuccessfulLoad(of: fixture.repository, duration: .seconds(1))

  let moved = fixture.root.appendingPathComponent("models-moved/parakeet-tdt-0.6b-v2", isDirectory: true)
  try FileManager.default.createDirectory(
    at: moved.deletingLastPathComponent(),
    withIntermediateDirectories: true
  )
  try FileManager.default.copyItem(at: fixture.repository, to: moved)

  #expect(!fixture.ledger.expectsSpecializedModel(at: moved))
  #expect(fixture.ledger.expectsSpecializedModel(at: fixture.repository))
}

@Test @MainActor
func parakeetSpecializationTreatsMissingModelsAndCorruptRecordsAsMisses() throws {
  let fixture = try LedgerFixture()
  defer { fixture.remove() }
  let empty = fixture.root.appendingPathComponent("empty", isDirectory: true)
  try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)

  #expect(fixture.ledger.key(for: empty) == nil)
  fixture.ledger.recordSuccessfulLoad(of: empty, duration: .seconds(1))
  #expect(fixture.ledger.storedRecord() == nil)

  let recordURL = fixture.applicationSupport
    .appendingPathComponent("DictationRuntime/parakeet-specialization.json")
  try FileManager.default.createDirectory(
    at: recordURL.deletingLastPathComponent(),
    withIntermediateDirectories: true
  )
  try Data("not json".utf8).write(to: recordURL)
  #expect(!fixture.ledger.expectsSpecializedModel(at: fixture.repository))
}
#endif
