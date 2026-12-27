#if os(macOS) && DEBUG && CLEAN_DICTATION_ENHANCED_CANDIDATE
  import Foundation
  import Testing
  @testable import FleckApp

  @Test @MainActor
  func debugDictationAudioReplayIsOffWithoutExplicitOptIn() throws {
    let replay = try DebugDictationAudioReplay.configured(environment: [
      "FLECK_DEBUG_AUDIO_REPLAY_ROOT": "/not-an-authorized-replay-root",
    ])
    #expect(replay == nil)
  }

  @Test @MainActor
  func debugDictationAudioReplayRejectsUnmarkedAndSymlinkedRoots() throws {
    let manager = FileManager.default
    let original = manager.temporaryDirectory.resolvingSymlinksInPath()
      .appendingPathComponent("FleckReplayFixture-\(UUID().uuidString)", isDirectory: true)
    try manager.createDirectory(
      at: original, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
    )
    defer { try? manager.removeItem(at: original) }
    let alias = original.appendingPathComponent("alias")
    try manager.createSymbolicLink(at: alias, withDestinationURL: original)
    for url in [original, alias] {
      #expect(throws: (any Error).self) {
        _ = try DebugDictationAudioReplay.configured(environment: [
          "FLECK_DEBUG_AUDIO_REPLAY": "1", "FLECK_DEBUG_AUDIO_REPLAY_ROOT": url.path,
        ])
      }
    }
  }

  @Test @MainActor
  func debugDictationAudioReplayRejectsExistingNotesAndSymlinkedModelEntries() throws {
    let manager = FileManager.default
    let root = manager.temporaryDirectory
      .appendingPathComponent("FleckReplayFixture-\(UUID().uuidString)", isDirectory: true)
    let workspace = root.appendingPathComponent("Workspace", isDirectory: true)
    let external = root.appendingPathComponent("ExternalSynthetic", isDirectory: true)
    try manager.createDirectory(at: workspace, withIntermediateDirectories: true)
    try manager.createDirectory(at: external, withIntermediateDirectories: false)
    defer { try? manager.removeItem(at: root) }
    try DebugDictationAudioReplay.validateWorkspace(workspace)
    let linkedHistory = workspace.appendingPathComponent("DictationHistory")
    try manager.createSymbolicLink(at: linkedHistory, withDestinationURL: external)
    #expect(throws: (any Error).self) {
      try DebugDictationAudioReplay.validateWorkspace(workspace)
    }
    try manager.removeItem(at: linkedHistory)
    let models = workspace.appendingPathComponent("DictationModels")
    try manager.createDirectory(at: models, withIntermediateDirectories: false)
    try manager.createSymbolicLink(at: models.appendingPathComponent("linkedModel"), withDestinationURL: external)
    #expect(throws: (any Error).self) {
      try DebugDictationAudioReplay.validateWorkspace(workspace)
    }
    #expect(try manager.contentsOfDirectory(atPath: external.path).isEmpty)
  }

  @Test @MainActor
  func debugDictationAudioReplayExposesOnlyPacedSamplesAndStopsAfterRelease() async throws {
    let samples = Array(repeating: Float(0.03), count: 1_024)
    let audio = DebugDictationAudioReplay.Audio(samples: samples)
    try audio.start { _ in }
    #expect(audio.copySamples(in: 0..<samples.count) == nil)
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: .seconds(2))
    while !audio.isComplete, clock.now < deadline {
      try await clock.sleep(for: .milliseconds(5))
    }
    try #require(audio.isComplete)
    #expect(audio.firstInputBufferAt != nil)
    #expect(try audio.stopAndTakeSamples() == samples)
  }

  @Test @MainActor
  func debugDictationAudioReplayScriptAcceptsBoundedStepsAndKeepsVersionOneFixtures() throws {
    func decode(_ json: String) throws -> DebugDictationAudioReplay.Fixture {
      try JSONDecoder().decode(DebugDictationAudioReplay.Fixture.self, from: Data(json.utf8))
    }
    let v1 = try decode(#"{"audio":"spoken.wav","noteTitles":["Fleck"],"repetitions":2,"chooseAfterTake":["keep"]}"#)
    #expect(v1.script == nil && v1.seedNotes == nil)
    #expect(DebugDictationAudioReplay.validScript(v1.script))
    let script = try decode(#"""
      {"audio":"spoken.wav","noteTitles":["Fleck","Inbox"],"repetitions":1,"seedNotes":300,"script":[
        {"op":"take","count":20,"undo":true},
        {"op":"take","audio":"tap.wav","holdMs":150,"wait":false},
        {"op":"take","duringHold":[{"op":"focus","kind":"deactivate","delayMs":500}],
         "afterRelease":[{"op":"mutate","kind":"rename","title":"Fleck","to":"Fleck Renamed"}]},
        {"op":"take","duringHold":[{"op":"simulate","kind":"willSleep","delayMs":800}],"afterRelease":[{"op":"simulate","kind":"didWake"}]},
        {"op":"simulate","kind":"microphoneDenied"},{"op":"drain"},{"op":"undo","take":2},{"op":"sleep","ms":1000}]}
      """#)
    #expect(DebugDictationAudioReplay.validScript(script.script))
    #expect(DebugDictationAudioReplay.scriptAudioNames(script.script) == ["tap.wav"])
    let invalid = [
      #"[{"op":"launchMissiles"}]"#,
      #"[{"op":"mutate","kind":"format"}]"#,
      #"[{"op":"take","count":41}]"#,
      #"[{"op":"take","audio":"../escape.wav"}]"#,
      #"[{"op":"take","afterRelease":[{"op":"take"}]}]"#,
      #"[{"op":"sleep","duringHold":[{"op":"sleep"}]}]"#,
      #"[{"op":"take","count":40},{"op":"take","count":21}]"#,
      #"[{"op":"undo","take":1},{"op":"take"}]"#,
      #"[{"op":"take"},{"op":"undo","take":0}]"#,
    ]
    for steps in invalid {
      let fixture = try decode(#"{"audio":"spoken.wav","noteTitles":["Fleck"],"repetitions":1,"script":"# + steps + "}")
      #expect(!DebugDictationAudioReplay.validScript(fixture.script), "\(steps)")
    }
  }

  @Test @MainActor
  func debugDictationAudioReplaySeedsDistinctSimilarSyntheticNotes() {
    let notes = DebugDictationAudioReplay.seededNotes(300)
    #expect(notes.count == 300)
    #expect(Set(notes.map(\.title)).count == 300)
    #expect(notes.contains { $0.title.hasPrefix("Fleck Ideas ") })
    #expect(notes.allSatisfy { $0.body.hasPrefix("Synthetic seeded note") })
  }

  @Test @MainActor
  func debugDictationAudioReplayCanSimulateAMissingInputDevice() {
    let audio = DebugDictationAudioReplay.Audio(samples: Array(repeating: 0, count: 1_024), missingInput: true)
    #expect(throws: EnhancedSpeechCaptureError.missingInput) { try audio.start { _ in } }
    #expect(audio.firstInputBufferAt == nil)
  }
#endif
