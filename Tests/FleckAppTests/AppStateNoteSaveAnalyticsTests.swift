#if os(macOS)
  import CryptoKit
  import Foundation
  import FleckCore
  import Testing

  @testable import FleckApp

  private enum NoteSaveAnalyticsTestError: Error {
    case injectedFailure
  }

  private enum ScriptedSave: Sendable {
    case committed
    case superseded
    case failed
    case cancelled
  }

  private actor ScriptedSaveOperation {
    private var remaining: [ScriptedSave]

    init(_ remaining: [ScriptedSave]) {
      self.remaining = remaining
    }

    func next() throws -> LocalStoreSnapshotWriteResult {
      guard !remaining.isEmpty else { return .committed }
      switch remaining.removeFirst() {
      case .committed: return .committed
      case .superseded: return .superseded
      case .failed: throw NoteSaveAnalyticsTestError.injectedFailure
      case .cancelled: throw CancellationError()
      }
    }
  }

  private actor AnalyticsEventRecorder {
    private var events: [UsageAnalytics.Event] = []

    func record(_ newEvents: [UsageAnalytics.Event]) {
      events.append(contentsOf: newEvents)
    }

    func take() -> [UsageAnalytics.Event] {
      defer { events.removeAll() }
      return events
    }
  }

  @MainActor
  private struct NoteSaveAnalyticsFixture {
    let root: URL
    let suiteName: String
    let defaults: UserDefaults
    let analytics: UsageAnalytics
    let recorder: AnalyticsEventRecorder
    let state: AppState

    func flush() async -> [UsageAnalytics.Event] {
      if let upload = analytics.flush() {
        await upload.value
      }
      return await recorder.take()
    }

    func cleanUp() {
      analytics.setEnabled(false)
      defaults.removePersistentDomain(forName: suiteName)
      try? FileManager.default.removeItem(at: root)
    }
  }

  @MainActor
  private func makeNoteSaveAnalyticsFixture(
    saveOperation: AppState.SaveOperation? = nil
  ) async throws -> NoteSaveAnalyticsFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(
      "AppStateNoteSaveAnalyticsTests-\(UUID().uuidString)",
      isDirectory: true
    )
    let suiteName = "FleckAppStateNoteSaveAnalyticsTests-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    let recorder = AnalyticsEventRecorder()
    let analytics = UsageAnalytics(defaults: defaults, upload: { _, events in
      await recorder.record(events)
    })
    analytics.setEnabled(true)
    let store = LocalStore(rootURL: root)
    let state: AppState
    if let saveOperation {
      state = AppState(
        store: store,
        saveOperation: saveOperation,
        usageAnalytics: analytics
      )
    } else {
      state = AppState(store: store, usageAnalytics: analytics)
    }
    await state.waitUntilInitialLoad()
    let note = Note(title: "Telemetry note", body: "Original body")
    state.workspace = Workspace(notes: [note], selectedNoteID: note.id)
    return NoteSaveAnalyticsFixture(
      root: root,
      suiteName: suiteName,
      defaults: defaults,
      analytics: analytics,
      recorder: recorder,
      state: state
    )
  }

  private func noteSaveOutcomeCount(
    in events: [UsageAnalytics.Event],
    outcome: UsageAnalytics.Event.NoteSaveOutcome
  ) -> Int {
    events.reduce(0) { count, event in
      guard case .noteSaveOutcome(let recorded, let samples) = event, recorded == outcome else {
        return count
      }
      return count + samples
    }
  }

  private func hasAnyNoteSaveOutcome(_ events: [UsageAnalytics.Event]) -> Bool {
    events.contains {
      if case .noteSaveOutcome = $0 { return true }
      return false
    }
  }

  private func hasNoteSaveLatency(_ events: [UsageAnalytics.Event]) -> Bool {
    events.contains {
      if case .performance(.noteSaveLatency, _) = $0 { return true }
      return false
    }
  }

  private func agentProof(for note: Note) -> AgentWorkspaceCommitProof {
    AgentWorkspaceCommitProof(
      changeID: UUID(),
      noteID: note.id,
      resultingRevision: note.revision,
      bodySHA256: SHA256.hash(data: Data(note.body.utf8))
        .map { String(format: "%02x", $0) }
        .joined(),
      actor: .localUser,
      operationID: UUID(),
      expiresAt: Date().addingTimeInterval(600)
    )
  }

  @MainActor
  struct AppStateNoteSaveAnalyticsTests {
    @Test func durableHumanEditRecordsSavedOutcomeAndLatency() async throws {
      let fixture = try await makeNoteSaveAnalyticsFixture(
        saveOperation: { _, _, _, _ in .committed }
      )
      defer { fixture.cleanUp() }

      fixture.state.updateSelected(body: "Edited body", richTextRTF: nil)
      try await fixture.state.saveNow().value

      let events = await fixture.flush()
      #expect(noteSaveOutcomeCount(in: events, outcome: .saved) == 1)
      #expect(noteSaveOutcomeCount(in: events, outcome: .failed) == 0)
      #expect(hasNoteSaveLatency(events))

      try await fixture.state.saveNow().value
      #expect(await fixture.flush().isEmpty)
    }

    @Test func preferenceOnlySaveRecordsNoNoteSaveOutcome() async throws {
      let fixture = try await makeNoteSaveAnalyticsFixture(
        saveOperation: { _, _, _, _ in .committed }
      )
      defer { fixture.cleanUp() }

      fixture.state.updatePreferences { $0.fontSize += 1 }
      try await fixture.state.saveNow().value

      let events = await fixture.flush()
      #expect(!hasAnyNoteSaveOutcome(events))
      #expect(!hasNoteSaveLatency(events))
    }

    @Test func onboardingTemplateDoesNotCountAsHumanWriting() async throws {
      let fixture = try await makeNoteSaveAnalyticsFixture(
        saveOperation: { _, _, _, _ in .committed }
      )
      defer { fixture.cleanUp() }
      let note = Note(title: "Untitled", body: "")
      fixture.state.workspace = Workspace(notes: [note], selectedNoteID: note.id)
      let onboarding = OnboardingCoordinator(
        appState: fixture.state, dictationRuntime: nil, accessActions: UnavailableFleckAccessActions()
      )
      await onboarding.prepareFirstNoteIfNeeded()

      #expect(fixture.state.selectedNote?.body.isEmpty == false)
      let events = await fixture.flush()
      #expect(!hasAnyNoteSaveOutcome(events))
      #expect(!events.contains {
        if case .editingInstall = $0 { return true }
        return false
      })
    }

    @Test func failedHumanSaveRecordsFailureAndRetryRecordsSaved() async throws {
      let script = ScriptedSaveOperation([.failed])
      let fixture = try await makeNoteSaveAnalyticsFixture(saveOperation: { _, _, _, _ in
        try await script.next()
      })
      defer { fixture.cleanUp() }

      fixture.state.updateSelected(body: "Edited body", richTextRTF: nil)
      _ = try? await fixture.state.saveNow().value

      let failureEvents = await fixture.flush()
      #expect(
        noteSaveOutcomeCount(in: failureEvents, outcome: .failed) == 1
      )
      #expect(noteSaveOutcomeCount(in: failureEvents, outcome: .saved) == 0)
      #expect(!hasNoteSaveLatency(failureEvents))

      try await fixture.state.saveNow().value
      let retryEvents = await fixture.flush()
      #expect(noteSaveOutcomeCount(in: retryEvents, outcome: .saved) == 1)
      #expect(noteSaveOutcomeCount(in: retryEvents, outcome: .failed) == 0)
      #expect(hasNoteSaveLatency(retryEvents))
    }

    @Test func newerEditDoesNotHideTheOutcomeOfAnInFlightWrite() async throws {
      let (started, announceStart) = AsyncStream.makeStream(of: Void.self)
      let (releases, release) = AsyncStream.makeStream(of: Void.self)
      defer {
        announceStart.finish()
        release.finish()
      }
      let fixture = try await makeNoteSaveAnalyticsFixture(saveOperation: { workspace, _, _, _ in
        switch workspace.notes.first?.body {
        case "First edit":
          announceStart.yield()
          var gate = releases.makeAsyncIterator()
          _ = await gate.next()
          return .committed
        case "Second edit":
          throw NoteSaveAnalyticsTestError.injectedFailure
        default:
          return .committed
        }
      })
      defer { fixture.cleanUp() }

      fixture.state.updateSelected(body: "First edit")
      let first = fixture.state.saveNow()
      var starts = started.makeAsyncIterator()
      _ = await starts.next()
      fixture.state.updateSelected(body: "Second edit")
      release.yield()
      try await first.value
      await #expect(throws: NoteSaveAnalyticsTestError.self) {
        try await fixture.state.saveNow().value
      }

      let events = await fixture.flush()
      #expect(noteSaveOutcomeCount(in: events, outcome: .saved) == 1)
      #expect(noteSaveOutcomeCount(in: events, outcome: .failed) == 1)
      #expect(hasNoteSaveLatency(events))
    }

    @Test func supersededSaveRecordsNothingAndTheNextCommitRecordsOnce() async throws {
      let script = ScriptedSaveOperation([.superseded])
      let fixture = try await makeNoteSaveAnalyticsFixture(saveOperation: { _, _, _, _ in
        try await script.next()
      })
      defer { fixture.cleanUp() }

      fixture.state.updateSelected(body: "First edit", richTextRTF: nil)
      try await fixture.state.saveNow().value

      let supersededEvents = await fixture.flush()
      #expect(!hasAnyNoteSaveOutcome(supersededEvents))
      #expect(!hasNoteSaveLatency(supersededEvents))

      fixture.state.updateSelected(body: "Second edit", richTextRTF: nil)
      try await fixture.state.saveNow().value

      let committedEvents = await fixture.flush()
      #expect(noteSaveOutcomeCount(in: committedEvents, outcome: .saved) == 1)
      #expect(noteSaveOutcomeCount(in: committedEvents, outcome: .failed) == 0)
      #expect(hasNoteSaveLatency(committedEvents))
    }

    @Test func cancelledHumanSaveRecordsNoOutcome() async throws {
      let script = ScriptedSaveOperation([.cancelled])
      let fixture = try await makeNoteSaveAnalyticsFixture(saveOperation: { _, _, _, _ in
        try await script.next()
      })
      defer { fixture.cleanUp() }

      fixture.state.updateSelected(body: "Edited body", richTextRTF: nil)
      _ = try? await fixture.state.saveNow().value

      let events = await fixture.flush()
      #expect(!hasAnyNoteSaveOutcome(events))
      #expect(!hasNoteSaveLatency(events))
    }

    @Test func agentCommitRecordsNoHumanNoteSave() async throws {
      let fixture = try await makeNoteSaveAnalyticsFixture(saveOperation: nil)
      defer { fixture.cleanUp() }

      let original = try #require(fixture.state.workspace.notes.first)
      var agentWorkspace = fixture.state.workspace
      #expect(
        agentWorkspace.updateContent(id: original.id, body: "Agent body", rtf: nil) == .changed
      )
      let committedNote = try #require(
        agentWorkspace.notes.first(where: { $0.id == original.id })
      )
      try fixture.state.commitAgentWorkspace(
        agentWorkspace,
        expectedGeneration: fixture.state.persistenceGeneration,
        commitProof: agentProof(for: committedNote)
      )

      let events = await fixture.flush()
      #expect(!hasAnyNoteSaveOutcome(events))
      #expect(!hasNoteSaveLatency(events))
    }
  }

#endif
