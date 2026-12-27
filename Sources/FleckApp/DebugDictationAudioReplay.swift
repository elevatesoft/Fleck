#if os(macOS) && DEBUG && CLEAN_DICTATION_ENHANCED_CANDIDATE
  import AppKit
  @preconcurrency import AVFAudio
  import Foundation
  import FleckCore
  import Speech

  @MainActor
  final class DebugDictationAudioReplay {
    struct Fixture: Decodable {
      let audio: String
      let noteTitles: [String]
      let repetitions: Int
      let bypassCleanup: Bool?
      let requireEnhancedReady: Bool?
      let takeGapMilliseconds: Int?
      let chooseAfterTake: [String]?
      let seedNotes: Int?
      let script: [Step]?
    }

    struct Step: Decodable {
      let op: String
      let audio: String?
      let holdMs: Int?
      let wait: Bool?
      let undo: Bool?
      let choose: String?
      let ms: Int?
      let kind: String?
      let title: String?
      let to: String?
      let count: Int?
      let take: Int?
      let delayMs: Int?
      let duringHold: [Step]?
      let afterRelease: [Step]?
    }

    enum ReplayError: Error {
      case invalidFixture
      case noAuthorizedAppleSpeech
      case timedOut(String)
    }

    let supportURL: URL
    let monitor = Monitor()
    let escapeRegistrar = EscapeRegistrar()
    private let root: URL
    private let fixture: Fixture
    private let samples: [Float]
    private let scriptSamples: [String: [Float]]
    private let clock = ContinuousClock()
    private let origin = ContinuousClock.now
    private var audio: Audio?
    private var engine: DictationSpeechEngine?
    private var attemptedAppleFallback = false
    private var usedAppleFallback = false
    private var terminal: String?
    private var terminalAt: ContinuousClock.Instant?
    private var cleanupOutcome: DictationCleanupOutcome?
    private var diagnostics: DictationRuntimeMeasurements.Diagnostics?
    private var phases: [Phase] = []
    private var started = false
    private var scriptMode = false
    private var takes: [Take] = []
    private var pendingTake: Take?
    private var audioTake: Take?
    private var nextSamples: [Float]?
    private var microphoneDenied = false
    private var inputMissing = false
    private(set) static var active: DebugDictationAudioReplay?

    static func configureForLaunch() -> DebugDictationAudioReplay? {
      do {
        let replay = try configured(environment: ProcessInfo.processInfo.environment)
        active = replay
        return replay
      } catch {
        FileHandle.standardError.write(Data("Invalid private Debug dictation replay fixture.\n".utf8))
        exit(EXIT_FAILURE)
      }
    }

    static func configured(environment: [String: String]) throws -> DebugDictationAudioReplay? {
      guard environment["FLECK_DEBUG_AUDIO_REPLAY"] == "1" else { return nil }
      guard let path = environment["FLECK_DEBUG_AUDIO_REPLAY_ROOT"], path.hasPrefix("/") else {
        throw ReplayError.invalidFixture
      }
      return try DebugDictationAudioReplay(root: URL(fileURLWithPath: path, isDirectory: true))
    }

    private init(root: URL) throws {
      let manager = FileManager.default
      let liveSupport = manager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .resolvingSymlinksInPath().standardizedFileURL.path
      let path = root.standardizedFileURL.path
      guard root.resolvingSymlinksInPath().standardizedFileURL.path == path,
        path != liveSupport, !path.hasPrefix(liveSupport + "/"),
        !liveSupport.hasPrefix(path + "/"),
        try Self.boundedFile(root.appendingPathComponent(".fleck-debug-replay"), maxBytes: 128)
          == Data("fleck-debug-dictation-v1\n".utf8)
      else { throw ReplayError.invalidFixture }
      let attributes = try manager.attributesOfItem(atPath: path)
      guard attributes[.ownerAccountID] as? Int == Int(getuid()),
        let permissions = attributes[.posixPermissions] as? Int, permissions & 0o077 == 0
      else { throw ReplayError.invalidFixture }
      let fixture = try JSONDecoder().decode(
        Fixture.self,
        from: Self.boundedFile(root.appendingPathComponent("fixture.json"), maxBytes: 65_536)
      )
      guard (1...3).contains(fixture.repetitions), (1...8).contains(fixture.noteTitles.count),
        Set(fixture.noteTitles).count == fixture.noteTitles.count,
        fixture.noteTitles.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 128 }),
        fixture.audio == (fixture.audio as NSString).lastPathComponent,
        fixture.audio.lowercased().hasSuffix(".wav"),
        (0...1_000).contains(fixture.seedNotes ?? 0),
        Self.validScript(fixture.script)
      else { throw ReplayError.invalidFixture }
      let support = root.appendingPathComponent("Workspace", isDirectory: true)
      guard support.resolvingSymlinksInPath().standardizedFileURL.path == support.standardizedFileURL.path,
        try support.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
      else { throw ReplayError.invalidFixture }
      try Self.validateWorkspace(support)
      let samples = try Self.loadSamples(root.appendingPathComponent(fixture.audio))
      var scriptSamples: [String: [Float]] = [:]
      for name in Self.scriptAudioNames(fixture.script) where name != fixture.audio {
        scriptSamples[name] = try Self.loadSamples(root.appendingPathComponent(name))
      }
      self.root = root
      self.fixture = fixture
      self.supportURL = support
      self.samples = samples
      self.scriptSamples = scriptSamples
    }

    static func loadSamples(_ wave: URL) throws -> [Float] {
      try checkFile(wave, maxBytes: 6_500_000)
      let source = try AVAudioFile(forReading: wave, commonFormat: .pcmFormatFloat32, interleaved: false)
      let format = source.processingFormat
      guard format.sampleRate == 16_000, format.channelCount == 1,
        source.length >= 8_000, source.length <= 3_200_000,
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(source.length))
      else { throw ReplayError.invalidFixture }
      try source.read(into: buffer)
      guard let channel = buffer.floatChannelData?[0],
        AVAudioFramePosition(buffer.frameLength) == source.length
      else {
        throw ReplayError.invalidFixture
      }
      let samples = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
      guard samples.allSatisfy(\.isFinite) else { throw ReplayError.invalidFixture }
      return samples
    }

    static let scriptOperations: Set<String> = ["take", "sleep", "drain", "undo", "mutate", "simulate", "focus"]
    static let scriptKinds: [String: Set<String>] = [
      "mutate": ["rename", "delete", "edit", "select"],
      "simulate": ["microphoneDenied", "microphoneAuthorized", "inputMissing", "inputPresent", "willSleep", "didWake"],
      "focus": ["deactivate", "hide", "unhide", "activate"],
    ]

    static func validScript(_ script: [Step]?, depth: Int = 0) -> Bool {
      guard let script else { return true }
      guard depth <= 1, (1...64).contains(script.count) || (depth == 1 && script.count <= 8) else { return false }
      let audioNames = scriptAudioNames(script)
      guard audioNames.count <= 8, audioNames.allSatisfy({
        $0 == ($0 as NSString).lastPathComponent && $0.lowercased().hasSuffix(".wav")
      }) else { return false }
      var expandedTakes = 0
      for step in script {
        guard scriptOperations.contains(step.op), (1...40).contains(step.count ?? 1),
          (0...600_000).contains(step.ms ?? 0), (0...600_000).contains(step.holdMs ?? 0),
          (0...60_000).contains(step.delayMs ?? 0), (step.title?.utf8.count ?? 0) <= 128,
          (step.to?.utf8.count ?? 0) <= 512
        else { return false }
        if let kinds = scriptKinds[step.op], !kinds.contains(step.kind ?? "") { return false }
        if depth == 1, step.op == "take" || step.op == "drain" || step.op == "undo" { return false }
        if step.op == "undo", let ordinal = step.take, ordinal < 1 || ordinal > expandedTakes { return false }
        if step.op == "take" {
          expandedTakes += step.count ?? 1
          guard validScript(step.duringHold, depth: depth + 1),
            validScript(step.afterRelease, depth: depth + 1)
          else { return false }
        } else if step.duringHold != nil || step.afterRelease != nil {
          return false
        }
      }
      return expandedTakes <= 60
    }

    static func scriptAudioNames(_ script: [Step]?) -> Set<String> {
      Set((script ?? []).compactMap(\.audio))
    }

    private static func checkFile(_ url: URL, maxBytes: Int) throws {
      let attributes = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
      guard attributes.isRegularFile == true, attributes.isSymbolicLink != true,
        let bytes = attributes.fileSize, bytes > 0, bytes <= maxBytes
      else { throw ReplayError.invalidFixture }
    }

    private static func boundedFile(_ url: URL, maxBytes: Int) throws -> Data {
      try checkFile(url, maxBytes: maxBytes)
      return try Data(contentsOf: url)
    }

    static func validateWorkspace(_ support: URL) throws {
      let manager = FileManager.default
      let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
      let children = try manager.contentsOfDirectory(at: support, includingPropertiesForKeys: Array(keys))
      for child in children {
        let value = try child.resourceValues(forKeys: keys)
        guard ["CleanupModels", "DictationModels"].contains(child.lastPathComponent),
          value.isDirectory == true, value.isSymbolicLink != true
        else { throw ReplayError.invalidFixture }
        var failed = false
        guard let items = manager.enumerator(at: child, includingPropertiesForKeys: Array(keys), errorHandler: {
          _, _ in
          failed = true
          return false
        }) else { throw ReplayError.invalidFixture }
        for case let item as URL in items {
          let value = try item.resourceValues(forKeys: keys)
          guard value.isSymbolicLink != true,
            value.isDirectory == true || value.isRegularFile == true
          else { throw ReplayError.invalidFixture }
        }
        guard !failed else { throw ReplayError.invalidFixture }
      }
    }

    var permissions: DictationPermissionController {
      DictationPermissionController(
        microphoneStatus: { [weak self] in self?.microphoneDenied == true ? .denied : .authorized },
        speechStatus: { SFSpeechRecognizer.authorizationStatus() == .authorized ? .authorized : .denied },
        requestMicrophone: { false },
        requestSpeech: { false }
      )
    }

    var bypassCleanup: Bool { fixture.bypassCleanup == true }

    struct RawOnly: IncrementalDictationCleaning {
      func clean(_ request: IncrementalCleanupRequest) async throws -> IncrementalCleanupDecision {
        try Task.checkCancellation()
        return .baseline(reason: .backendUnavailable)
      }
    }

    func makeAudio(engine: DictationSpeechEngine) -> Audio {
      let audio = Audio(samples: nextSamples ?? samples, missingInput: inputMissing)
      self.engine = engine
      self.audio = audio
      if scriptMode, let take = audioTake, take.audio == nil {
        take.audio = audio
        take.engine = engine
      }
      return audio
    }

    func makeAppleEngine() throws -> any SpeechEngine {
      guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
        throw ReplayError.noAuthorizedAppleSpeech
      }
      return AppleEngine(audio: makeAudio(engine: .standard))
    }

    func record(_ observation: DictationDiagnosticObservation) {
      diagnostics = observation.diagnostics
      if scriptMode {
        let take = takes.first(where: { $0.sessionID == observation.captureID })
          ?? takes.last(where: { $0.sessionID != nil && $0.diagnostics == nil })
        take?.diagnostics = observation.diagnostics
      }
    }

    func recordAppleFallback(recognizedText: Bool? = nil) {
      attemptedAppleFallback = true
      if recognizedText == true { usedAppleFallback = true }
      if scriptMode, let take = takes.last(where: { $0.terminal == nil && $0.engine == .standard })
        ?? takes.last(where: { $0.terminal == nil }) {
        take.attemptedAppleFallback = true
        if recognizedText == true { take.usedAppleFallback = true }
      }
    }

    func record(_ event: DictationCoordinatorEvent, window: Int?, at instant: ContinuousClock.Instant) {
      let phase: String
      switch event.phase {
      case .idle: phase = "idle"
      case .arming: phase = "arming"
      case .listening: phase = "listening"
      case .finalizing: phase = "finalizing"
      case .cleaning: phase = "cleaning"
      case .routing: phase = "routing"
      case .saved: phase = "saved"
      case .failed: phase = "failed"
      }
      if phases.last?.name != phase, phases.count < 128 {
        phases.append(Phase(name: phase, atMs: milliseconds(instant), window: window))
      }
      if scriptMode, let take = scriptTake(for: event.context?.sessionID) {
        if take.phases.last?.name != phase, take.phases.count < 128 {
          take.phases.append(Phase(name: phase, atMs: milliseconds(instant), window: window))
        }
        if take.terminal == nil {
          switch event.terminal {
          case .saved(_, let cleanup, _): take.terminal = "saved"; take.cleanupOutcome = cleanup
          case .cancelled: take.terminal = "cancelled"
          case .noSpeech: take.terminal = "no_speech"
          case .failed(let message): take.terminal = "failed"; take.failure = message
          case nil: break
          }
          if take.terminal != nil { take.terminalAt = instant }
        }
      }
      if event.terminal != nil { terminalAt = instant }
      switch event.terminal {
      case .saved(_, let cleanup, _): terminal = "saved"; cleanupOutcome = cleanup
      case .cancelled: terminal = "cancelled"
      case .noSpeech: terminal = "no_speech"
      case .failed: terminal = "failed"
      case nil: break
      }
    }

    func drive(runtime: DictationRuntime, appState: AppState) async {
      guard !started else { return }
      started = true
      do {
        await appState.waitUntilInitialLoad()
        guard appState.initialSnapshotSource == .fresh, appState.saveError == nil,
          appState.workspace.notes.allSatisfy({
          $0.title == "Untitled" && $0.body.isEmpty && !$0.agentAccess
        }) else { throw ReplayError.invalidFixture }
        let notes = fixture.noteTitles.map { Note(title: $0) } + Self.seededNotes(fixture.seedNotes ?? 0)
        appState.workspace = Workspace(notes: notes, selectedNoteID: notes.first?.id)
        appState.updatePreferences {
          $0.dictationCapturePreference = .smartCapture
          $0.dictationModifierKey = .rightOption
          $0.dictationHistoryEnabled = true
          $0.dictationCapsuleEnabled = true
        }
        if fixture.requireEnhancedReady == true {
          try await wait("verified Enhanced model readiness", timeout: .seconds(130)) {
            runtime.modelManager.state == .ready
              && runtime.admittedModelSettingsViewModel.presentation.allowsEnhancedPreference
          }
        }
        try runtime.shortcutController.configure(.rightOption)
        runtime.presentDebugReplayStandby()
        let panel = runtime.capsuleController.panel
        try await wait("owned pill window", timeout: .seconds(5)) { panel.isVisible && panel.windowNumber > 0 }
        try write(Ready(pid: ProcessInfo.processInfo.processIdentifier, window: panel.windowNumber,
          width: panel.frame.width, height: panel.frame.height), to: "ready.json")
        try await wait("start signal", timeout: .seconds(45)) {
          FileManager.default.fileExists(atPath: root.appendingPathComponent("start").path)
        }
        if let script = fixture.script {
          try await runScript(script, runtime: runtime, appState: appState)
          return
        }
        for ordinal in 1...fixture.repetitions {
          if ordinal > 1 {
            try await clock.sleep(for: .milliseconds(min(max(fixture.takeGapMilliseconds ?? 1_500, 0), 600_000)))
          }
          audio = nil
          engine = nil
          attemptedAppleFallback = false
          usedAppleFallback = false
          terminal = nil
          terminalAt = nil
          cleanupOutcome = nil
          diagnostics = nil
          phases.removeAll()
          let before = appState.workspace.notes
          let previousHistoryID = runtime.historyController.records.first?.id
          let press = clock.now
          monitor.emit(.pressed(.rightOption))
          try await wait("file audio input", timeout: .seconds(70)) {
            self.audio?.isComplete == true || self.terminal != nil
          }
          let release = clock.now
          monitor.emit(.released(.rightOption))
          try await wait("dictation terminal", timeout: .seconds(100)) { self.terminal != nil }
          guard let terminalTime = terminalAt else { throw ReplayError.invalidFixture }
          if terminal == "saved" {
            try await wait("synthetic history receipt", timeout: .seconds(3)) {
              runtime.historyController.records.first.map { $0.id != previousHistoryID } ?? false
            }
          }
          let store = LocalStore(rootURL: supportURL)
          let persisted = try await store.loadSnapshot().workspace.notes
          let latest = runtime.historyController.records.first.flatMap { $0.id != previousHistoryID ? $0 : nil }
          var chosen: String? = nil
          var savedAfterChoice: [String: String]? = nil
          if terminal == "saved", let choices = fixture.chooseAfterTake,
            choices.indices.contains(ordinal - 1)
          {
            chosen = try await chooseInboxDestination(choices[ordinal - 1], runtime: runtime)
            savedAfterChoice = Self.bodies(try await store.loadSnapshot().workspace.notes)
          }
          var undoRestored: Bool? = nil
          if terminal == "saved", runtime.recoveryAction == .undo {
            await runtime.performRecoveryAction()
            let restored = try await store.loadSnapshot().workspace.notes
            let ids = Set(before.map(\.id))
            let retained = restored.filter { ids.contains($0.id) }
            let new = restored.filter { !ids.contains($0.id) }
            undoRestored = retained.count == before.count && Self.bodies(retained) == Self.bodies(before)
              && (new.isEmpty || (new.count == 1 && new[0].title == "Inbox" && new[0].body.isEmpty))
          }
          try write(Receipt(
            captureEngine: engine.map(\.rawValue),
            recognizer: usedAppleFallback || engine == .standard ? "appleSpeechFile" : (engine == nil ? nil : "parakeet"),
            attemptedAppleFallback: attemptedAppleFallback,
            terminal: terminal,
            forcedRawControl: bypassCleanup,
            cleanupOutcome: cleanupOutcome,
            diagnostics: diagnostics,
            pressMs: milliseconds(press), releaseMs: milliseconds(release), terminalMs: milliseconds(terminalTime),
            raw: latest?.rawTranscript, cleaned: latest?.cleanedTranscript, saved: Self.bodies(persisted),
            chosen: chosen, savedAfterChoice: savedAfterChoice,
            undoRestored: undoRestored, phases: phases
          ), to: "take-\(ordinal).json")
          if terminal != "saved" { break }
        }
      } catch {
        try? write(["error": String(describing: error)], to: "error.json")
        await runtime.shutdown()
      }
    }

    private final class Take {
      let ordinal: Int
      let step: Int
      let holdMs: Int?
      let waited: Bool
      var audio: Audio?
      var engine: DictationSpeechEngine?
      var sessionID: UUID?
      var terminal: String?
      var failure: String?
      var terminalAt: ContinuousClock.Instant?
      var cleanupOutcome: DictationCleanupOutcome?
      var diagnostics: DictationRuntimeMeasurements.Diagnostics?
      var phases: [Phase] = []
      var press: ContinuousClock.Instant?
      var release: ContinuousClock.Instant?
      var before: [Note] = []
      var previousHistoryID: UUID?
      var attemptedAppleFallback = false
      var usedAppleFallback = false
      var events: [String] = []
      var written = false

      init(ordinal: Int, step: Int, holdMs: Int?, waited: Bool) {
        self.ordinal = ordinal
        self.step = step
        self.holdMs = holdMs
        self.waited = waited
      }
    }

    private struct ScriptReceipt: Encodable {
      let ordinal: Int
      let step: Int
      let sessionID: String?
      let holdMs: Int?
      let waited: Bool
      let samplesHeard: Int?
      let captureEngine: String?
      let recognizer: String?
      let attemptedAppleFallback: Bool
      let terminal: String?
      let failure: String?
      let cleanupOutcome: DictationCleanupOutcome?
      let diagnostics: DictationRuntimeMeasurements.Diagnostics?
      let pressMs: Double?
      let releaseMs: Double?
      let terminalMs: Double?
      let historyFound: Bool
      let historyRequiresInboxReview: Bool?
      let raw: String?
      let cleaned: String?
      let filed: [String]?
      let recoveryRecordRaw: String?
      let notesBefore: Int
      let saved: [String: String]
      let chosen: String?
      let savedAfterChoice: [String: String]?
      let undoRestored: Bool?
      let events: [String]
      let phases: [Phase]
    }

    private struct StepReceipt: Encodable {
      let step: Int
      let op: String
      let detail: [String]
      let atMs: Double
      let restoredToBeforeTake: Bool?
      let saved: [String: String]?
    }

    private struct ScriptDone: Encodable {
      let takes: Int
      let written: Int
      let unresolved: [Int]
      let historyRecords: Int
      let notes: Int
    }

    static func seededNotes(_ count: Int) -> [Note] {
      let stems = ["Fleck", "Fleck Ideas", "School", "Computer Science", "Groceries", "Budget", "Work", "Reading"]
      let kinds = ["notes", "meeting", "draft", "todo", "log"]
      return (0..<count).map { index in
        let stem = stems[index % stems.count]
        let kind = kinds[(index / stems.count) % kinds.count]
        return Note(
          title: "\(stem) \(kind) \(index + 1)",
          body: "Synthetic seeded note \(index + 1) about \(stem.lowercased()) \(kind)."
        )
      }
    }

    private func scriptTake(for sessionID: UUID?) -> Take? {
      if let sessionID {
        if let take = takes.first(where: { $0.sessionID == sessionID }) { return take }
        if let take = pendingTake, take.sessionID == nil {
          take.sessionID = sessionID
          return take
        }
        return nil
      }
      return pendingTake ?? takes.last(where: { $0.terminal == nil })
    }

    private func runScript(_ script: [Step], runtime: DictationRuntime, appState: AppState) async throws {
      scriptMode = true
      let store = LocalStore(rootURL: supportURL)
      for (offset, step) in script.enumerated() {
        for _ in 0..<(step.count ?? 1) {
          try await perform(step, index: offset + 1, runtime: runtime, appState: appState, store: store)
        }
      }
      let deadline = clock.now.advanced(by: .seconds(120))
      while takes.contains(where: { $0.terminal == nil && $0.sessionID != nil }), clock.now < deadline {
        try await clock.sleep(for: .milliseconds(15))
      }
      try await finalizeTakes(runtime: runtime, store: store, undo: false, choose: nil)
      try write(ScriptDone(
        takes: takes.count, written: takes.filter(\.written).count,
        unresolved: takes.filter { !$0.written }.map(\.ordinal),
        historyRecords: runtime.historyController.records.count,
        notes: appState.workspace.notes.count
      ), to: "script-done.json")
    }

    private func perform(
      _ step: Step, index: Int, runtime: DictationRuntime, appState: AppState, store: LocalStore
    ) async throws {
      switch step.op {
      case "take":
        try await performTake(step, index: index, runtime: runtime, appState: appState, store: store)
      case "sleep":
        try await clock.sleep(for: .milliseconds(step.ms ?? 0))
      case "drain":
        let deadline = clock.now.advanced(by: .seconds(100))
        while takes.contains(where: { $0.terminal == nil && $0.sessionID != nil }), clock.now < deadline {
          try await clock.sleep(for: .milliseconds(15))
        }
        try await finalizeTakes(runtime: runtime, store: store, undo: false, choose: nil)
      case "undo":
        let available = runtime.recoveryAction == .undo
        if available { await runtime.performRecoveryAction() }
        let restored = try await store.loadSnapshot().workspace.notes
        var matches: Bool? = nil
        if let ordinal = step.take, ordinal >= 1, ordinal <= takes.count {
          matches = Self.restored(restored, before: takes[ordinal - 1].before)
        }
        try write(StepReceipt(
          step: index, op: "undo", detail: ["available=\(available)"], atMs: milliseconds(clock.now),
          restoredToBeforeTake: matches, saved: Self.bodies(restored)
        ), to: "step-\(index)-\(milliseconds(clock.now).rounded()).json")
      default:
        let detail = apply(step, appState: appState)
        try write(StepReceipt(
          step: index, op: step.op, detail: [detail], atMs: milliseconds(clock.now),
          restoredToBeforeTake: nil, saved: nil
        ), to: "step-\(index)-\(milliseconds(clock.now).rounded()).json")
      }
    }

    private func apply(_ step: Step, appState: AppState) -> String {
      let title = step.title ?? ""
      let note = appState.workspace.notes.first(where: { $0.title == title })
      switch (step.op, step.kind ?? "") {
      case ("mutate", "rename"):
        guard let note else { return "rename missing \(title)" }
        appState.select(note.id)
        appState.updateSelected(title: step.to ?? "\(title) renamed")
        return "renamed \(title) -> \(step.to ?? "\(title) renamed")"
      case ("mutate", "delete"):
        guard let note else { return "delete missing \(title)" }
        return "trashed \(title) \(appState.moveToTrash(note.id, suppressConfirmation: true))"
      case ("mutate", "edit"):
        guard let note else { return "edit missing \(title)" }
        appState.select(note.id)
        let current = appState.workspace.notes.first(where: { $0.id == note.id })?.body ?? ""
        appState.updateSelected(body: current + (step.to ?? "\nTyped while dictating."))
        return "edited \(title)"
      case ("mutate", "select"):
        guard let note else { return "select missing \(title)" }
        appState.select(note.id, countsAsOpen: true)
        return "selected \(title)"
      case ("simulate", "microphoneDenied"): microphoneDenied = true; return "microphone denied"
      case ("simulate", "microphoneAuthorized"): microphoneDenied = false; return "microphone authorized"
      case ("simulate", "inputMissing"): inputMissing = true; return "input missing"
      case ("simulate", "inputPresent"): inputMissing = false; return "input present"
      case ("simulate", "willSleep"):
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: NSWorkspace.shared)
        return "posted willSleep"
      case ("simulate", "didWake"):
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: NSWorkspace.shared)
        return "posted didWake"
      case ("focus", "deactivate"): NSApp.deactivate(); return "deactivated"
      case ("focus", "hide"): NSApp.hide(nil); return "hidden"
      case ("focus", "unhide"): NSApp.unhide(nil); return "unhidden"
      case ("focus", "activate"): NSApp.activate(); return "activated"
      default: return "ignored \(step.op) \(step.kind ?? "")"
      }
    }

    private func performTake(
      _ step: Step, index: Int, runtime: DictationRuntime, appState: AppState, store: LocalStore
    ) async throws {
      let waits = step.wait ?? true
      let take = Take(ordinal: takes.count + 1, step: index, holdMs: step.holdMs, waited: waits)
      take.before = appState.workspace.notes
      take.previousHistoryID = runtime.historyController.records.first?.id
      nextSamples = step.audio.flatMap { scriptSamples[$0] } ?? samples
      takes.append(take)
      pendingTake = take
      audioTake = take
      take.press = clock.now
      monitor.emit(.pressed(.rightOption))
      let holdStart = clock.now
      let sessionDeadline = holdStart.advanced(by: .milliseconds(min(step.holdMs ?? 300, 300)))
      while take.sessionID == nil, clock.now < sessionDeadline {
        try await clock.sleep(for: .milliseconds(5))
      }
      if take.sessionID != nil {
        pendingTake = nil
      } else {
        take.events.append("no coordinator session within \(min(step.holdMs ?? 300, 300)) ms of press")
      }
      for nested in step.duringHold ?? [] {
        try await clock.sleep(for: .milliseconds(nested.delayMs ?? 0))
        take.events.append("hold+\(Int(milliseconds(clock.now) - milliseconds(holdStart)))ms \(apply(nested, appState: appState))")
      }
      if let holdMs = step.holdMs {
        try await clock.sleep(until: holdStart.advanced(by: .milliseconds(holdMs)))
      } else {
        let expected = Double((nextSamples ?? samples).count) / 16_000
        let deadline = clock.now.advanced(by: .seconds(expected + 30))
        while clock.now < deadline {
          if take.audio?.isComplete == true || take.terminal != nil { break }
          if take.audio == nil, take.sessionID == nil, clock.now >= holdStart.advanced(by: .seconds(10)) {
            take.events.append("no capture started within 10 s of press")
            break
          }
          try await clock.sleep(for: .milliseconds(15))
        }
      }
      take.release = clock.now
      monitor.emit(.released(.rightOption))
      for nested in step.afterRelease ?? [] {
        try await clock.sleep(for: .milliseconds(nested.delayMs ?? 0))
        let before = take.terminal == nil ? "before-terminal" : "after-terminal"
        take.events.append("release+\(Int(milliseconds(clock.now) - milliseconds(take.release!)))ms \(before) \(apply(nested, appState: appState))")
      }
      nextSamples = nil
      if waits {
        let deadline = clock.now.advanced(by: .seconds(100))
        while take.terminal == nil, clock.now < deadline {
          if take.sessionID == nil, clock.now >= take.release!.advanced(by: .seconds(5)) { break }
          try await clock.sleep(for: .milliseconds(15))
        }
        try await finalizeTakes(runtime: runtime, store: store, undo: step.undo == true, choose: step.choose)
      } else {
        try await finalizeTakes(runtime: runtime, store: store, undo: false, choose: nil, excluding: take)
      }
    }

    private func finalizeTakes(
      runtime: DictationRuntime, store: LocalStore, undo: Bool, choose: String?, excluding: Take? = nil
    ) async throws {
      let ready = takes.filter { !$0.written && $0 !== excluding && ($0.terminal != nil || $0.sessionID == nil) }
      for take in ready {
        try await finalize(take, runtime: runtime, store: store,
          undo: undo && take === takes.last, choose: take === takes.last ? choose : nil)
      }
    }

    private func finalize(
      _ take: Take, runtime: DictationRuntime, store: LocalStore, undo: Bool, choose: String?
    ) async throws {
      take.written = true
      if take.terminal == "saved", let sessionID = take.sessionID {
        try? await wait("history receipt \(take.ordinal)", timeout: .seconds(3)) {
          runtime.historyController.records.contains(where: { $0.id == sessionID })
            || runtime.historyController.records.first.map { $0.id != take.previousHistoryID } ?? false
        }
      }
      let record = take.sessionID.flatMap { id in runtime.historyController.records.first(where: { $0.id == id }) }
      let persisted = try await store.loadSnapshot().workspace.notes
      var chosen: String? = nil
      var savedAfterChoice: [String: String]? = nil
      if take.terminal == "saved", let wanted = choose {
        do {
          chosen = try await chooseInboxDestination(wanted, runtime: runtime)
          savedAfterChoice = Self.bodies(try await store.loadSnapshot().workspace.notes)
        } catch {
          take.events.append("choose \(wanted) failed: \(error)")
        }
      }
      var undoRestored: Bool? = nil
      if undo, take.terminal == "saved" {
        if runtime.recoveryAction == .undo {
          await runtime.performRecoveryAction()
          undoRestored = Self.restored(try await store.loadSnapshot().workspace.notes, before: take.before)
        } else {
          take.events.append("undo unavailable: \(String(describing: runtime.recoveryAction))")
          undoRestored = false
        }
      }
      try write(ScriptReceipt(
        ordinal: take.ordinal, step: take.step, sessionID: take.sessionID?.uuidString, holdMs: take.holdMs,
        waited: take.waited, samplesHeard: take.audio?.recordedSampleCount,
        captureEngine: take.engine.map(\.rawValue),
        recognizer: take.usedAppleFallback || take.engine == .standard
          ? "appleSpeechFile" : (take.engine == nil ? nil : "parakeet"),
        attemptedAppleFallback: take.attemptedAppleFallback, terminal: take.terminal, failure: take.failure,
        cleanupOutcome: take.cleanupOutcome, diagnostics: take.diagnostics,
        pressMs: take.press.map { milliseconds($0) }, releaseMs: take.release.map { milliseconds($0) },
        terminalMs: take.terminalAt.map { milliseconds($0) },
        historyFound: record != nil, historyRequiresInboxReview: record?.requiresInboxReview,
        raw: record?.rawTranscript, cleaned: record?.cleanedTranscript,
        filed: record?.filedDestinations.map { $0.map { String(describing: $0) } },
        recoveryRecordRaw: runtime.historyController.temporaryRecoveryRecord?.rawTranscript,
        notesBefore: take.before.count, saved: Self.bodies(persisted.filter { note in
          !note.body.hasPrefix("Synthetic seeded note") || take.before.first(where: { $0.id == note.id })?.body != note.body
        }),
        chosen: chosen, savedAfterChoice: savedAfterChoice, undoRestored: undoRestored,
        events: take.events, phases: take.phases
      ), to: "take-\(take.ordinal).json")
    }

    private static func restored(_ restored: [Note], before: [Note]) -> Bool {
      let ids = Set(before.map(\.id))
      let retained = restored.filter { ids.contains($0.id) }
      let new = restored.filter { !ids.contains($0.id) }
      return retained.count == before.count && bodies(retained) == bodies(before)
        && (new.isEmpty || (new.count == 1 && new[0].title == "Inbox" && new[0].body.isEmpty))
    }

    private func wait(
      _ stage: String, timeout: Duration, until condition: () -> Bool
    ) async throws {
      let deadline = clock.now.advanced(by: timeout)
      while !condition() {
        if clock.now >= deadline { throw ReplayError.timedOut(stage) }
        try await clock.sleep(for: .milliseconds(15))
      }
    }

    private func write(_ value: some Encodable, to name: String) throws {
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
      try encoder.encode(value).write(to: root.appendingPathComponent(name), options: .withoutOverwriting)
    }

    private func milliseconds(_ instant: ContinuousClock.Instant) -> Double {
      let components = origin.duration(to: instant).components
      return Double(components.seconds) * 1_000 + Double(components.attoseconds) / 1e15
    }

    private func chooseInboxDestination(_ wanted: String, runtime: DictationRuntime) async throws -> String {
      try await wait("inbox chooser", timeout: .seconds(3)) { runtime.inboxChooser != nil }
      guard let chooser = runtime.inboxChooser else { throw ReplayError.invalidFixture }
      let choice = chooser.choices.first { $0.title == wanted }
      let keep = wanted == "keep"
      guard let title = keep ? (chooser.allowsKeepInInbox ? chooser.keepInboxTitle : nil) : choice?.menuTitle
      else { throw ReplayError.invalidFixture }
      await runtime.chooseInboxDestination(chooser, noteID: keep ? nil : choice?.id)
      try await wait("chooser resolution", timeout: .seconds(10)) {
        runtime.coordinator.canConfigureShortcut && runtime.inboxChooser?.captureID != chooser.captureID
      }
      return title
    }

    private static func bodies(_ notes: [Note]) -> [String: String] {
      var result: [String: String] = [:]
      for note in notes { result[note.title] = note.body }
      return result
    }

    private struct Ready: Encodable {
      let pid: Int32
      let window: Int
      let width: Double
      let height: Double
    }

    private struct Phase: Encodable {
      let name: String
      let atMs: Double
      let window: Int?
    }

    private struct Receipt: Encodable {
      let captureEngine: String?
      let recognizer: String?
      let attemptedAppleFallback: Bool
      let terminal: String?
      let forcedRawControl: Bool
      let cleanupOutcome: DictationCleanupOutcome?
      let diagnostics: DictationRuntimeMeasurements.Diagnostics?
      let pressMs: Double
      let releaseMs: Double
      let terminalMs: Double
      let raw: String?
      let cleaned: String?
      let saved: [String: String]
      let chosen: String?
      let savedAfterChoice: [String: String]?
      let undoRestored: Bool?
      let phases: [Phase]
    }

    @MainActor
    final class Monitor: ModifierKeyMonitoring {
      var transitionHandler: ((ModifierKeyTransition) -> Void)?
      var stateHandler: ((ModifierMonitorState) -> Void)?
      let accessGranted = true
      func start() throws { stateHandler?(.running) }
      func stop() { stateHandler?(.stopped) }
      func requestAccess() -> Bool { true }
      func emit(_ transition: ModifierKeyTransition) { transitionHandler?(transition) }
    }

    @MainActor
    final class EscapeRegistrar: EscapeHotKeyRegistering {
      var eventHandler: (() -> Void)?
      func register() throws {}
      func unregister() throws {}
    }

    @MainActor
    final class Audio: EnhancedAudioCapturing {
      private let samples: [Float]
      private let missingInput: Bool
      private var task: Task<Void, Never>?
      private(set) var recordedSampleCount = 0
      private(set) var firstInputBufferAt: ContinuousClock.Instant?
      var isComplete: Bool { recordedSampleCount == samples.count }

      init(samples: [Float], missingInput: Bool = false) {
        self.samples = samples
        self.missingInput = missingInput
      }

      func start(level: @escaping @MainActor (Float) -> Void) throws {
        guard task == nil else { throw ReplayError.invalidFixture }
        if missingInput { throw EnhancedSpeechCaptureError.missingInput }
        let clock = ContinuousClock()
        let start = clock.now
        task = Task { @MainActor [weak self] in
          while let self, !Task.isCancelled, !self.isComplete {
            let upper = min(self.recordedSampleCount + 512, self.samples.count)
            do { try await clock.sleep(until: start.advanced(by: .seconds(Double(upper) / 16_000))) }
            catch { return }
            guard !Task.isCancelled else { return }
            if self.firstInputBufferAt == nil { self.firstInputBufferAt = clock.now }
            let span = self.samples[self.recordedSampleCount..<upper]
            let rms = sqrt(span.reduce(Float.zero) { $0 + $1 * $1 } / Float(span.count))
            self.recordedSampleCount = upper
            level(min(1, rms * 4))
          }
        }
      }

      func copySamples(in range: Range<Int>) -> [Float]? {
        guard range.lowerBound >= 0, range.upperBound <= recordedSampleCount else { return nil }
        return Array(samples[range])
      }

      func stopAndTakeSamples() throws -> [Float] {
        cancel()
        return Array(samples.prefix(recordedSampleCount))
      }

      func cancel() { task?.cancel(); task = nil }
      func releaseResources() { cancel() }
    }

    @MainActor
    private final class AppleEngine: SpeechEngine {
      let kind: DictationSpeechEngine = .standard
      private let audio: Audio
      init(audio: Audio) { self.audio = audio }
      func start(
        provisional: @escaping @MainActor @Sendable (String) -> Void,
        level: @escaping @MainActor @Sendable (Float) -> Void
      ) async throws { try audio.start(level: level) }
      func finish() async throws -> String? {
        try await LegacyAppleSpeechSession.replayAuthorized(audio.stopAndTakeSamples(), sampleRate: 16_000)
      }
      func cancel() async { audio.cancel() }
      func releaseResources() async { audio.releaseResources() }
    }
  }
#endif
